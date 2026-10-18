import Foundation
import SwiftData
import UserNotifications

/// iOS allows 64 pending local notifications. We schedule one repeating notification per
/// *time slot* (not per drug): at most 8 slots x 7 weekdays = 56, leaving 8 for snoozes.
/// When every weekday has the same slots we use a daily trigger, which needs only <= 8.
final class NotificationScheduler {
    static let shared = NotificationScheduler()
    static let categoryID = "DOSE"
    static let snoozeActionID = "SNOOZE"
    private static let slotPrefix = "slot-"
    private static let snoozePrefix = "snooze-"
    private static let followUpPrefix = "followup-"
    private static let pendingLimit = 64        // iOS cap on pending local notifications
    private static let snoozeReserve = 8        // one snooze per slot, max 8 slots

    private let center = UNUserNotificationCenter.current()

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func registerCategories() {
        let snooze = UNNotificationAction(identifier: Self.snoozeActionID, title: "Snooze", options: [])
        let category = UNNotificationCategory(identifier: Self.categoryID, actions: [snooze],
                                              intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    /// `names` maps medication id -> text shown in the notification body.
    func reschedule(specs: [MedicationSpec], names: [UUID: String], meals: MealTimes,
                    followUps: FollowUpSettings, resolved: Set<ResolvedDose>) async {
        let pending = await center.pendingNotificationRequests()

        // Remember pending snoozes so follow-ups start after them, not before.
        var snoozeUntil: [Int: Date] = [:]
        for request in pending where request.identifier.hasPrefix(Self.snoozePrefix) {
            if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger,
               let date = trigger.nextTriggerDate(),
               let minute = request.content.userInfo["minute"] as? Int {
                snoozeUntil[minute] = date
            }
        }

        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter {
                $0.hasPrefix(Self.slotPrefix) || $0.hasPrefix(Self.followUpPrefix)
            })

        let perDay = (1...7).map { ScheduleEngine.slots(for: specs, on: $0, meals: meals) }
        var slotRequests = 0
        if perDay.dropFirst().allSatisfy({ $0 == perDay[0] }) {
            for slot in perDay[0] { await add(slot, weekday: nil, names: names) }
            slotRequests = perDay[0].count
        } else {
            for (index, slots) in perDay.enumerated() {
                for slot in slots { await add(slot, weekday: index + 1, names: names) }
                slotRequests += slots.count
            }
        }

        // Whatever is left of iOS's 64-notification cap (after slots and snooze reserve) goes to follow-ups.
        let budget = max(0, Self.pendingLimit - slotRequests - Self.snoozeReserve)
        let plan = FollowUpPlanner.plan(specs: specs, meals: meals, settings: followUps, resolved: resolved,
                                        snoozeUntil: snoozeUntil, now: .now, budget: budget)
        for followUp in plan {
            let list = followUp.medicationIDs.compactMap { names[$0] }.joined(separator: "\n")
            let id = "\(Self.followUpPrefix)\(followUp.dayKey)-\(followUp.minute)-\(followUp.attempt)"
            await addFollowUp(id: id, at: followUp.fireDate, attempt: followUp.attempt, list: list, minute: followUp.minute)
        }
    }

    private func addFollowUp(id: String, at date: Date, attempt: Int, list: String, minute: Int) async {
        let title = attempt == 1 ? "Missed dose?" : "Still not confirmed"
        let content = Self.content(title: title, body: "You haven't confirmed:\n\(list)", minute: minute)
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func removeTodaysFollowUps(minute: Int) async {
        let prefix = "\(Self.followUpPrefix)\(FollowUpPlanner.dayKey(.now))-\(minute)-"
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
    }

    private func add(_ slot: DoseSlot, weekday: Int?, names: [UUID: String]) async {
        var components = DateComponents()
        components.hour = slot.minute / 60
        components.minute = slot.minute % 60
        components.weekday = weekday
        let body = slot.medicationIDs.compactMap { names[$0] }.joined(separator: "\n")
        let content = Self.content(title: "Time for your medication", body: body, minute: slot.minute)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let id = "\(Self.slotPrefix)\(weekday ?? 0)-\(slot.minute)"
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func snooze(title: String, body: String, minute: Int, minutes: Int) async {
        let content = Self.content(title: title, body: body, minute: minute)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(minutes, 1) * 60), repeats: false)
        // One snooze per slot; re-snoozing replaces the previous one.
        try? await center.add(UNNotificationRequest(identifier: "\(Self.snoozePrefix)\(minute)",
                                                    content: content, trigger: trigger))

        // Push today's follow-ups back so they count from when the snooze ends.
        await removeTodaysFollowUps(minute: minute)
        let settings = FollowUpSettings.current
        guard settings.enabled, settings.count > 0 else { return }
        let snoozeEnds = Date().addingTimeInterval(TimeInterval(max(minutes, 1) * 60))
        let dayKey = FollowUpPlanner.dayKey(.now)
        for attempt in 1...settings.count {
            let fire = snoozeEnds.addingTimeInterval(TimeInterval(attempt * settings.intervalMinutes * 60))
            await addFollowUp(id: "\(Self.followUpPrefix)\(dayKey)-\(minute)-\(attempt)", at: fire,
                              attempt: attempt, list: body, minute: minute)
        }
    }

    /// Called when the patient confirms or skips a slot: drop its snooze and any delivered banner.
    func clear(minute: Int) async {
        center.removePendingNotificationRequests(withIdentifiers: ["\(Self.snoozePrefix)\(minute)"])
        await removeTodaysFollowUps(minute: minute)
        let delivered = await center.deliveredNotifications()
        let ids = delivered
            .filter { ($0.request.content.userInfo["minute"] as? Int) == minute }
            .map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private static func content(title: String, body: String, minute: Int) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.categoryIdentifier = categoryID
        c.interruptionLevel = .timeSensitive
        c.userInfo = ["minute": minute]
        return c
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

        let today = Calendar.current.startOfDay(for: .now)
        let eventDescriptor = FetchDescriptor<DoseEvent>(predicate: #Predicate { $0.day >= today })
        let events = (try? context.fetch(eventDescriptor)) ?? []
        let resolved = Set(events.map { ResolvedDose(day: $0.day, minute: $0.slotMinute, medicationID: $0.medicationID) })

        await NotificationScheduler.shared.reschedule(
            specs: meds.map(\.spec),
            names: Dictionary(uniqueKeysWithValues: meds.map { ($0.id, $0.displayName) }),
            meals: .current,
            followUps: .current,
            resolved: resolved)
    }
}
