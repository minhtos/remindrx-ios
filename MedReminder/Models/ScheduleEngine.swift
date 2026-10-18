import Foundation

struct MealTimes: Equatable {
    var wake = 7 * 60
    var breakfast = 8 * 60
    var lunch = 12 * 60 + 30
    var dinner = 18 * 60
    var bedtime = 22 * 60

    static let standard = MealTimes()

    enum Key {
        static let wake = "meal.wake"
        static let breakfast = "meal.breakfast"
        static let lunch = "meal.lunch"
        static let dinner = "meal.dinner"
        static let bedtime = "meal.bedtime"
        static let snooze = "snoozeMinutes"
    }

    static var defaultsDictionary: [String: Any] {
        [Key.wake: standard.wake, Key.breakfast: standard.breakfast, Key.lunch: standard.lunch,
         Key.dinner: standard.dinner, Key.bedtime: standard.bedtime, Key.snooze: 10]
            .merging(FollowUpSettings.defaultsDictionary) { a, _ in a }
    }

    static var current: MealTimes {
        let d = UserDefaults.standard
        func v(_ key: String, _ fallback: Int) -> Int { d.object(forKey: key) as? Int ?? fallback }
        return MealTimes(wake: v(Key.wake, standard.wake), breakfast: v(Key.breakfast, standard.breakfast),
                         lunch: v(Key.lunch, standard.lunch), dinner: v(Key.dinner, standard.dinner),
                         bedtime: v(Key.bedtime, standard.bedtime))
    }
}

struct DoseSlot: Identifiable, Equatable {
    var minute: Int                 // minutes after midnight
    var medicationIDs: [UUID]
    var id: Int { minute }
}

enum ScheduleError: LocalizedError, Equatable {
    case tooManyMedications
    case tooManySlots(Int)

    var errorDescription: String? {
        switch self {
        case .tooManyMedications:
            "MedReminder supports up to \(ScheduleLimits.maxMedications) medications."
        case .tooManySlots(let n):
            "This would create \(n) reminder times in one day. The limit is \(ScheduleLimits.maxSlotsPerDay). Choose matching times for some medications."
        }
    }
}

/// Pure scheduling logic. No UIKit, SwiftData or notification dependencies.
enum ScheduleEngine {
    static let beforeMealOffset = -30
    static let afterMealOffset = 30

    private static func wrap(_ minute: Int) -> Int { ((minute % 1440) + 1440) % 1440 }

    /// Reminder times (minutes after midnight) implied by a frequency and meal relation.
    static func minutes(frequency: Frequency, relation: MealRelation, meals: MealTimes) -> [Int] {
        let offset: Int
        switch relation {
        case .before: offset = beforeMealOffset
        case .after: offset = afterMealOffset
        case .with, .none: offset = 0
        }
        let result: [Int]
        switch frequency {
        case .asNeeded:
            result = []
        case .bedtime:
            result = [meals.bedtime]
        case .everyHours(let h):
            let step = min(max(h, 3), 24)
            result = (0..<(24 / step)).map { wrap(meals.wake + $0 * step * 60) }
        case .timesDaily(let n):
            switch min(max(n, 1), ScheduleLimits.maxSlotsPerDay) {
            case 1: result = [meals.breakfast + offset]
            case 2: result = [meals.breakfast + offset, meals.dinner + offset]
            case 3: result = [meals.breakfast + offset, meals.lunch + offset, meals.dinner + offset]
            case 4: result = [meals.breakfast + offset, meals.lunch + offset, meals.dinner + offset, meals.bedtime]
            case let count:
                let span = max(meals.bedtime - meals.wake, 60 * (count - 1))
                result = (0..<count).map { meals.wake + $0 * span / (count - 1) }
            }
        }
        return Array(Set(result.map(wrap))).sorted()
    }

    static func times(for spec: MedicationSpec, meals: MealTimes) -> [Int] {
        if spec.frequency == .asNeeded { return [] }
        if !spec.customMinutes.isEmpty { return Array(Set(spec.customMinutes)).sorted() }
        return minutes(frequency: spec.frequency, relation: spec.relation, meals: meals)
    }

    /// Slots for one weekday (1 = Sunday). Medications sharing a time share a slot.
    static func slots(for specs: [MedicationSpec], on weekday: Int, meals: MealTimes) -> [DoseSlot] {
        var byMinute: [Int: [UUID]] = [:]
        for spec in specs where spec.weekdays.contains(weekday) {
            for m in times(for: spec, meals: meals) { byMinute[m, default: []].append(spec.id) }
        }
        return byMinute.keys.sorted().map { minute in
            DoseSlot(minute: minute, medicationIDs: byMinute[minute]!.sorted { $0.uuidString < $1.uuidString })
        }
    }

    static func validate(_ specs: [MedicationSpec], meals: MealTimes) throws {
        if specs.count > ScheduleLimits.maxMedications { throw ScheduleError.tooManyMedications }
        for weekday in 1...7 {
            let n = slots(for: specs, on: weekday, meals: meals).count
            if n > ScheduleLimits.maxSlotsPerDay { throw ScheduleError.tooManySlots(n) }
        }
    }
}
