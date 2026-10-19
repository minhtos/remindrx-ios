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
    case timesDaily, everyHours, bedtime, threeTimesWeekly, onceWeekly, everyOtherDay, asNeeded
    var id: String { rawValue }
    var label: String {
        switch self {
        case .timesDaily: "Times per day"
        case .everyHours: "Every N hours"
        case .bedtime: "At bedtime"
        case .threeTimesWeekly: "3 times a week"
        case .onceWeekly: "Once a week"
        case .everyOtherDay: "Every other day"
        case .asNeeded: "As needed"
        }
    }
}

/// Schedules longer than a day. Which days they fall on is the patient's choice at confirmation (the anchor):
/// a start day for 3 times a week, the weekday for once a week, today or tomorrow for every other day.
enum WeeklyPattern: String, CaseIterable {
    case threeTimes = "tiw"
    case once = "weekly"
    case everyOtherDay = "qod"

    /// Doses per 14 days: whole numbers, so supply math stays exact (every other day is 3.5 a week).
    var dosesPerFortnight: Int {
        switch self {
        case .threeTimes: 6
        case .once: 2
        case .everyOtherDay: 7
        }
    }

    /// The three allowed day sets for 3 times a week, keyed by start day (Sun, Mon, Tue).
    static let threeTimesStarts: [Int: Set<Int>] = [1: [1, 3, 5], 2: [2, 4, 6], 3: [3, 5, 7]]
}

/// When a once-a-day dose is taken if the label says nothing more exact. Evening is not bedtime.
enum DoseTimeOfDay: String, Codable, CaseIterable {
    case morning, evening
}

