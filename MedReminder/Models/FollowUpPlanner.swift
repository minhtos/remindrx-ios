import Foundation

struct FollowUpSettings: Equatable {
    var enabled = true
    var intervalMinutes = 30
    var count = 2

    enum Key {
        static let enabled = "followUp.enabled"
        static let interval = "followUp.interval"
        static let count = "followUp.count"
    }

    static let standard = FollowUpSettings()

    static var defaultsDictionary: [String: Any] {
        [Key.enabled: standard.enabled, Key.interval: standard.intervalMinutes, Key.count: standard.count]
    }

    static var current: FollowUpSettings {
        let d = UserDefaults.standard
        return FollowUpSettings(
            enabled: d.object(forKey: Key.enabled) as? Bool ?? standard.enabled,
            intervalMinutes: d.object(forKey: Key.interval) as? Int ?? standard.intervalMinutes,
            count: d.object(forKey: Key.count) as? Int ?? standard.count)
    }
}

/// A dose (one medication in one slot on one day) the patient has already taken or skipped.
struct ResolvedDose: Hashable {
    var day: Date               // start of day
    var minute: Int
    var medicationID: UUID
}

struct PlannedFollowUp: Equatable {
    var fireDate: Date
    var dayKey: String
    var minute: Int
    var attempt: Int            // 1-based
    var medicationIDs: [UUID]   // still unconfirmed
}

/// Pure planner for "you haven't confirmed your dose" reminders.
/// A follow-up is planned only if the dose is unresolved, fires in the future, and fires before
/// the next scheduled slot (so reminders never pile up on top of the next dose).
enum FollowUpPlanner {
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func plan(specs: [MedicationSpec],
                     meals: MealTimes,
                     settings: FollowUpSettings,
                     resolved: Set<ResolvedDose>,
                     snoozeUntil: [Int: Date] = [:],
                     now: Date,
                     calendar: Calendar = .current,
                     horizonDays: Int = 3,
                     budget: Int) -> [PlannedFollowUp] {
        guard settings.enabled, settings.count > 0, settings.intervalMinutes > 0, budget > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        var planned: [PlannedFollowUp] = []

        for offset in 0..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let slots = ScheduleEngine.slots(for: specs, on: calendar.component(.weekday, from: day), meals: meals)

            for (i, slot) in slots.enumerated() {
                let outstanding = slot.medicationIDs.filter {
                    !resolved.contains(ResolvedDose(day: day, minute: slot.minute, medicationID: $0))
                }
                guard !outstanding.isEmpty,
                      let nominal = calendar.date(byAdding: .minute, value: slot.minute, to: day) else { continue }

                // A pending snooze moves the starting point for today's follow-ups.
                let base = offset == 0 ? (snoozeUntil[slot.minute] ?? nominal) : nominal
                let limit = i + 1 < slots.count
                    ? (calendar.date(byAdding: .minute, value: slots[i + 1].minute, to: day) ?? nextDay)
                    : nextDay

                for attempt in 1...settings.count {
                    guard let fire = calendar.date(byAdding: .minute, value: attempt * settings.intervalMinutes, to: base),
                          fire > now, fire < limit else { continue }
                    planned.append(PlannedFollowUp(fireDate: fire, dayKey: dayKey(day, calendar: calendar),
                                                   minute: slot.minute, attempt: attempt, medicationIDs: outstanding))
                }
            }
        }
        // Nearest first, so a tight notification budget drops the furthest-out follow-ups.
        return Array(planned.sorted { $0.fireDate < $1.fireDate }.prefix(budget))
    }
}
