import Foundation
import SwiftData
import UserNotifications

/// Every RemindRx notification is scheduled here, and every add goes through `commit`, which applies
/// `NotificationBudget`: at most 60 requests pending (iOS allows 64 and silently drops the rest).
/// Dose reminders (one per *slot*, not per drug, for a rolling 3-day horizon) are never evicted;
/// missed-dose nudges are the first to be deferred and are re-planned on the next `reschedule`.
final class NotificationScheduler {
    static let shared = NotificationScheduler(center: SystemReminderCenter())
    static let categoryID = "DOSE"
    static let snoozeActionID = "SNOOZE"

    private let center: ReminderCenter
    private let calendar: Calendar
    private let now: () -> Date
    private let lock = NSLock()
    private var tail: Task<Void, Never>?

    init(center: ReminderCenter, calendar: Calendar = .current, now: @escaping () -> Date = { Date() }) {
        self.center = center
        self.calendar = calendar
        self.now = now
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func registerCategories() {
        let snooze = UNNotificationAction(identifier: Self.snoozeActionID, title: "Snooze", options: [])
        let category = UNNotificationCategory(identifier: Self.categoryID, actions: [snooze],
                                              intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Replenishes the rolling horizon: rebuilds slot reminders, the end-of-horizon notice, refill alerts and
    /// nudges, keeping pending snoozes. `Rescheduler.run` calls it on launch, foreground, medication/settings
    /// edits and after dose actions, so a new fill date, quantity or frequency replaces the medication's old
    /// refill alerts.
    /// `names` maps medication id -> text shown in the notification body. `sync` (RefillSync, nil = off) moves
    /// refill and renewal alerts of synced medications to the shared sync date; dose reminders ignore it.
    /// `prn` holds the as-needed medications: each gets at most one "you may take it again" reminder under
    /// its fixed id, rebuilt here, so a newly logged dose replaces it.
    func reschedule(specs: [MedicationSpec], names: [UUID: String], meals: MealTimes,
                    followUps: FollowUpSettings, resolved: Set<ResolvedDose>,
                    refills supplies: [RefillSupply] = [], sync: SyncTarget? = nil,
                    prn: [PRNPlan] = []) async {
        await serialized { [self] in
            let time = self.now()
            let pending = await center.pendingReminders()

            // Remember pending snoozes so follow-ups start after them, not before.
            var snoozeUntil: [Int: Date] = [:]
            for reminder in pending where reminder.id.hasPrefix(Reminder.snoozePrefix) {
                if case .at(let date) = reminder.trigger, date > time { snoozeUntil[reminder.minute] = date }
            }

            // A pending snooze stands in for today's one-off slot reminder it outlasts (see `snooze`).
            let today = FollowUpPlanner.dayKey(time, calendar: calendar)
            let doses = NotificationBudget.doseReminders(specs: specs, names: names, meals: meals,
                                                         now: time, calendar: calendar).filter { dose in
                guard dose.doseEvent == Reminder.event(dayKey: today, minute: dose.minute),
                      let until = snoozeUntil[dose.minute] else { return true }
                return dose.sortDate >= until
            }
            let refills = NotificationBudget.refillReminders(supplies: supplies, now: time, calendar: calendar,
                                                             sync: sync)
            let available = NotificationBudget.prnReminders(prn, now: time)
            let notice = [NotificationBudget.horizonNotice(specs: specs, meals: meals, now: time,
                                                           calendar: calendar)].compactMap { $0 }
            var nudgeSettings = followUps
            nudgeSettings.count = min(followUps.count, NotificationBudget.maxNudgesPerDose)
            let plan = FollowUpPlanner.plan(specs: specs, meals: meals, settings: nudgeSettings, resolved: resolved,
                                            snoozeUntil: snoozeUntil, now: time, calendar: calendar,
                                            horizonDays: NotificationBudget.horizonDays,
                                            budget: NotificationBudget.cap - doses.count - snoozeUntil.count
                                                - available.count - refills.count - notice.count)
            let nudges = plan.map {
                Reminder.followUp(dayKey: $0.dayKey, minute: $0.minute, attempt: $0.attempt, at: $0.fireDate,
                                  list: $0.medicationIDs.compactMap { names[$0] }.joined(separator: "\n"))
            }
            // Every refill, availability and horizon-notice request is rebuilt, so those of deleted, PRN or
            // ran-out medications (or with the reminder switched off), and a notice no longer needed, go too.
            await commit(pending: pending, adding: doses + notice + available + refills + nudges) {
                $0.id.hasPrefix(Reminder.slotPrefix) || $0.id.hasPrefix(Reminder.followUpPrefix)
                    || $0.id.hasPrefix(Reminder.refillPrefix) || $0.isPRNAvailability || $0.isHorizonNotice
            }
            // `Rescheduler.run` only runs with the app open, so a notice already delivered is stale.
            center.removeDelivered(ids: [Reminder.horizonNoticeID])
        }
    }

    /// Snooze replaces rather than stacks: it swaps out this slot's previous snooze (same identifier),
    /// today's nudges for the dose, and today's one-off slot reminder if that would fire during the snooze.
    func snooze(title: String, body: String, minute: Int, minutes: Int,
                followUps: FollowUpSettings = .current) async {
        await serialized { [self] in
            let time = self.now()
            let ends = time.addingTimeInterval(TimeInterval(max(minutes, 1) * 60))
            let dayKey = FollowUpPlanner.dayKey(time, calendar: calendar)
            let event = Reminder.event(dayKey: dayKey, minute: minute)
            let pending = await center.pendingReminders()

            // Nudges count from when the snooze ends and stop before the next dose today.
            let limit = nextDose(after: minute, on: time, in: pending)
                ?? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: time)) ?? ends
            var nudges: [Reminder] = []
            let attempts = followUps.enabled && followUps.intervalMinutes > 0
                ? min(followUps.count, NotificationBudget.maxNudgesPerDose) : 0
            for attempt in stride(from: 1, through: attempts, by: 1) {
                let fire = ends.addingTimeInterval(TimeInterval(attempt * followUps.intervalMinutes * 60))
                if fire < limit {
                    nudges.append(.followUp(dayKey: dayKey, minute: minute, attempt: attempt, at: fire, list: body))
                }
            }

            let snooze = Reminder(id: "\(Reminder.snoozePrefix)\(minute)", kind: .dose, trigger: .at(ends),
                                  title: title, body: body, minute: minute, doseEvent: event)
            let todaysSlot = "\(Reminder.slotPrefix)\(event)"
            await commit(pending: pending, adding: [snooze] + nudges) {
                $0.id.hasPrefix("\(Reminder.followUpPrefix)\(event)-") || ($0.id == todaysSlot && $0.sortDate < ends)
            }
        }
    }

    /// Called when the patient confirms or skips a slot: drop its snooze, today's nudges and any delivered banner.
    func clear(minute: Int) async {
        await serialized { [self] in
            let event = Reminder.event(dayKey: FollowUpPlanner.dayKey(self.now(), calendar: calendar), minute: minute)
            let pending = await center.pendingReminders()
            await commit(pending: pending, adding: []) {
                $0.id == "\(Reminder.snoozePrefix)\(minute)" || $0.id.hasPrefix("\(Reminder.followUpPrefix)\(event)-")
            }
            await center.removeDelivered(minute: minute)
        }
    }

    /// The budget gate, and the only place requests are added. Removes first (including ids about to be
    /// re-added), then adds, so the pending count never passes the cap, even mid-update.
    private func commit(pending: [Reminder], adding new: [Reminder], removing shouldRemove: (Reminder) -> Bool) async {
        let newIDs = Set(new.map(\.id))
        let kept = NotificationBudget.admit(pending.filter { !shouldRemove($0) && !newIDs.contains($0.id) } + new)
        let keptIDs = Set(kept.map(\.id))
        center.removePending(ids: pending.map(\.id).filter { newIDs.contains($0) || !keptIDs.contains($0) })
        for reminder in new where keptIDs.contains(reminder.id) { await center.add(reminder) }
    }

    /// Earliest pending dose reminder today for a slot later than `minute`.
    private func nextDose(after minute: Int, on time: Date, in pending: [Reminder]) -> Date? {
        let today = calendar.startOfDay(for: time)
        return pending.compactMap { reminder -> Date? in
            guard reminder.kind == .dose, !reminder.id.hasPrefix(Reminder.snoozePrefix), reminder.minute > minute else { return nil }
            switch reminder.trigger {
            case .daily(let m): return calendar.date(byAdding: .minute, value: m, to: today)
            case .at(let date): return calendar.isDate(date, inSameDayAs: time) ? date : nil
            }
        }.min()
    }

    /// Runs scheduling operations one at a time, so two overlapping calls can't both read the same
    /// pending list and together pass the cap.
    private func serialized(_ operation: @escaping () async -> Void) async {
        let task: Task<Void, Never> = lock.withLock {
            let previous = tail
            let next = Task { await previous?.value; await operation() }
            tail = next
            return next
        }
        await task.value
    }
}

/// `ReminderCenter` backed by iOS. Only `NotificationScheduler.shared` holds one.
final class SystemReminderCenter: ReminderCenter {
    private let center = UNUserNotificationCenter.current()