enum Frequency: Hashable, RawRepresentable, Codable {
    case timesDaily(Int)
    case everyHours(Int)
    case bedtime
    case weekly(WeeklyPattern)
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
        case "pattern":
            guard parts.count == 2, let pattern = WeeklyPattern(rawValue: parts[1]) else { return nil }
            self = .weekly(pattern)
        case "prn": self = .asNeeded
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case .timesDaily(let n): "daily:\(n)"
        case .everyHours(let n): "hours:\(n)"
        case .bedtime: "bedtime"
        case .weekly(let pattern): "pattern:\(pattern.rawValue)"
        case .asNeeded: "prn"
        }
    }

    var kind: FrequencyKind {
        switch self {
        case .timesDaily: .timesDaily
        case .everyHours: .everyHours
        case .bedtime: .bedtime
        case .weekly(.threeTimes): .threeTimesWeekly
        case .weekly(.once): .onceWeekly
        case .weekly(.everyOtherDay): .everyOtherDay
        case .asNeeded: .asNeeded
        }
    }

    var value: Int {
        switch self {
        case .timesDaily(let n), .everyHours(let n): n
        case .bedtime, .weekly, .asNeeded: 1
        }
    }

    /// Whether the count is one the schedule can honour as written. Out-of-range values are
    /// rejected (never clamped to something the label did not say).
    var isInRange: Bool {
        switch self {
        case .timesDaily(let n): (1...ScheduleLimits.maxSlotsPerDay).contains(n)
        case .everyHours(let h): (3...24).contains(h)
        case .bedtime, .weekly, .asNeeded: true
        }
    }

    static func make(_ kind: FrequencyKind, value: Int) -> Frequency {
        switch kind {
        case .timesDaily: .timesDaily(min(max(value, 1), ScheduleLimits.maxSlotsPerDay))
        case .everyHours: .everyHours(min(max(value, 3), 24))
        case .bedtime: .bedtime
        case .threeTimesWeekly: .weekly(.threeTimes)
        case .onceWeekly: .weekly(.once)
        case .everyOtherDay: .weekly(.everyOtherDay)
        case .asNeeded: .asNeeded
        }
    }

    var weeklyPattern: WeeklyPattern? {
        if case .weekly(let pattern) = self { return pattern }
        return nil
    }

    var summary: String {
        switch self {
        case .timesDaily(1): "Once daily"
        case .timesDaily(2): "Twice daily"
        case .timesDaily(let n): "\(n) times daily"
        case .everyHours(let n): "Every \(n) hours"
        case .bedtime: "At bedtime"
        case .weekly(.threeTimes): "3 times a week"
        case .weekly(.once): "Once a week"
        case .weekly(.everyOtherDay): "Every other day"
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
    var firstDoseMinute: Int? = nil     // patient-declared first dose; nil = the suggested default
    var timeOfDay: DoseTimeOfDay = .morning
    var startDate: Date? = nil          // every other day: the first dose day (the parity anchor)
    var specialTiming: SpecialTiming? = nil

    /// Whether a dose falls on this calendar day: its weekday is chosen and, every other day, it is an
    /// even number of days from the start date.
    func isScheduled(on date: Date, calendar: Calendar = .current) -> Bool {
        guard weekdays.contains(calendar.component(.weekday, from: date)) else { return false }
        guard frequency == .weekly(.everyOtherDay) else { return true }
        guard let startDate,
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: startDate),
                                                 to: calendar.startOfDay(for: date)).day else { return false }
        return days % 2 == 0
    }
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
    // Refill alerts (7 and 5 days before runout) are computed from these; see RefillPlanner.
    var quantityDispensed: Int?
    var fillDate: Date?
    // Renewal ladder: refills left on the prescription (nil = unknown, entered by the patient).
    var refillsRemaining: Int?
    /// Set when a refill used up a prescription with no refills left (a renewal). Directions can change with
    /// a renewal, so it stays set until the patient rescans the new bottle or explicitly says the directions
    /// did not change; old directions are never carried over silently.
    var newBottleReviewPending: Bool = false
    /// When the patient last stated, instead of rescanning, that the new bottle's directions match the record.
    var patientConfirmedUnchangedAt: Date?
    // Dose timing (see ScheduleEngine.suggestion): the patient's first dose time (nil = suggested default),
    // morning or evening for a once-a-day dose, and the start day of an every-other-day schedule.
    var firstDoseMinute: Int?
    var timeOfDayRaw: String = DoseTimeOfDay.morning.rawValue
    var patternStartDate: Date?
    // As needed (PRN), from the label: shortest time between doses and most doses a day (nil = not stated or
    // not countable in doses), and whether to remind when the next dose is allowed.
    var prnIntervalHours: Int?
    var prnMaxPerDay: Int?
    var prnReminderEnabled: Bool = true
    // Special-timing re-review (see TimingReview): the rule the reminder times follow (nil = not recorded yet),
    // a rule-driven time change waiting for the patient (with its rule and times, so it survives a restart),
    // and the last rule the patient chose not to follow. Reminders keep the recorded rule's times meanwhile.
    var timingRuleID: String?
    var timingReviewPending: Bool = false
    var proposedTimingRuleID: String?
    var proposedTimingMinutes: [Int]?
    var declinedTimingRuleID: String?

    /// Nil unless the draft is ready to save: a frequency the patient chose or confirmed,
    /// and, for a scanned label, an explicit "checked against my label" confirmation.
    init?(draft: MedicationDraft) {
        guard draft.isReadyToSave, let frequency = draft.frequency else { return nil }
        id = UUID()
        name = ""; strength = ""; instructions = ""
        self.frequency = frequency; mealRelation = .none
        weekdays = []; customMinutes = []
        isActive = true; createdAt = .now
        apply(draft)
    }

    /// Copies a reviewed draft onto this medication. Changes nothing (and returns false)
    /// unless the draft is ready to save.
    @discardableResult
    func apply(_ d: MedicationDraft) -> Bool {
        guard d.isReadyToSave, let frequency = d.frequency else { return false }
        name = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        strength = d.strength.trimmingCharacters(in: .whitespacesAndNewlines)
        instructions = d.instructions
        self.frequency = frequency
        mealRelation = d.relation
        weekdays = d.weekdays.sorted()
        customMinutes = d.customMinutes
        quantityDispensed = d.quantity
        fillDate = d.fillDate
        refillsRemaining = d.refillsRemaining.map { max($0, 0) }
        firstDoseMinute = d.firstDoseMinute
        timeOfDayRaw = d.timeOfDay.rawValue
        patternStartDate = d.startDate
        prnIntervalHours = d.prnIntervalHours
        prnMaxPerDay = d.prnMaxPerDay
        prnReminderEnabled = d.prnReminderEnabled
        timingRuleID = TimingReview.id(d.specialTiming)     // the rule behind the times the form showed
        return true
    }

    var timeOfDay: DoseTimeOfDay { DoseTimeOfDay(rawValue: timeOfDayRaw) ?? .morning }

    var patientConfirmedUnchanged: Bool { patientConfirmedUnchangedAt != nil }

    /// "Mark refilled": new fill date and quantity, and one refill used (never below 0; unknown stays unknown).
    /// Refilling with none left means the prescription was renewed, so the new bottle's directions need
    /// review; returns true in that case.
    @discardableResult
    func markRefilled(fillDate: Date, quantity: Int?, calendar: Calendar = .current) -> Bool {
        let renewed = refillsRemaining == 0
        refillsRemaining = RefillPlanner.refillsAfterRefill(refillsRemaining)
        self.fillDate = calendar.startOfDay(for: fillDate)
        quantityDispensed = quantity
        if renewed {
            newBottleReviewPending = true
            patientConfirmedUnchangedAt = nil
        }
        return renewed
    }

    /// A rescan of the new bottle updates this record in place (same id). Like any scan it counts only
    /// once the patient has reviewed and confirmed it; otherwise nothing changes and this returns false.
    @discardableResult
    func applyRescan(_ d: MedicationDraft) -> Bool {
        guard d.needsLabelConfirmation, apply(d) else { return false }
        newBottleReviewPending = false
        patientConfirmedUnchangedAt = nil
        timingReviewPending = false                 // the rescan review showed and confirmed the current rule
        proposedTimingRuleID = nil
        proposedTimingMinutes = nil
        return true
    }

    var timingRecord: TimingRecord {
        get {
            TimingRecord(appliedRuleID: timingRuleID, declinedRuleID: declinedTimingRuleID,
                         pending: timingReviewPending, proposedRuleID: proposedTimingRuleID,
                         proposedMinutes: proposedTimingMinutes)
        }
        set {
            timingRuleID = newValue.appliedRuleID
            declinedTimingRuleID = newValue.declinedRuleID
            timingReviewPending = newValue.pending
            proposedTimingRuleID = newValue.proposedRuleID
            proposedTimingMinutes = newValue.proposedMinutes
        }
    }

    /// Checks the special-timing table against the rule this medication's times follow (on every reschedule).
    /// A rule-driven change never applies itself: it becomes a pending review. Returns true if anything changed.
    @discardableResult
    func reconcileTiming(meals: MealTimes) -> Bool {
        let updated = TimingReview.reconcile(timingRecord, spec: spec, live: SpecialTiming.match(name: name),
                                             meals: meals)
        guard updated != timingRecord else { return false }
        timingRecord = updated
        return true
    }

    /// The patient chose the proposed times; the next reschedule moves the reminders.
    func confirmTimingChange() { timingRecord = TimingReview.confirm(timingRecord) }

    /// The patient kept the current times; this rule will not ask again.
    func keepCurrentTiming() { timingRecord = TimingReview.keepCurrent(timingRecord) }

    func timingProposal(meals: MealTimes) -> TimingProposal? {
        TimingReview.proposal(timingRecord, name: displayName, spec: spec, meals: meals)
    }

    /// The explicit rescan skip: the patient states the new label's directions match this record.
    /// Records that statement and its date, and the new fill details; directions are left as they are.
    func confirmUnchanged(fillDate: Date, quantity: Int?, refillsRemaining: Int?, at date: Date,
                          calendar: Calendar = .current) {
        self.fillDate = calendar.startOfDay(for: fillDate)
        quantityDispensed = quantity
        self.refillsRemaining = refillsRemaining.map { max($0, 0) }
        newBottleReviewPending = false
        patientConfirmedUnchangedAt = date
    }

    var displayName: String { strength.isEmpty ? name : "\(name) \(strength)" }

    var spec: MedicationSpec {
        MedicationSpec(id: id, frequency: frequency, relation: mealRelation,
                       weekdays: Set(weekdays), customMinutes: customMinutes,
                       firstDoseMinute: firstDoseMinute, timeOfDay: timeOfDay, startDate: patternStartDate,
                       specialTiming: TimingReview.effective(timingRecord, live: SpecialTiming.match(name: name)))
    }

    /// What the as-needed guard and its availability reminder need; nil unless this is an as-needed medication.
    func prnPlan(doses: [DoseEvent]) -> PRNPlan? {
        guard frequency == .asNeeded else { return nil }
        let taken = doses.filter { $0.medicationID == id && $0.status == .taken }.map(\.resolvedAt)
        return PRNPlan(medicationID: id, name: displayName, intervalHours: prnIntervalHours,
                       maxPerDay: prnMaxPerDay, reminderEnabled: prnReminderEnabled, doses: taken)
    }

    var refillSupply: RefillSupply {
        RefillSupply(medicationID: id, name: displayName, frequency: frequency, weekdays: Set(weekdays),
                     quantity: quantityDispensed, fillDate: fillDate, refillsRemaining: refillsRemaining)
    }
}

