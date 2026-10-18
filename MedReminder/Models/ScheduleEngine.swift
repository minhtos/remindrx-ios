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

    /// "At night / in the evening": midway from dinner to bedtime (20:00 with the defaults). Not bedtime.
    var evening: Int {
        let span = ((bedtime - dinner) % 1440 + 1440) % 1440
        return (dinner + span / 2) % 1440
    }
}

/// The patient's waking hours, from wake-up to bedtime (both ends count as awake). Minutes are measured
/// from wake-up, so a bedtime after midnight works the same as one before it.
struct WakeWindow: Equatable {
    var wake: Int
    var span: Int                   // minutes awake; 1440 = no sleep window set

    init(_ meals: MealTimes) {
        wake = meals.wake
        let s = ((meals.bedtime - meals.wake) % 1440 + 1440) % 1440
        span = s == 0 ? 1440 : s
    }

    func offset(_ minute: Int) -> Int { ((minute - wake) % 1440 + 1440) % 1440 }
    func minute(atOffset offset: Int) -> Int { ((wake + offset) % 1440 + 1440) % 1440 }
    func contains(_ minute: Int) -> Bool { offset(minute) <= span }

    /// The nearer end of the waking hours: bedtime for a late time, wake-up for an early one.
    func clamp(_ minute: Int) -> Int {
        let o = offset(minute)
        guard o > span else { return minute }
        return o - span <= 1440 - o ? self.minute(atOffset: span) : wake
    }
}

/// Why a suggested time is what it is, shown on the confirmation screen.
enum DoseNote: Equatable {
    case specialTiming(generic: String, reason: String)
    case evening
    case movedOutOfSleep(from: Int, to: Int)
    case shiftedEarlier(from: Int, to: Int)
    case shortWakingDay

    var text: String {
        switch self {
        case .specialTiming(let generic, let reason):
            "\(generic.capitalized) \(reason)."
        case .evening:
            "Your label says evening: midway between dinner and bedtime, not at bedtime."
        case .movedOutOfSleep(let from, let to):
            "\(from.clockString) is during your sleep hours, so the suggestion is \(to.clockString). If your wake-up or bedtime is different, change it in Settings."
        case .shiftedEarlier(let from, let to):
            "Starting at \(from.clockString) would put a dose during your sleep hours, so the first dose moved earlier, to \(to.clockString)."
        case .shortWakingDay:
            "Your waking hours are short for this schedule, so the doses are closer together. Check these times with your pharmacist."
        }
    }
}

/// Suggested reminder times for one medication, with the reasons behind them.
struct DoseSuggestion: Equatable {
    var minutes: [Int]
    var notes: [DoseNote]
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
            "RemindRx supports up to \(ScheduleLimits.maxMedications) medications."
        case .tooManySlots(let n):
            "This would create \(n) reminder times in one day. The limit is \(ScheduleLimits.maxSlotsPerDay). Choose matching times for some medications."
        }
    }
}

/// Pure scheduling logic. No UIKit, SwiftData or notification dependencies.
///
/// Time precedence: custom times (the patient's, or clock times printed on the label) > meal-tied timing >
/// strict interval math (every N hours, except every 12 hours) > anchor math on the first dose time.
/// No suggested time lands in the sleep window, except an every-N-hours schedule (around the clock on
/// purpose) and the special-timing override (1 hour before breakfast). The table's 1-hour-before-meals tier
/// changes only the before-meal offset; its note-only tier changes nothing here.
enum ScheduleEngine {
    static let beforeMealOffset = -30
    static let afterMealOffset = 30

    // Anchor spacing: twice a day ~12 hours apart, 10 at the least; 3 times a day spread over waking hours,
    // at most 8 and at least 6 hours apart.
    static let twiceDailyGap = (ideal: 12 * 60, minimum: 10 * 60)
    static let threeTimesDailyGap = (ideal: 8 * 60, minimum: 6 * 60)

    private static func wrap(_ minute: Int) -> Int { ((minute % 1440) + 1440) % 1440 }

    private static func mealOffset(_ relation: MealRelation) -> Int {
        switch relation {
        case .before: beforeMealOffset
        case .after: afterMealOffset
        case .with, .none: 0
        }
    }

    /// The meal offset for this medication: 1 hour before for a before-meals table entry, else the standard one.
    private static func mealOffset(_ spec: MedicationSpec) -> Int {
        if beforeMealsApplies(spec), let special = spec.specialTiming { return special.minutesFromMeal }
        return mealOffset(spec.relation)
    }

    /// The table's before-meals tier (sucralfate, ampicillin, tetracycline) on a dose taken before meals.
    static func beforeMealsApplies(_ spec: MedicationSpec) -> Bool {
        spec.specialTiming?.rule == .beforeMeals && spec.relation == .before
    }

    private static func beforeMealsNote(_ spec: MedicationSpec) -> [DoseNote] {
        guard beforeMealsApplies(spec), let special = spec.specialTiming else { return [] }
        return [.specialTiming(generic: special.generic, reason: special.reason)]
    }

