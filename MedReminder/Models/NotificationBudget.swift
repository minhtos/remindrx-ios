import Foundation

/// One pending local notification, as RemindRx sees it. A plain value so the budget rules can be
/// tested without UNUserNotificationCenter (see `ReminderCenter`).
struct Reminder: Equatable {
    /// Priority under the budget, highest first. Lower tiers are deferred/dropped first.
    enum Kind: Int, Comparable {
        case dose = 0       // slot reminders, snoozes, as-needed availability, the horizon notice: never evicted
        case refill = 1     // refill alerts at runout -7/-5, plus the renewal alert (see RefillPlanner)
        case followUp = 2   // missed-dose nudges: first to go when the budget is tight

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    enum Trigger: Equatable {
        case daily(minute: Int)     // repeats every day at this minute
        case at(Date)               // fires once
    }

    static let slotPrefix = "slot-"
    static let snoozePrefix = "snooze-"
    static let followUpPrefix = "followup-"
    static let refillPrefix = "refill-"
    static let prnPrefix = "prn-"
    static let horizonPrefix = "horizon-"
    static let horizonNoticeID = "\(horizonPrefix)notice"
    static let doseTitle = "Time for your medication"
    static let prnTitle = "As-needed medication"
    static let refillTitle = "Time to plan a refill"
    static let renewalTitle = "Time to start a renewal"
    static let horizonTitle = "Keep your reminders on schedule"
    static let horizonBody = "Open RemindRx to set up your next few days of dose reminders."
    /// `minute` for reminders not tied to a dose slot, so slot-based clean-up never matches them.
    static let noSlot = -1

    var id: String
    var kind: Kind
    var trigger: Trigger
    var title: String
    var body: String
    var minute: Int             // dose slot (minutes after midnight) this belongs to
    var doseEvent: String?      // "<dayKey>-<minute>" when tied to one dose on one day

    /// Ranking key within a tier: repeating reminders first, then one-offs, earliest first.
    var sortDate: Date {
        switch trigger {
        case .daily: .distantPast
        case .at(let date): date
        }
    }

    static func event(dayKey: String, minute: Int) -> String { "\(dayKey)-\(minute)" }

    static func followUp(dayKey: String, minute: Int, attempt: Int, at date: Date, list: String) -> Reminder {
        let doseEvent = event(dayKey: dayKey, minute: minute)
        return Reminder(id: "\(followUpPrefix)\(doseEvent)-\(attempt)", kind: .followUp, trigger: .at(date),
                        title: attempt == 1 ? "Missed dose?" : "Still not confirmed",
                        body: "You haven't confirmed:\n\(list)", minute: minute, doseEvent: doseEvent)
    }

    /// Stable per medication and alert ("refill-<id>-7", "refill-<id>-5"), so re-planning replaces
    /// the previous request instead of adding another.
    /// RefillSync passes its own `body`; the id never depends on it.
    static func refill(medicationID: UUID, name: String, alert: RefillAlert, body: String? = nil) -> Reminder {
        Reminder(id: "\(refillPrefix)\(medicationID.uuidString)-\(alert.daysBefore)", kind: .refill,
                 trigger: .at(alert.fireDate), title: refillTitle,
                 body: body ?? "\(name) — about \(alert.daysBefore) days left.", minute: noSlot, doseEvent: nil)
    }

    /// Stable per medication ("refill-<id>-renewal"). It shares the refill prefix, so it sits in the refill
    /// tier and is rebuilt and replaced together with the -7/-5 alerts on every re-plan.
    static func renewal(medicationID: UUID, name: String, alert: RefillAlert, body: String? = nil) -> Reminder {
        Reminder(id: "\(refillPrefix)\(medicationID.uuidString)-renewal", kind: .refill,
                 trigger: .at(alert.fireDate), title: renewalTitle,
                 body: body ?? "\(name) has no refills left. Please contact your prescriber's office to renew it — about \(alert.daysBefore) days left.",
                 minute: noSlot, doseEvent: nil)
    }

    /// One fixed id per as-needed medication ("prn-<id>"), so each logged dose replaces the reminder instead
    /// of stacking another. Dose tier; no snooze (it says the patient *may*, not must, take a dose).
    static func prnAvailable(medicationID: UUID, name: String, at date: Date) -> Reminder {
        Reminder(id: "\(prnPrefix)\(medicationID.uuidString)", kind: .dose, trigger: .at(date), title: prnTitle,
                 body: "You may take \(name) again if needed.", minute: noSlot, doseEvent: nil)
    }