@Model
final class DoseEvent {
    var medicationID: UUID
    var day: Date                   // start of the calendar day the dose belonged to
    var slotMinute: Int
    var statusRaw: String
    var resolvedAt: Date

    init(medicationID: UUID, day: Date, slotMinute: Int, status: DoseStatus, resolvedAt: Date = .now) {
        self.medicationID = medicationID
        self.day = day
        self.slotMinute = slotMinute
        self.statusRaw = status.rawValue
        self.resolvedAt = resolvedAt
    }

    var status: DoseStatus { DoseStatus(rawValue: statusRaw) ?? .taken }
}

// MARK: - Editable draft used by the review/edit form

struct MedicationDraft: Hashable {
    var name = ""
    var strength = ""
    var instructions = ""
    var frequency: Frequency?           // nil = not chosen yet; never defaulted or guessed
    var relation: MealRelation = .none
    var weekdays: Set<Int> = Set(1...7)
    var customMinutes: [Int] = []
    var quantity: Int?
    var fillDate: Date?
    var refillsRemaining: Int?          // entered by the patient; label reading does not extract it
    var firstDoseMinute: Int?           // nil = use the suggested first dose time
    var timeOfDay: DoseTimeOfDay = .morning
    var startDate: Date?                // every other day: chosen at confirmation, never defaulted
    var prnIntervalHours: Int?          // nil = not on the label; never invented
    var prnMaxPerDay: Int?              // in doses; nil = not on the label or not countable in doses
    var prnReminderEnabled = true
    /// The special-timing rule a saved medication's times follow, and the name it was recorded for. Editing
    /// keeps that rule, so the form shows the times in effect (a rule-driven change is the timing review's
    /// to make, never a side effect of an edit). Nil, or a different name, means the table's current rule,
    /// as for a new medication.
    var timingRuleID: String?
    var timingRuleName: String?
    /// The reminder times were printed on the label (they win over any suggested time).
    var timesFromLabel = false
    /// The label was read but how often to take it could not be determined.
    var frequencyUnreadable = false
    /// Came from a label scan, so the patient must confirm it before it counts.
    var needsLabelConfirmation = false
    var confirmedAgainstLabel = false