    /// Doses on a day the medication is taken.
    static func dosesPerDay(_ frequency: Frequency) -> Int {
        switch frequency {
        case .timesDaily(let n): n
        case .everyHours(let h): h > 0 ? 24 / h : 0
        case .bedtime, .weekly: 1
        case .asNeeded: 0
        }
    }

    /// Frequencies that can be anchored on a first dose time (if not tied to meals).
    static func usesFirstDose(_ frequency: Frequency) -> Bool {
        switch frequency {
        case .timesDaily(let n): (1...3).contains(n)
        case .everyHours(12), .weekly: true
        default: false
        }
    }

    /// Whether this medication's times come from its first dose time, so the form asks for it.
    static func isAnchored(_ spec: MedicationSpec) -> Bool {
        guard spec.customMinutes.isEmpty, usesFirstDose(spec.frequency) else { return false }
        switch spec.frequency {
        case .everyHours: return true
        case .timesDaily(1), .weekly: return spec.relation == .none || specialTimingApplies(spec)
        default: return spec.relation == .none
        }
    }

    /// The table's before-breakfast tier sets a once-a-day morning dose that is not tied to a meal the label
    /// names (before a meal is fine: it is the same advice). An evening or bedtime label keeps its own time.
    /// For a weekly pattern it sets the time of day only; the days stay the patient's anchor.
    static func specialTimingApplies(_ spec: MedicationSpec) -> Bool {
        guard spec.specialTiming?.rule == .beforeBreakfast, spec.timeOfDay == .morning else { return false }
        switch spec.frequency {
        case .timesDaily(1), .weekly: return spec.relation == .none || spec.relation == .before
        default: return false
        }
    }

    /// The suggested first dose time before any sleep-window shift (what the form's picker starts at).
    static func defaultFirstDose(_ spec: MedicationSpec, meals: MealTimes) -> Int {
        if specialTimingApplies(spec), let special = spec.specialTiming {
            return wrap(meals.breakfast + special.minutesFromMeal)
        }
        switch spec.frequency {
        case .everyHours: return meals.wake
        case .timesDaily(1), .weekly: return spec.timeOfDay == .evening ? meals.evening : meals.breakfast
        default: return meals.breakfast
        }
    }

    /// Reminder times (minutes after midnight) implied by a frequency and meal relation.
    static func minutes(frequency: Frequency, relation: MealRelation, meals: MealTimes) -> [Int] {
        suggestion(for: MedicationSpec(id: UUID(), frequency: frequency, relation: relation,
                                       weekdays: Set(1...7), customMinutes: []), meals: meals).minutes
    }

    static func times(for spec: MedicationSpec, meals: MealTimes) -> [Int] {
        if spec.frequency == .asNeeded { return [] }
        if !spec.customMinutes.isEmpty { return Array(Set(spec.customMinutes)).sorted() }
        return suggestion(for: spec, meals: meals).minutes
    }

    /// Suggested times and why. Ignores custom times (see `times(for:meals:)`).
    static func suggestion(for spec: MedicationSpec, meals: MealTimes) -> DoseSuggestion {
        let window = WakeWindow(meals)
        var notes: [DoseNote] = []
        var protect = true          // keep every suggested dose inside the waking hours
        let raw: [Int]
        switch spec.frequency {
        case .asNeeded:
            return DoseSuggestion(minutes: [], notes: [])
        case .bedtime:
            raw = [meals.bedtime]
        case .everyHours(12):
            // Twice a day by another name: the same loose ~12-hour anchor, never strict policing.
            raw = spread(count: 2, gap: twiceDailyGap, anchor: spec.firstDoseMinute ?? meals.wake,
                         window: window, notes: &notes)
        case .everyHours(let h):
            // True interval math from wake-up: around-the-clock doses (an antibiotic's 23:00) are intended.
            protect = false
            let step = min(max(h, 3), 24)
            raw = (0..<(24 / step)).map { meals.wake + $0 * step * 60 }
        case .timesDaily(1), .weekly:
            raw = [onceADay(spec, meals: meals, notes: &notes, protect: &protect)]
        case .timesDaily(let n) where spec.relation == .none && (n == 2 || n == 3):
            raw = spread(count: n, gap: n == 2 ? twiceDailyGap : threeTimesDailyGap,
                         anchor: spec.firstDoseMinute ?? meals.breakfast, window: window, notes: &notes)
        case .timesDaily(let n):
            raw = mealTimed(n, offset: mealOffset(spec), meals: meals)
            if n <= 4 { notes += beforeMealsNote(spec) }        // 5+ a day spread evenly, not by meals
        }

        var result: [Int] = []
        for minute in raw.map(wrap) {
            if protect && !window.contains(minute) {
                let moved = window.clamp(minute)
                notes.append(.movedOutOfSleep(from: minute, to: moved))
                result.append(moved)
            } else {
                result.append(minute)
            }
        }
        return DoseSuggestion(minutes: Array(Set(result)).sorted(), notes: notes)
    }