    /// One fixed id ("horizon-notice"), so every re-plan replaces it. Dose tier so the budget never evicts it,
    /// but not a dose: no Snooze action, no slot, and no medication names (it shows on the lock screen).
    static func horizonNotice(at date: Date) -> Reminder {
        Reminder(id: horizonNoticeID, kind: .dose, trigger: .at(date), title: horizonTitle, body: horizonBody,
                 minute: noSlot, doseEvent: nil)
    }

    var isPRNAvailability: Bool { id.hasPrefix(Reminder.prnPrefix) }
    var isHorizonNotice: Bool { id.hasPrefix(Reminder.horizonPrefix) }
}

/// The only surface that touches the system notification center. `NotificationScheduler` is its
/// only caller, so every request passes the budget. Tests use an in-memory fake.
protocol ReminderCenter: AnyObject {
    func pendingReminders() async -> [Reminder]
    func add(_ reminder: Reminder) async
    func removePending(ids: [String])
    func removeDelivered(minute: Int) async
    func removeDelivered(ids: [String])
}

/// Pure budget rules for pending notifications. iOS keeps at most 64 and silently drops the
/// furthest-out ones beyond that, so RemindRx holds itself to `cap` and decides what goes itself.
enum NotificationBudget {
    static let systemLimit = 64         // iOS cap on pending local notifications
    static let cap = 60                 // RemindRx never keeps more than this pending
    static let horizonDays = 3          // one-off dose reminders are scheduled this far ahead
    static let maxNudgesPerDose = 2     // missed-dose follow-ups per dose event

    /// Never-evicted tier, worst case: every slot as a one-off across the horizon, plus one snooze per slot.
    static let maxDoseRequests = ScheduleLimits.maxSlotsPerDay * horizonDays + ScheduleLimits.maxSlotsPerDay
    /// Refill tier, worst case: two alerts per medication.
    static let maxRefillRequests = ScheduleLimits.maxMedications * RefillPlanner.alertDaysBefore.count
    /// Refill tier, renewal ladder: at most one more per medication (none left on every prescription).
    /// Doses + refills + renewals (32 + 12 + 6 = 50) still fit under `cap`.
    static let maxRenewalRequests = ScheduleLimits.maxMedications
    /// Dose tier, as-needed availability reminders: one fixed id per medication, so at most 6.
    /// With doses and refill tier: 32 + 6 + 12 + 6 = 56, still under `cap`.
    static let maxPRNRequests = ScheduleLimits.maxMedications
    /// Dose tier, end-of-horizon notice: one fixed id. Everything but nudges: 32 + 6 + 12 + 6 + 1 = 57 ≤ `cap`.
    static let maxHorizonNoticeRequests = 1
    /// How far past the horizon the notice looks for a dose: a week covers once a week, the longest gap.
    static let horizonNoticeLookaheadDays = 7

    /// Picks what stays pending. For a repeated id the later entry wins. Ranked dose > refill > follow-up,
    /// earliest first; follow-ups past `maxNudgesPerDose` for one dose event are dropped, then the list is
    /// cut at `cap`. Doses rank first and `maxDoseRequests` < `cap`, so the cut only lands on lower tiers.
    /// Dropped follow-ups are deferred: the next `reschedule` plans them again, nearest first.
    static func admit(_ candidates: [Reminder]) -> [Reminder] {
        var byID: [String: Reminder] = [:]
        for reminder in candidates { byID[reminder.id] = reminder }
        let ranked = byID.values.sorted { ($0.kind, $0.sortDate, $0.id) < ($1.kind, $1.sortDate, $1.id) }

        var nudges: [String: Int] = [:]
        var kept: [Reminder] = []
        for reminder in ranked where kept.count < cap {
            if reminder.kind == .followUp, let event = reminder.doseEvent {
                nudges[event, default: 0] += 1
                if nudges[event, default: 0] > maxNudgesPerDose { continue }
            }
            kept.append(reminder)
        }
        return kept
    }

