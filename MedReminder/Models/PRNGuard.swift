import Foundation

/// One as-needed (PRN) medication as the overuse guard sees it. A plain value, so the rules can be tested
/// without SwiftData.
struct PRNPlan: Equatable {
    var medicationID: UUID
    var name: String
    var intervalHours: Int?         // shortest time between doses, from the label; nil = not stated
    var maxPerDay: Int?             // most doses a day, from the label; nil = not stated or not countable
    var reminderEnabled: Bool       // "you may take it again" reminder (needs an interval)
    var doses: [Date]               // when each dose was taken
}

struct PRNStatus: Equatable {
    var lastTaken: Date?
    var nextOK: Date?               // nil without a stated interval, or before the first dose
    var dosesToday: Int
    var maxPerDay: Int?
}

enum PRNWarning: Equatable {
    case tooEarly(nextOK: Date, intervalHours: Int)
    case dailyMaxReached(taken: Int, max: Int)
}

/// Pure rules for the as-needed guard. Nothing here invents an interval: without one on the label there is
/// no "next dose OK" time, no too-early warning and no availability reminder, only the last dose taken.
enum PRNGuard {
    static func lastTaken(_ plan: PRNPlan) -> Date? { plan.doses.max() }

    /// Last dose + the label's minimum interval.
    static func nextOK(_ plan: PRNPlan) -> Date? {
        guard let hours = plan.intervalHours, hours > 0, let last = lastTaken(plan) else { return nil }
        return last.addingTimeInterval(TimeInterval(hours * 3600))
    }

    static func dosesOn(_ day: Date, _ plan: PRNPlan, calendar: Calendar = .current) -> Int {
        plan.doses.filter { calendar.isDate($0, inSameDayAs: day) }.count
    }

    static func status(_ plan: PRNPlan, now: Date, calendar: Calendar = .current) -> PRNStatus {
        PRNStatus(lastTaken: lastTaken(plan), nextOK: nextOK(plan),
                  dosesToday: dosesOn(now, plan, calendar: calendar), maxPerDay: plan.maxPerDay)
    }

    /// What to warn about before logging a dose at `time`. Any warning needs the patient's explicit
    /// "log anyway"; an empty list logs straight away.
    static func warnings(_ plan: PRNPlan, loggingAt time: Date, calendar: Calendar = .current) -> [PRNWarning] {
        var result: [PRNWarning] = []
        if let next = nextOK(plan), let hours = plan.intervalHours, time < next {
            result.append(.tooEarly(nextOK: next, intervalHours: hours))
        }
        if let max = plan.maxPerDay {
            let taken = dosesOn(time, plan, calendar: calendar)
            if taken >= max { result.append(.dailyMaxReached(taken: taken, max: max)) }
        }
        return result
    }

    /// When the single "you may take it again" reminder fires: the next-OK time, if the reminder is on and
    /// that time is still ahead. Each new dose moves it (the reminder is replaced, never stacked).
    static func availabilityDate(_ plan: PRNPlan, now: Date) -> Date? {
        guard plan.reminderEnabled, let next = nextOK(plan), next > now else { return nil }
        return next
    }

    static func text(_ warning: PRNWarning) -> String {
        switch warning {
        case .tooEarly(let next, let hours):
            "Your label says to wait at least \(hours) hour\(hours == 1 ? "" : "s") between doses. Your next dose is OK at \(next.formatted(date: .omitted, time: .shortened))."
        case .dailyMaxReached(let taken, let max):
            "You have logged \(taken) dose\(taken == 1 ? "" : "s") today. Your label allows at most \(max) a day."
        }
    }
}