    init() {}

    init(parsed: ParsedLabel) {
        name = parsed.name
        strength = parsed.strength
        instructions = parsed.instructions
        frequency = parsed.frequency.flatMap { $0.isInRange ? $0 : nil }
        frequencyUnreadable = frequency == nil
        needsLabelConfirmation = true
        relation = parsed.relation
        steerMealRelation()
        quantity = parsed.quantity
        fillDate = parsed.fillDate
        timeOfDay = parsed.timeOfDay
        prnIntervalHours = parsed.prnIntervalHours
        prnMaxPerDay = parsed.prnMaxPerDay
        // Clock times on the label beat anchor math: all of them as the reminder times when there is one per
        // dose, otherwise the first as the first dose. The patient still confirms them like every read.
        let stated = Array(Set(parsed.statedMinutes)).sorted()
        if let frequency, !stated.isEmpty, frequency != .asNeeded {
            if stated.count == ScheduleEngine.dosesPerDay(frequency) {
                customMinutes = stated
                timesFromLabel = true
            } else if ScheduleEngine.usesFirstDose(frequency) {
                firstDoseMinute = stated[0]
            }
        }
    }

    init(medication m: Medication) {
        name = m.name; strength = m.strength; instructions = m.instructions
        frequency = m.frequency.isInRange ? m.frequency : nil
        frequencyUnreadable = frequency == nil
        relation = m.mealRelation
        weekdays = Set(m.weekdays); customMinutes = m.customMinutes
        quantity = m.quantityDispensed; fillDate = m.fillDate
        refillsRemaining = m.refillsRemaining
        firstDoseMinute = m.firstDoseMinute; timeOfDay = m.timeOfDay; startDate = m.patternStartDate
        prnIntervalHours = m.prnIntervalHours; prnMaxPerDay = m.prnMaxPerDay
        prnReminderEnabled = m.prnReminderEnabled
        timingRuleID = m.timingRuleID; timingRuleName = m.name
    }