    /// Dose reminders for the rolling horizon, one per *slot* (not per drug). A slot identical on every
    /// weekday gets one daily repeating request, which never runs out; any other slot gets one-off requests
    /// for the slot times still ahead in the next `days` days, topped up by every `Rescheduler.run`.
    /// Every-other-day medications follow dates, not weekdays, so their times are always one-offs.
    /// At most 8 slots/day x 3 days = 24 requests either way.
    static func doseReminders(specs: [MedicationSpec], names: [UUID: String], meals: MealTimes, now: Date,
                              calendar: Calendar = .current,
                              days: Int = NotificationBudget.horizonDays) -> [Reminder] {
        func body(_ slot: DoseSlot) -> String { slot.medicationIDs.compactMap { names[$0] }.joined(separator: "\n") }

        let byDate = specs.filter { $0.frequency == .weekly(.everyOtherDay) }
        let dateMinutes = Set(byDate.flatMap { ScheduleEngine.times(for: $0, meals: meals) })
        let byWeekday = specs.filter { $0.frequency != .weekly(.everyOtherDay) }
        let perDay = (1...7).map { ScheduleEngine.slots(for: byWeekday, on: $0, meals: meals) }
        let daily = perDay[0].filter { slot in
            !dateMinutes.contains(slot.minute) && perDay.allSatisfy { $0.contains(slot) }
        }
        let dailyMinutes = Set(daily.map(\.minute))
        var result = daily.map { slot in
            Reminder(id: "\(Reminder.slotPrefix)0-\(slot.minute)", kind: .dose, trigger: .daily(minute: slot.minute),
                     title: Reminder.doseTitle, body: body(slot), minute: slot.minute, doseEvent: nil)
        }

        let today = calendar.startOfDay(for: now)
        for offset in 0..<max(days, 0) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let key = FollowUpPlanner.dayKey(day, calendar: calendar)
            let slots = ScheduleEngine.slots(for: specs, onDay: day, calendar: calendar, meals: meals)
            for slot in slots where !dailyMinutes.contains(slot.minute) {
                guard let fire = calendar.date(byAdding: .minute, value: slot.minute, to: day), fire > now else { continue }
                result.append(Reminder(id: "\(Reminder.slotPrefix)\(key)-\(slot.minute)", kind: .dose, trigger: .at(fire),
                                       title: Reminder.doseTitle, body: body(slot), minute: slot.minute,
                                       doseEvent: Reminder.event(dayKey: key, minute: slot.minute)))
            }
        }
        return result
    }

    /// The end-of-horizon notice: at wake-up on the day before the first one-off dose the horizon has not
    /// scheduled yet (weekday-only, every-other-day and weekly patterns, and daily medications sharing a slot
    /// with them). Nil when every slot repeats daily, so nothing runs out. Wake-up is added to the day with
    /// `calendar.date(byAdding:)`, the same arithmetic as dose reminders, so DST days agree.
    static func horizonNotice(specs: [MedicationSpec], meals: MealTimes, now: Date,
                              calendar: Calendar = .current) -> Reminder? {
        guard let horizonEnd = calendar.date(byAdding: .day, value: horizonDays, to: calendar.startOfDay(for: now))
        else { return nil }
        let ahead = doseReminders(specs: specs, names: [:], meals: meals, now: now, calendar: calendar,
                                  days: horizonDays + horizonNoticeLookaheadDays)
        let first = ahead.compactMap { reminder -> Date? in
            guard case .at(let date) = reminder.trigger, date >= horizonEnd else { return nil }
            return date
        }.min()
        guard let first,
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: first)),
              let fire = calendar.date(byAdding: .minute, value: meals.wake, to: dayBefore), fire > now
        else { return nil }
        return Reminder.horizonNotice(at: fire)
    }

    /// One "you may take it again" reminder per as-needed medication with a stated interval and the reminder
    /// on, at last dose + interval, if still ahead. Nothing without an interval: none is ever invented.
    static func prnReminders(_ plans: [PRNPlan], now: Date) -> [Reminder] {
        plans.compactMap { plan in
            PRNGuard.availabilityDate(plan, now: now).map {
                Reminder.prnAvailable(medicationID: plan.medicationID, name: plan.name, at: $0)
            }
        }
    }

    /// Refill alerts still ahead of `now` for each medication, plus its renewal alert when no refills are left;
    /// none for PRN, missing data or already run out. With a `sync` target, medications in the sync plan count
    /// back from the shared sync date instead (`SyncPlanner.reminders`); same ids and per-medication counts, so
    /// the refill tier's worst case does not grow. Nil `sync` is plain per-medication planning.
    static func refillReminders(supplies: [RefillSupply], now: Date, calendar: Calendar = .current,
                                sync: SyncTarget? = nil) -> [Reminder] {
        let plan = sync.map { SyncPlanner.plan(supplies, target: $0, now: now, calendar: calendar) }
        let rows = Dictionary((plan?.rows ?? []).map { ($0.medicationID, $0) }, uniquingKeysWith: { first, _ in first })
        return supplies.flatMap { supply -> [Reminder] in
            if let syncDate = plan?.syncDate, let row = rows[supply.medicationID] {
                return SyncPlanner.reminders(row, syncDate: syncDate, now: now, calendar: calendar)
            }
            let refills = RefillPlanner.alerts(supply, now: now, calendar: calendar).map {
                Reminder.refill(medicationID: supply.medicationID, name: supply.name, alert: $0)
            }
            let renewal = RefillPlanner.renewalAlert(supply, now: now, calendar: calendar).map {
                Reminder.renewal(medicationID: supply.medicationID, name: supply.name, alert: $0)
            }
            return refills + [renewal].compactMap { $0 }
        }
    }
}
