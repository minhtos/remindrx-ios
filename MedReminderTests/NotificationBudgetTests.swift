import XCTest
@testable import MedReminder

/// In-memory stand-in for the system notification center. Records the most requests ever pending at once.
final class FakeReminderCenter: ReminderCenter {
    private(set) var pending: [String: Reminder] = [:]
    private(set) var peak = 0
    private(set) var removedDelivered: [String] = []

    func pendingReminders() async -> [Reminder] { Array(pending.values) }

    func add(_ reminder: Reminder) async {
        pending[reminder.id] = reminder
        peak = max(peak, pending.count)
    }

    func removePending(ids: [String]) {
        for id in ids { pending[id] = nil }
    }

    func removeDelivered(minute: Int) async {}

    func removeDelivered(ids: [String]) { removedDelivered += ids }

    /// iOS drops one-off requests from the pending list once they fire.
    func deliver(upTo date: Date) {
        pending = pending.filter { entry in
            if case .at(let fire) = entry.value.trigger { return fire > date }
            return true
        }
    }
}

final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

final class NotificationBudgetTests: XCTestCase {
    let meals = MealTimes.standard
    var cal = Calendar(identifier: .gregorian)
    let slotMinutes = [6 * 60, 8 * 60, 10 * 60, 12 * 60, 14 * 60, 16 * 60, 18 * 60, 20 * 60]
    /// Asks for more nudges than the budget allows per dose (3 > 2), as often as possible.
    let maxNudges = FollowUpSettings(enabled: true, intervalMinutes: 15, count: 3)