    var specialTiming: SpecialTiming? {
        if let id = timingRuleID, name == timingRuleName { return SpecialTiming(ruleID: id) }
        return SpecialTiming.match(name: name)
    }

    /// The special-timing table's before-meals tier steers an unset meal relation to before meals (then
    /// 1 hour before each meal, see `ScheduleEngine`). A with- or after-meal relation is kept. The patient sees
    /// it in the Meals picker and confirms it like every other read.
    mutating func steerMealRelation() {
        if relation == .none, SpecialTiming.match(name: name)?.rule == .beforeMeals { relation = .before }
    }

    /// A rescan reads the label again; the patient's own choices that no label states (first dose time,
    /// the as-needed reminder switch) carry over. Times printed on the new label still win.
    mutating func keepPreferences(of m: Medication) {
        if firstDoseMinute == nil && customMinutes.isEmpty { firstDoseMinute = m.firstDoseMinute }
        prnReminderEnabled = m.prnReminderEnabled
    }

    /// Everything that does not depend on other medications: a name, a frequency the patient
    /// chose or confirmed, at least one day (unless as needed), the anchor of a weekly pattern,
    /// and label confirmation for scans.
    var isReadyToSave: Bool {
        guard let frequency, frequency.isInRange,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if frequency != .asNeeded && weekdays.isEmpty { return false }
        if !anchorChosen { return false }
        if let h = prnIntervalHours, !(1...24).contains(h) { return false }
        if let n = prnMaxPerDay, n < 1 { return false }
        return !needsLabelConfirmation || confirmedAgainstLabel
    }

    /// Weekly patterns need the patient's anchor: 3 times a week = one of the three start-day sets,
    /// once a week = exactly one weekday, every other day = a start date (on every weekday).
    var anchorChosen: Bool {
        switch frequency?.weeklyPattern {
        case .threeTimes: WeeklyPattern.threeTimesStarts.values.contains(weekdays)
        case .once: weekdays.count == 1
        case .everyOtherDay: startDate != nil && weekdays == Set(1...7)
        case nil: true
        }
    }

    /// Nil until a frequency has been chosen: nothing can be scheduled from an unknown frequency.
    func spec(id: UUID = UUID()) -> MedicationSpec? {
        guard let frequency else { return nil }
        return MedicationSpec(id: id, frequency: frequency, relation: relation,
                              weekdays: weekdays, customMinutes: customMinutes,
                              firstDoseMinute: firstDoseMinute, timeOfDay: timeOfDay, startDate: startDate,
                              specialTiming: specialTiming)
    }

