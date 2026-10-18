import Foundation
import SwiftData

// MARK: - Limits

enum ScheduleLimits {
    static let maxMedications = 6
    static let maxSlotsPerDay = 8
}

// MARK: - Value types (persisted as plain strings so SwiftData stays simple)

enum MealRelation: String, Codable, CaseIterable, Identifiable {
    case none, before, with, after
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "Any time"
        case .before: "Before meal"
        case .with: "With meal"
        case .after: "After meal"
        }
    }
}

enum FrequencyKind: String, CaseIterable, Identifiable {
    case timesDaily, everyHours, bedtime, asNeeded
    var id: String { rawValue }
    var label: String {
        switch self {
        case .timesDaily: "Times per day"
        case .everyHours: "Every N hours"
        case .bedtime: "At bedtime"
        case .asNeeded: "As needed (no reminders)"
        }
    }
}

enum Frequency: Hashable, RawRepresentable, Codable {
    case timesDaily(Int)
    case everyHours(Int)
    case bedtime
    case asNeeded

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Frequency(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad frequency \(raw)"))
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ":").map(String.init)
        guard let kind = parts.first else { return nil }
        let n = parts.count > 1 ? Int(parts[1]) : nil
        switch kind {
        case "daily": guard let n else { return nil }; self = .timesDaily(n)
        case "hours": guard let n else { return nil }; self = .everyHours(n)
        case "bedtime": self = .bedtime
        case "prn": self = .asNeeded
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case .timesDaily(let n): "daily:\(n)"
        case .everyHours(let n): "hours:\(n)"
        case .bedtime: "bedtime"
        case .asNeeded: "prn"
        }
    }

    var kind: FrequencyKind {
        switch self {
        case .timesDaily: .timesDaily
        case .everyHours: .everyHours
        case .bedtime: .bedtime
        case .asNeeded: .asNeeded
        }
    }

    var value: Int {
        switch self {
        case .timesDaily(let n), .everyHours(let n): n
        case .bedtime, .asNeeded: 1
        }
    }

    static func make(_ kind: FrequencyKind, value: Int) -> Frequency {
        switch kind {
        case .timesDaily: .timesDaily(min(max(value, 1), ScheduleLimits.maxSlotsPerDay))
        case .everyHours: .everyHours(min(max(value, 3), 24))
        case .bedtime: .bedtime
        case .asNeeded: .asNeeded
        }
    }

    var summary: String {
        switch self {
        case .timesDaily(1): "Once daily"
        case .timesDaily(2): "Twice daily"
        case .timesDaily(let n): "\(n) times daily"
        case .everyHours(let n): "Every \(n) hours"
        case .bedtime: "At bedtime"
        case .asNeeded: "As needed"
        }
    }
}

enum DoseStatus: String {
    case taken, skipped
}

// MARK: - Engine input (no SwiftData dependency, easy to test)

struct MedicationSpec: Equatable {
    var id: UUID
    var frequency: Frequency
    var relation: MealRelation
    var weekdays: Set<Int>          // 1 = Sunday ... 7 = Saturday (Calendar convention)
    var customMinutes: [Int]        // empty = derive from frequency + meal times
}

// MARK: - SwiftData models

@Model
final class Medication {
    var id: UUID
    var name: String
    var strength: String
    var instructions: String        // label sig as printed
    var frequency: Frequency
    var mealRelation: MealRelation
    var weekdays: [Int]
    var customMinutes: [Int]
    var isActive: Bool
    var createdAt: Date
    // Stored now so the planned refill alerts (7 and 5 days before runout) need no migration.
    var quantityDispensed: Int?
    var fillDate: Date?

    init(draft: MedicationDraft) {
        id = UUID()
        name = ""; strength = ""; instructions = ""
        frequency = .timesDaily(1); mealRelation = .none
        weekdays = []; customMinutes = []
        isActive = true; createdAt = .now
        apply(draft)
    }

    func apply(_ d: MedicationDraft) {
        name = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        strength = d.strength.trimmingCharacters(in: .whitespacesAndNewlines)
        instructions = d.instructions
        frequency = d.frequency
        mealRelation = d.relation
        weekdays = d.weekdays.sorted()
        customMinutes = d.customMinutes
        quantityDispensed = d.quantity
        fillDate = d.fillDate
    }

    var displayName: String { strength.isEmpty ? name : "\(name) \(strength)" }

    var spec: MedicationSpec {
        MedicationSpec(id: id, frequency: frequency, relation: mealRelation,
                       weekdays: Set(weekdays), customMinutes: customMinutes)
    }
}

@Model
final class DoseEvent {
    var medicationID: UUID
    var day: Date                   // start of the calendar day the dose belonged to
    var slotMinute: Int
    var statusRaw: String
    var resolvedAt: Date

    init(medicationID: UUID, day: Date, slotMinute: Int, status: DoseStatus) {
        self.medicationID = medicationID
        self.day = day
        self.slotMinute = slotMinute
        self.statusRaw = status.rawValue
        self.resolvedAt = .now
    }

    var status: DoseStatus { DoseStatus(rawValue: statusRaw) ?? .taken }
}

// MARK: - Editable draft used by the review/edit form

struct MedicationDraft: Hashable {
    var name = ""
    var strength = ""
    var instructions = ""
    var frequency: Frequency = .timesDaily(1)
    var relation: MealRelation = .none
    var weekdays: Set<Int> = Set(1...7)
    var customMinutes: [Int] = []
    var quantity: Int?
    var fillDate: Date?

    init() {}

    init(parsed: ParsedLabel) {
        name = parsed.name
        strength = parsed.strength
        instructions = parsed.instructions
        frequency = parsed.frequency ?? .timesDaily(1)
        relation = parsed.relation
        quantity = parsed.quantity
        fillDate = parsed.fillDate
    }

    init(medication m: Medication) {
        name = m.name; strength = m.strength; instructions = m.instructions
        frequency = m.frequency; relation = m.mealRelation
        weekdays = Set(m.weekdays); customMinutes = m.customMinutes
        quantity = m.quantityDispensed; fillDate = m.fillDate
    }

    func spec(id: UUID = UUID()) -> MedicationSpec {
        MedicationSpec(id: id, frequency: frequency, relation: relation,
                       weekdays: weekdays, customMinutes: customMinutes)
    }
}