    private func date(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))!
    }

    private func spec(days: Set<Int> = Set(1...7), custom: [Int]) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .timesDaily(custom.count), relation: .none,
                       weekdays: days, customMinutes: custom)
    }

    /// 6 medications, 8 slots every day, and no slot identical on all 7 weekdays, so every dose is a
    /// one-off request: the most the rolling horizon can ever need.
    private func worstCaseSpecs() -> [MedicationSpec] {
        [spec(days: [1, 3, 5, 7], custom: slotMinutes), spec(days: [2, 4, 6], custom: slotMinutes)]
            + (0..<4).map { _ in spec(custom: slotMinutes) }
    }

    private func labels(_ specs: [MedicationSpec]) -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: specs.enumerated().map { ($1.id, "Med \($0 + 1)") })
    }

    private func makeScheduler(_ center: FakeReminderCenter, _ clock: Clock) -> NotificationScheduler {
        NotificationScheduler(center: center, calendar: cal, now: { clock.now })
    }

    private func pending(_ center: FakeReminderCenter, prefix: String) -> [Reminder] {
        center.pending.values.filter { $0.id.hasPrefix(prefix) }.sorted { $0.id < $1.id }
    }

    private func assertWithinBudget(_ center: FakeReminderCenter, keeps doses: [Reminder],
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(center.pending.count, NotificationBudget.cap, file: file, line: line)
        XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap, "pending count passed the cap mid-update",
                                 file: file, line: line)
        let evicted = Set(doses.map(\.id)).subtracting(center.pending.keys)
        XCTAssertTrue(evicted.isEmpty, "dose reminders evicted: \(evicted.sorted())", file: file, line: line)
        let nudges = Dictionary(grouping: center.pending.values.filter { $0.kind == .followUp }) { $0.doseEvent ?? "" }
        XCTAssertTrue(nudges.values.allSatisfy { $0.count <= NotificationBudget.maxNudgesPerDose },
                      "more than \(NotificationBudget.maxNudgesPerDose) nudges for one dose", file: file, line: line)
    }

    func testWorstCaseSixMedsEightSlotsSnoozeEverythingNeverPassesCap() async {
        let specs = worstCaseSpecs()
        XCTAssertNoThrow(try ScheduleEngine.validate(specs, meals: meals))
        let names = labels(specs)
        let center = FakeReminderCenter(), clock = Clock(date(19, 0))
        let scheduler = makeScheduler(center, clock)
        func replenish() async {
            await scheduler.reschedule(specs: specs, names: names, meals: meals, followUps: maxNudges, resolved: [])
        }
        func doses() -> [Reminder] {
            NotificationBudget.doseReminders(specs: specs, names: names, meals: meals, now: clock.now, calendar: cal)
        }

        await replenish()
        XCTAssertEqual(doses().count, 24)
        assertWithinBudget(center, keeps: doses())
        XCTAssertEqual(center.pending.count, NotificationBudget.cap)     // nudges fill what doses leave, no more

        // Snooze every slot at once.
        for minute in slotMinutes {
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: maxNudges)
            assertWithinBudget(center, keeps: doses())
        }
        XCTAssertEqual(pending(center, prefix: Reminder.snoozePrefix).count, slotMinutes.count)
        await replenish()
        assertWithinBudget(center, keeps: doses())
        XCTAssertEqual(pending(center, prefix: Reminder.snoozePrefix).count, slotMinutes.count)

        // Then through the day: each slot fires, is snoozed, re-snoozed, and the horizon is topped up.
        for minute in slotMinutes {
            clock.now = date(19, minute / 60, 1)
            center.deliver(upTo: clock.now)
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: maxNudges)
            let afterFirst = center.pending.count
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: maxNudges)
            XCTAssertEqual(center.pending.count, afterFirst, "re-snooze stacked instead of replacing")
            await replenish()
            assertWithinBudget(center, keeps: doses() + [center.pending["\(Reminder.snoozePrefix)\(minute)"]].compactMap { $0 })
        }

        // Next day the horizon rolls forward a day.
        clock.now = date(20, 0)
        center.deliver(upTo: clock.now)
        await replenish()
        assertWithinBudget(center, keeps: doses())
        XCTAssertEqual(pending(center, prefix: "\(Reminder.slotPrefix)20261022-").count, slotMinutes.count)
        XCTAssertTrue(pending(center, prefix: "\(Reminder.slotPrefix)20261019-").isEmpty)
    }

    func testDoseTierWorstCaseFitsUnderCap() {
        XCTAssertEqual(NotificationBudget.maxDoseRequests, 32)          // 8 slots x 3 days + 8 snoozes
        XCTAssertLessThan(NotificationBudget.maxDoseRequests, NotificationBudget.cap)
        XCTAssertLessThan(NotificationBudget.cap, NotificationBudget.systemLimit)
    }

    func testPriorityDoseThenRefillThenFollowUp() {
        let start = date(19, 9)
        let nudges = (0..<NotificationBudget.cap).map { i in
            Reminder.followUp(dayKey: "d\(i)", minute: 0, attempt: 1, at: start.addingTimeInterval(TimeInterval(i * 60)), list: "")
        }
        let refill = Reminder(id: "refill-1", kind: .refill, trigger: .at(start.addingTimeInterval(7 * 86_400)),
                              title: "", body: "", minute: 0, doseEvent: nil)
        let dose = Reminder(id: "slot-20261021-480", kind: .dose, trigger: .at(start.addingTimeInterval(2 * 86_400)),
                            title: "", body: "", minute: 480, doseEvent: nil)

        let kept = NotificationBudget.admit(nudges + [refill, dose])
        XCTAssertEqual(kept.count, NotificationBudget.cap)
        XCTAssertEqual(kept.prefix(2).map(\.id), [dose.id, refill.id])
        XCTAssertEqual(Set(nudges.map(\.id)).subtracting(kept.map(\.id)), Set(nudges.suffix(2).map(\.id)))  // furthest out go
    }

    func testRollingHorizonIsThreeDays() {
        let uniform = (0..<6).map { _ in MedicationSpec(id: UUID(), frequency: .everyHours(3), relation: .none,
                                                        weekdays: Set(1...7), customMinutes: []) }
        let daily = NotificationBudget.doseReminders(specs: uniform, names: [:], meals: meals, now: date(19, 0), calendar: cal)
        XCTAssertEqual(daily.count, 8)
        XCTAssertTrue(daily.allSatisfy { if case .daily = $0.trigger { return true } else { return false } })

        let specs = worstCaseSpecs()
        let fromMidnight = NotificationBudget.doseReminders(specs: specs, names: [:], meals: meals, now: date(19, 0), calendar: cal)
        XCTAssertEqual(Set(fromMidnight.map { String($0.id.dropFirst(Reminder.slotPrefix.count).prefix(8)) }),
                       ["20261019", "20261020", "20261021"])
        let fromNoon = NotificationBudget.doseReminders(specs: specs, names: [:], meals: meals, now: date(19, 12), calendar: cal)
        XCTAssertEqual(fromNoon.count, 20)                              // 6:00-12:00 today already passed
    }

    func testNudgesCappedAtTwoPerDoseEvent() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(19, 7))
        let scheduler = makeScheduler(center, clock)
        await scheduler.reschedule(specs: [med], names: [med.id: "A"], meals: meals, followUps: maxNudges, resolved: [])
        let prefix = "\(Reminder.followUpPrefix)20261019-480-"
        XCTAssertEqual(pending(center, prefix: prefix).map(\.id), [prefix + "1", prefix + "2"])

        clock.now = date(19, 8, 5)
        await scheduler.snooze(title: Reminder.doseTitle, body: "A", minute: 480, minutes: 10, followUps: maxNudges)
        XCTAssertEqual(pending(center, prefix: prefix).map(\.id), [prefix + "1", prefix + "2"])
    }

    func testSnoozeReplacesInsteadOfStacking() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(19, 7))
        let scheduler = makeScheduler(center, clock)
        await scheduler.reschedule(specs: [med], names: [med.id: "A"], meals: meals, followUps: .init(), resolved: [])

        clock.now = date(19, 8, 5)
        await scheduler.snooze(title: Reminder.doseTitle, body: "A", minute: 480, minutes: 10, followUps: .init())
        let count = center.pending.count
        await scheduler.snooze(title: Reminder.doseTitle, body: "A", minute: 480, minutes: 15, followUps: .init())
        XCTAssertEqual(center.pending.count, count)
        XCTAssertEqual(pending(center, prefix: Reminder.snoozePrefix).map(\.trigger), [.at(date(19, 8, 20))])
        XCTAssertEqual(pending(center, prefix: "\(Reminder.followUpPrefix)20261019-480-").map(\.trigger),
                       [.at(date(19, 8, 50)), .at(date(19, 9, 20))])
        XCTAssertNotNil(center.pending["\(Reminder.slotPrefix)0-480"])  // the daily reminder stays for tomorrow
    }

    func testSnoozeSwapsTodaysOneOffItWouldOverlap() async {
        // B only on day 21's weekday, so the 8:00 slot differs by day and is scheduled as one-offs.
        let a = spec(custom: [8 * 60]), b = spec(days: [cal.component(.weekday, from: date(21, 0))], custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(19, 7, 55))
        let scheduler = makeScheduler(center, clock)
        func replenish() async {
            await scheduler.reschedule(specs: [a, b], names: [a.id: "A", b.id: "B"], meals: meals,
                                       followUps: .init(), resolved: [])
        }
        await replenish()
        let today = "\(Reminder.slotPrefix)20261019-480"
        XCTAssertNotNil(center.pending[today])

        await scheduler.snooze(title: Reminder.doseTitle, body: "A", minute: 480, minutes: 10, followUps: .init())
        XCTAssertNil(center.pending[today])                             // the 8:05 snooze stands in for 8:00
        XCTAssertNotNil(center.pending["\(Reminder.snoozePrefix)480"])
        await replenish()
        XCTAssertNil(center.pending[today])
        XCTAssertNotNil(center.pending["\(Reminder.slotPrefix)20261020-480"])
    }

    func testClearDropsSnoozeAndTodaysNudgesOnly() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(19, 7))
        let scheduler = makeScheduler(center, clock)
        await scheduler.reschedule(specs: [med], names: [med.id: "A"], meals: meals, followUps: .init(), resolved: [])
        clock.now = date(19, 8, 5)
        await scheduler.snooze(title: Reminder.doseTitle, body: "A", minute: 480, minutes: 10, followUps: .init())

        await scheduler.clear(minute: 480)
        XCTAssertTrue(pending(center, prefix: Reminder.snoozePrefix).isEmpty)
        XCTAssertTrue(pending(center, prefix: "\(Reminder.followUpPrefix)20261019-").isEmpty)
        XCTAssertEqual(pending(center, prefix: "\(Reminder.followUpPrefix)20261020-480-").count, 2)
        XCTAssertNotNil(center.pending["\(Reminder.slotPrefix)0-480"])
    }
}