    /// Nil until a frequency has been chosen, for the same reason.
    var refillSupply: RefillSupply? {
        guard let frequency else { return nil }
        return RefillSupply(medicationID: UUID(), name: name, frequency: frequency, weekdays: weekdays,
                            quantity: quantity, fillDate: fillDate, refillsRemaining: refillsRemaining)
    }

    /// Fields where this draft differs from `old`, for the rescan review screen. Names and directions are
    /// compared ignoring case and spacing; fill dates by calendar day.
    func changes(from old: MedicationDraft, calendar: Calendar = .current) -> [DraftChange] {
        func text(_ s: String) -> String {
            s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        func sameDay(_ a: Date?, _ b: Date?) -> Bool {
            switch (a, b) {
            case (nil, nil): true
            case let (a?, b?): calendar.isDate(a, inSameDayAs: b)
            default: false
            }
        }
        return DraftField.allCases.compactMap { field in
            let changed = switch field {
            case .name: text(name) != text(old.name)
            case .strength: text(strength) != text(old.strength)
            case .instructions: text(instructions) != text(old.instructions)
            case .frequency: frequency != old.frequency
            case .relation: relation != old.relation
            case .weekdays: frequency != .asNeeded && weekdays != old.weekdays     // PRN has no days
            case .timeOfDay: timeOfDay != old.timeOfDay
            case .prnInterval: prnIntervalHours != old.prnIntervalHours
            case .prnMax: prnMaxPerDay != old.prnMaxPerDay
            case .quantity: quantity != old.quantity
            case .fillDate: !sameDay(fillDate, old.fillDate)
            case .refillsRemaining: refillsRemaining != old.refillsRemaining
            }
            return changed ? DraftChange(field: field, old: old.display(field), new: display(field)) : nil
        }
    }

    /// One field as the review screen shows it.
    func display(_ field: DraftField) -> String {
        let notSet = "Not set"
        switch field {
        case .name: return name.isEmpty ? notSet : name
        case .strength: return strength.isEmpty ? notSet : strength
        case .instructions: return instructions.isEmpty ? notSet : instructions
        case .frequency: return frequency?.summary ?? "Not read — choose below"
        case .relation: return relation.label
        case .weekdays:
            if weekdays.count == 7 { return "Every day" }
            if weekdays.isEmpty { return "No days" }
            let symbols = Calendar.current.shortWeekdaySymbols
            return weekdays.filter { (1...7).contains($0) }.sorted().map { symbols[$0 - 1] }.joined(separator: ", ")
        case .timeOfDay: return timeOfDay == .evening ? "In the evening" : "In the morning"
        case .prnInterval: return prnIntervalHours.map { "At least \($0) hours apart" } ?? "Not on label"
        case .prnMax: return prnMaxPerDay.map { "At most \($0) a day" } ?? "Not on label"
        case .quantity: return quantity.map(String.init) ?? notSet
        case .fillDate: return fillDate?.formatted(date: .abbreviated, time: .omitted) ?? notSet
        case .refillsRemaining: return refillsRemaining.map(String.init) ?? notSet
        }
    }
}

/// A field the rescan review compares against the saved record. The prescriber is not stored, so it
/// cannot be compared.
enum DraftField: String, CaseIterable, Identifiable {
    case name, strength, instructions, frequency, relation, weekdays, timeOfDay, prnInterval, prnMax,
         quantity, fillDate, refillsRemaining
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: "Name"
        case .strength: "Strength"
        case .instructions: "Directions"
        case .frequency: "How often"
        case .relation: "Meals"
        case .weekdays: "Days"
        case .timeOfDay: "Time of day"
        case .prnInterval: "Time between doses"
        case .prnMax: "Most doses a day"
        case .quantity: "Quantity dispensed"
        case .fillDate: "Fill date"
        case .refillsRemaining: "Refills left"
        }
    }
}

struct DraftChange: Equatable, Identifiable {
    var field: DraftField
    var old: String
    var new: String
    var id: DraftField { field }
}