    /// Once a day (and weekly patterns, which follow the same rules): special timing, then meal-tied,
    /// then the patient's first dose, then evening or the breakfast-time morning default.
    private static func onceADay(_ spec: MedicationSpec, meals: MealTimes, notes: inout [DoseNote],
                                 protect: inout Bool) -> Int {
        if specialTimingApplies(spec), let special = spec.specialTiming {
            let suggested = defaultFirstDose(spec, meals: meals)
            if let declared = spec.firstDoseMinute, wrap(declared) != suggested { return declared }
            notes.append(.specialTiming(generic: special.generic, reason: special.reason))
            protect = false         // 1 hour before breakfast wins, even before the patient's wake-up time
            return suggested
        }
        if spec.relation != .none {
            notes += beforeMealsNote(spec)
            return meals.breakfast + mealOffset(spec)
        }
        if let declared = spec.firstDoseMinute { return declared }
        if spec.timeOfDay == .evening { notes.append(.evening) }
        return defaultFirstDose(spec, meals: meals)
    }

    /// `count` doses from the anchor, `gap.ideal` apart or closer so the last one is still inside the
    /// waking hours. If that would need doses closer than `gap.minimum`, the anchor moves earlier (and says so).
    private static func spread(count: Int, gap: (ideal: Int, minimum: Int), anchor: Int, window: WakeWindow,
                               notes: inout [DoseNote]) -> [Int] {
        var start = window.offset(anchor)
        if start > window.span {
            let moved = window.clamp(anchor)
            notes.append(.movedOutOfSleep(from: wrap(anchor), to: moved))
            start = window.offset(moved)
        }
        let gaps = max(count - 1, 1)
        var step = min(gap.ideal, (window.span - start) / gaps)
        if step < gap.minimum {
            let earlier = max(0, window.span - gaps * gap.minimum)
            if earlier < start {
                notes.append(.shiftedEarlier(from: window.minute(atOffset: start), to: window.minute(atOffset: earlier)))
                start = earlier
            }
            step = min(gap.ideal, (window.span - start) / gaps)
            if step < gap.minimum { notes.append(.shortWakingDay) }
        }
        return (0..<count).map { window.minute(atOffset: start + $0 * step) }
    }

    /// Meal-tied timing (and 4+ times a day): breakfast / lunch / dinner (+ bedtime), or evenly over the day.
    private static func mealTimed(_ n: Int, offset: Int, meals: MealTimes) -> [Int] {
        switch min(max(n, 1), ScheduleLimits.maxSlotsPerDay) {
        case 1: return [meals.breakfast + offset]
        case 2: return [meals.breakfast + offset, meals.dinner + offset]
        case 3: return [meals.breakfast + offset, meals.lunch + offset, meals.dinner + offset]
        case 4: return [meals.breakfast + offset, meals.lunch + offset, meals.dinner + offset, meals.bedtime]
        case let count:
            let awake = wrap(meals.bedtime - meals.wake)
            let span = max(awake, 60 * (count - 1))
            return (0..<count).map { meals.wake + $0 * span / (count - 1) }
        }
    }

    private static func group(_ specs: [MedicationSpec], meals: MealTimes) -> [DoseSlot] {
        var byMinute: [Int: [UUID]] = [:]
        for spec in specs {
            for m in times(for: spec, meals: meals) { byMinute[m, default: []].append(spec.id) }
        }
        return byMinute.keys.sorted().map { minute in
            DoseSlot(minute: minute, medicationIDs: byMinute[minute]!.sorted { $0.uuidString < $1.uuidString })
        }
    }

    /// Slots for one weekday (1 = Sunday). Medications sharing a time share a slot. An every-other-day
    /// medication counts on every weekday here (some dates of each weekday have it), so limits stay safe;
    /// use `slots(for:onDay:)` for a real date.
    static func slots(for specs: [MedicationSpec], on weekday: Int, meals: MealTimes) -> [DoseSlot] {
        group(specs.filter { $0.weekdays.contains(weekday) }, meals: meals)
    }

    /// Slots on one calendar day, including every-other-day parity.
    static func slots(for specs: [MedicationSpec], onDay day: Date, calendar: Calendar = .current,
                      meals: MealTimes) -> [DoseSlot] {
        group(specs.filter { $0.isScheduled(on: day, calendar: calendar) }, meals: meals)
    }

    static func validate(_ specs: [MedicationSpec], meals: MealTimes) throws {
        if specs.count > ScheduleLimits.maxMedications { throw ScheduleError.tooManyMedications }
        for weekday in 1...7 {
            let n = slots(for: specs, on: weekday, meals: meals).count
            if n > ScheduleLimits.maxSlotsPerDay { throw ScheduleError.tooManySlots(n) }
        }
    }
}