    func pendingReminders() async -> [Reminder] {
        await center.pendingNotificationRequests().map(Reminder.init(request:))
    }

    func add(_ reminder: Reminder) async {
        try? await center.add(reminder.request(calendar: .current))
    }

    func removePending(ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func removeDelivered(minute: Int) async {
        let delivered = await center.deliveredNotifications()
        let ids = delivered
            .filter { ($0.request.content.userInfo["minute"] as? Int) == minute }
            .map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func removeDelivered(ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}

private extension Reminder {
    init(request: UNNotificationRequest) {
        let info = request.content.userInfo
        let id = request.identifier
        let legacyKind: Kind = id.hasPrefix(Reminder.slotPrefix) || id.hasPrefix(Reminder.snoozePrefix) ? .dose : .followUp
        let trigger: Trigger
        if let calendarTrigger = request.trigger as? UNCalendarNotificationTrigger, calendarTrigger.repeats {
            let c = calendarTrigger.dateComponents
            trigger = .daily(minute: (c.hour ?? 0) * 60 + (c.minute ?? 0))
        } else {
            let next = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                ?? (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            trigger = .at(next ?? .distantFuture)
        }
        self.init(id: id, kind: (info["kind"] as? Int).flatMap(Kind.init(rawValue:)) ?? legacyKind,
                  trigger: trigger, title: request.content.title, body: request.content.body,
                  minute: info["minute"] as? Int ?? 0, doseEvent: info["event"] as? String)
    }

    func request(calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // A heads-up, not a due dose: no DOSE category, so no Snooze action. A Snooze tap on the horizon notice
        // would otherwise reach `NotificationDelegate` and add a bogus snooze for its `noSlot` minute.
        if kind == .refill || isPRNAvailability || isHorizonNotice {
            content.interruptionLevel = .active
        } else {
            content.categoryIdentifier = NotificationScheduler.categoryID
            content.interruptionLevel = .timeSensitive
        }
        var info: [String: Any] = ["minute": minute, "kind": kind.rawValue]
        if let doseEvent { info["event"] = doseEvent }
        content.userInfo = info

        let components: DateComponents
        let repeats: Bool
        switch trigger {
        case .daily(let minute):
            components = DateComponents(hour: minute / 60, minute: minute % 60)
            repeats = true
        case .at(let date):
            components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            repeats = false
        }
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: repeats))
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == NotificationScheduler.snoozeActionID else { return }
        let content = response.notification.request.content
        let minute = content.userInfo["minute"] as? Int ?? 0
        let length = UserDefaults.standard.object(forKey: MealTimes.Key.snooze) as? Int ?? 10
        await NotificationScheduler.shared.snooze(title: content.title, body: content.body,
                                                  minute: minute, minutes: length)
    }
}

/// Rebuilds all reminders from the stored medications. Safe to call often.
@MainActor
enum Rescheduler {
    static func run(_ context: ModelContext) async {
        let descriptor = FetchDescriptor<Medication>(predicate: #Predicate { $0.isActive })
        let meds = (try? context.fetch(descriptor)) ?? []
        let meals = MealTimes.current
        // Special-timing re-review: a rule-driven time change becomes an in-app prompt (no notification), and
        // the specs below keep the confirmed rule's times until the patient decides.
        if meds.map({ $0.reconcileTiming(meals: meals) }).contains(true) { try? context.save() }

        let today = Calendar.current.startOfDay(for: .now)
        // From yesterday: an as-needed dose late last night can still set today's "next dose OK" time.
        let since = Calendar.current.date(byAdding: .day, value: -1, to: today) ?? today
        let eventDescriptor = FetchDescriptor<DoseEvent>(predicate: #Predicate { $0.day >= since })
        let events = (try? context.fetch(eventDescriptor)) ?? []
        let resolved = Set(events.filter { $0.day >= today }
            .map { ResolvedDose(day: $0.day, minute: $0.slotMinute, medicationID: $0.medicationID) })

        await NotificationScheduler.shared.reschedule(
            specs: meds.map(\.spec),
            names: Dictionary(uniqueKeysWithValues: meds.map { ($0.id, $0.displayName) }),
            meals: meals,
            followUps: .current,
            resolved: resolved,
            refills: meds.map(\.refillSupply),
            sync: RefillSyncSettings.current.activeTarget,
            prn: meds.compactMap { $0.prnPlan(doses: events) })
    }
}
