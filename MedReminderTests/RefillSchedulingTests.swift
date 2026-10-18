import XCTest
@testable import MedReminder

/// Refill alerts go through the same `reschedule` -> `commit` budget gate as dose reminders.
/// Uses `FakeReminderCenter` and `Clock` from NotificationBudgetTests.swift.
final class RefillSchedulingTests: XCTestCase {
    let meals = MealTimes.standard
    var cal = Calendar(identifier: .gregorian)
    let slotMinutes = [6 * 60, 8 * 60, 10 * 60, 12 * 60, 14 * 60, 16 * 60, 18 * 60, 20 * 60]
    let maxNudges = FollowUpSettings(enabled: true, intervalMinutes: 15, count: 3)

    private func date(_ day: Int, _ h: Int = 0, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))!
    }

    private func spec(days: Set<Int> = Set(1...7), custom: [Int]) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .timesDaily(custom.count), relation: .none,
                       weekdays: days, customMinutes: custom)
    }

    private func supply(_ spec: MedicationSpec, name: String = "Metformin 500 mg", quantity: Int? = 30,
                        filled: Date?) -> RefillSupply {
        RefillSupply(medicationID: spec.id, name: name, frequency: spec.frequency, weekdays: spec.weekdays,
                     quantity: quantity, fillDate: filled)
    }

    private func at10(month: Int, day: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10))!
    }

    private func refills(_ center: FakeReminderCenter) -> [Reminder] {
        center.pending.values.filter { $0.id.hasPrefix(Reminder.refillPrefix) }.sorted { $0.id < $1.id }
    }

    private func fireDates(_ center: FakeReminderCenter) -> [Date] { refills(center).map(\.sortDate).sorted() }

    private func reschedule(_ scheduler: NotificationScheduler, _ specs: [MedicationSpec], _ supplies: [RefillSupply],
                            followUps: FollowUpSettings = .init()) async {
        await scheduler.reschedule(specs: specs, names: Dictionary(uniqueKeysWithValues: specs.map { ($0.id, "Med") }),
                                   meals: meals, followUps: followUps, resolved: [], refills: supplies)
    }

    func testRefillAlertsAreScheduledInTheRefillTier() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])    // runs out Oct 31

        let alerts = refills(center)
        XCTAssertEqual(Set(alerts.map(\.id)), ["refill-\(med.id.uuidString)-7", "refill-\(med.id.uuidString)-5"])
        XCTAssertTrue(alerts.allSatisfy { $0.kind == .refill && $0.doseEvent == nil && $0.minute == Reminder.noSlot })
        XCTAssertEqual(fireDates(center), [date(24, 10), date(26, 10)])
        let seven = center.pending["refill-\(med.id.uuidString)-7"]
        XCTAssertEqual(seven?.title, Reminder.refillTitle)
        XCTAssertEqual(seven?.body, "Metformin 500 mg — about 7 days left.")
        XCTAssertEqual(center.pending["refill-\(med.id.uuidString)-5"]?.body, "Metformin 500 mg — about 5 days left.")
        XCTAssertNotNil(center.pending["\(Reminder.slotPrefix)0-480"])       // dose reminder untouched
    }

    func testRescheduleReplacesRefillAlertsInsteadOfDuplicating() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        let count = center.pending.count
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        XCTAssertEqual(center.pending.count, count)
        XCTAssertEqual(refills(center).count, 2)

        // Refill: new fill date and quantity move both alerts; still exactly two.
        await reschedule(scheduler, [med], [supply(med, quantity: 60, filled: date(18))])   // runs out Dec 17
        XCTAssertEqual(refills(center).count, 2)
        XCTAssertEqual(fireDates(center), [at10(month: 12, day: 10), at10(month: 12, day: 12)])

        // Frequency change: twice daily halves the supply (60 / 2 = 30 days -> Nov 17).
        var twice = med
        twice.frequency = .timesDaily(2); twice.customMinutes = [8 * 60, 20 * 60]
        await reschedule(scheduler, [twice], [supply(twice, quantity: 60, filled: date(18))])
        XCTAssertEqual(fireDates(center), [at10(month: 11, day: 10), at10(month: 11, day: 12)])
    }

    func testRefillAlertsRemovedWhenNoLongerApplicable() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        XCTAssertEqual(refills(center).count, 2)

        await reschedule(scheduler, [med], [supply(med, quantity: nil, filled: date(1))])     // quantity cleared
        XCTAssertTrue(refills(center).isEmpty)

        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        var prn = supply(med, filled: date(1)); prn.frequency = .asNeeded
        await reschedule(scheduler, [med], [prn])
        XCTAssertTrue(refills(center).isEmpty)

        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        await reschedule(scheduler, [], [])                                                  // medication deleted
        XCTAssertTrue(refills(center).isEmpty)

        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        clock.now = date(25)                                                                 // -7 delivered meanwhile
        center.deliver(upTo: clock.now)
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        XCTAssertEqual(refills(center).map(\.id), ["refill-\(med.id.uuidString)-5"])
        clock.now = date(27)
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])                   // past both: none left
        XCTAssertTrue(refills(center).isEmpty)
    }

    func testAlreadyRanOutSchedulesNothing() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        let filled = cal.date(from: DateComponents(year: 2026, month: 9, day: 1))!            // ran out Oct 1
        await reschedule(scheduler, [med], [supply(med, filled: filled)])
        XCTAssertTrue(refills(center).isEmpty)
    }

    func testSnoozeAndClearKeepRefillAlerts() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1))])
        clock.now = date(18, 8, 5)
        await scheduler.snooze(title: Reminder.doseTitle, body: "Med", minute: 480, minutes: 10, followUps: .init())
        XCTAssertEqual(refills(center).count, 2)
        await scheduler.clear(minute: 480)
        XCTAssertEqual(refills(center).count, 2)
    }

    // MARK: Budget

    func testDoseAndRefillWorstCasesFitUnderCap() {
        XCTAssertEqual(NotificationBudget.maxRefillRequests, 12)                 // 6 medications x 2 alerts
        XCTAssertLessThan(NotificationBudget.maxDoseRequests + NotificationBudget.maxRefillRequests, NotificationBudget.cap)
    }

    func testWorstCaseWithRefillsNeverPassesCapAndKeepsDosesAndRefills() async {
        let specs = [spec(days: [1, 3, 5, 7], custom: slotMinutes), spec(days: [2, 4, 6], custom: slotMinutes)]
            + (0..<4).map { _ in spec(custom: slotMinutes) }
        XCTAssertNoThrow(try ScheduleEngine.validate(specs, meals: meals))
        let supplies = specs.map { supply($0, quantity: 480, filled: date(19)) }
        let center = FakeReminderCenter(), clock = Clock(date(19, 0))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        func doses() -> [Reminder] {
            NotificationBudget.doseReminders(specs: specs, names: [:], meals: meals, now: clock.now, calendar: cal)
        }
        func check(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertLessThanOrEqual(center.pending.count, NotificationBudget.cap, file: file, line: line)
            XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap, file: file, line: line)
            let evicted = Set(doses().map(\.id)).subtracting(center.pending.keys)
            XCTAssertTrue(evicted.isEmpty, "dose reminders evicted: \(evicted.sorted())", file: file, line: line)
            XCTAssertEqual(refills(center).count, NotificationBudget.maxRefillRequests, file: file, line: line)
        }

        await reschedule(scheduler, specs, supplies, followUps: maxNudges)
        check()
        XCTAssertEqual(center.pending.count, NotificationBudget.cap)              // nudges fill the rest, no more

        for minute in slotMinutes {
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: maxNudges)
            check()
        }
        await reschedule(scheduler, specs, supplies, followUps: maxNudges)
        check()
        XCTAssertEqual(center.pending.values.filter { $0.id.hasPrefix(Reminder.snoozePrefix) }.count, slotMinutes.count)
        // 24 doses + 8 snoozes + 12 refills leave at most 16 for nudges.
        XCTAssertLessThanOrEqual(center.pending.values.filter { $0.kind == .followUp }.count,
                       NotificationBudget.cap - 24 - slotMinutes.count - NotificationBudget.maxRefillRequests)
    }

    func testDoseRemindersWinOverRefillsUnderPressure() {
        let start = date(19, 9)
        let doses = (0..<NotificationBudget.cap).map { i in
            Reminder(id: "slot-d\(i)", kind: .dose, trigger: .at(start.addingTimeInterval(TimeInterval(i * 3600))),
                     title: "", body: "", minute: 0, doseEvent: nil)
        }
        let id = UUID()
        let alerts = [RefillAlert(daysBefore: 7, fireDate: start.addingTimeInterval(86_400)),
                      RefillAlert(daysBefore: 5, fireDate: start.addingTimeInterval(3 * 86_400))]
            .map { Reminder.refill(medicationID: id, name: "A", alert: $0) }
        let nudge = Reminder.followUp(dayKey: "d", minute: 0, attempt: 1, at: start, list: "")

        let full = NotificationBudget.admit(alerts + [nudge] + doses)
        XCTAssertEqual(full.count, NotificationBudget.cap)
        XCTAssertEqual(Set(full.map(\.id)), Set(doses.map(\.id)))                   // every dose, no refill

        let roomForOne = NotificationBudget.admit(alerts + [nudge] + doses.dropLast())
        XCTAssertEqual(Set(roomForOne.map(\.id)), Set(doses.dropLast().map(\.id)).union([alerts[0].id]))  // earliest refill; no nudge
    }
}
