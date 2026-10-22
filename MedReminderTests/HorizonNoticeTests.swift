import XCTest
@testable import MedReminder

/// End-of-horizon notice: one fixed-id heads-up at wake-up the day before the first dose the 3-day horizon has
/// not scheduled yet, so a weekday-specific schedule never runs out silently when the app is not opened.
/// The no-DOSE-category / `.active` request content is built in NotificationScheduler.swift's private
/// `Reminder.request(calendar:)` and is not reachable from here; it is a review and real-device item.
final class HorizonNoticeTests: XCTestCase {
    let meals = MealTimes.standard                          // wake 07:00
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    let slotMinutes = [6 * 60, 8 * 60, 10 * 60, 12 * 60, 14 * 60, 16 * 60, 18 * 60, 20 * 60]
    let maxNudges = FollowUpSettings(enabled: true, intervalMinutes: 15, count: 3)
    // Weekdays: 1 = Sunday ... 7 = Saturday. October 2026: the 19th is a Monday, the 21st a Wednesday.
    let monWedFri: Set<Int> = [2, 4, 6]

    private func date(_ month: Int, _ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h, minute: m))!
    }

    private func spec(days: Set<Int> = Set(1...7), custom: [Int]) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .timesDaily(custom.count), relation: .none,
                       weekdays: days, customMinutes: custom)
    }

    private func notice(_ specs: [MedicationSpec], at now: Date, meals: MealTimes? = nil) -> Reminder? {
        NotificationBudget.horizonNotice(specs: specs, meals: meals ?? self.meals, now: now, calendar: cal)
    }

    private func makeScheduler(_ center: FakeReminderCenter, _ clock: Clock) -> NotificationScheduler {
        NotificationScheduler(center: center, calendar: cal, now: { clock.now })
    }

    private func reschedule(_ scheduler: NotificationScheduler, _ specs: [MedicationSpec],
                            names: [UUID: String] = [:], followUps: FollowUpSettings = .init()) async {
        await scheduler.reschedule(specs: specs, names: names, meals: meals, followUps: followUps, resolved: [])
    }

    private func notices(_ center: FakeReminderCenter) -> [Reminder] {
        center.pending.values.filter { $0.id.hasPrefix(Reminder.horizonPrefix) }
    }

    func testAllDailyScheduleHasNoNoticeAndClearsAStaleOne() async {
        let specs = [spec(custom: [8 * 60]), spec(custom: [8 * 60, 20 * 60])]
        XCTAssertNil(notice(specs, at: date(10, 21, 9)))    // daily repeating requests never run out

        let center = FakeReminderCenter(), clock = Clock(date(10, 21, 9))
        await center.add(.horizonNotice(at: date(10, 23, 7)))
        await reschedule(makeScheduler(center, clock), specs)
        XCTAssertTrue(notices(center).isEmpty)
        XCTAssertEqual(center.removedDelivered, [Reminder.horizonNoticeID])     // a delivered one is cleared too
    }

    func testMonWedFriNoticeAtWakeTheDayBeforeTheFirstUnscheduledDose() {
        let med = spec(days: monWedFri, custom: [8 * 60])
        // Opened Wednesday: Wed-Fri are scheduled, so the first missing dose is Monday the 26th.
        for opened in [date(10, 21, 0), date(10, 21, 23, 59)] {
            let n = notice([med], at: opened)
            XCTAssertEqual(n?.trigger, .at(date(10, 25, 7)), "opened \(opened)")
            XCTAssertEqual(n?.id, "horizon-notice")
            XCTAssertEqual(n?.kind, .dose)
            XCTAssertEqual(n?.minute, Reminder.noSlot)
            XCTAssertNil(n?.doseEvent)
        }
    }

    func testEveryOtherDayNoticeFollowsDateParity() {
        let med = MedicationSpec(id: UUID(), frequency: .weekly(.everyOtherDay), relation: .none,
                                 weekdays: Set(1...7), customMinutes: [8 * 60], startDate: date(10, 20, 0))
        // Doses on the 20th, 22nd, 24th...; the horizon from the 21st covers 21-23, so the 24th is first missing.
        XCTAssertEqual(notice([med], at: date(10, 21, 10))?.trigger, .at(date(10, 23, 7)))
    }

    func testDailyMedSharingASlotWithAWeekdayMedRunsOutToo() {
        let daily = spec(custom: [8 * 60])
        // Sharing 08:00 with a Monday-only med makes the 08:00 slot differ by weekday, so it is one-offs every
        // day and the daily med's own reminders stop after 3 days as well.
        let shared = spec(days: [2], custom: [8 * 60])
        XCTAssertEqual(notice([daily, shared], at: date(10, 21, 10))?.trigger, .at(date(10, 23, 7)))
        // At another time the daily slot repeats, and only the Monday dose is missing.
        let apart = spec(days: [2], custom: [20 * 60])
        XCTAssertEqual(notice([daily, apart], at: date(10, 21, 10))?.trigger, .at(date(10, 25, 7)))
    }

    func testWeeklyMedNoticeComesBeforeNextWeeksDose() {
        let weekly = MedicationSpec(id: UUID(), frequency: .weekly(.once), relation: .none,
                                    weekdays: [2], customMinutes: [8 * 60])
        // Nothing in the horizon (Tue-Thu): notice the Sunday before Monday the 26th.
        XCTAssertEqual(notice([weekly], at: date(10, 20, 10))?.trigger, .at(date(10, 25, 7)))
        // Today's dose is in the horizon; next week's (7 days out) is still within the lookahead.
        XCTAssertEqual(notice([weekly], at: date(10, 19, 6))?.trigger, .at(date(10, 25, 7)))
    }

    func testReopeningMovesTheNoticeAndKeepsExactlyOne() async {
        let med = spec(days: monWedFri, custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(10, 21, 9))
        let scheduler = makeScheduler(center, clock)
        await reschedule(scheduler, [med])
        XCTAssertEqual(notices(center).map(\.trigger), [.at(date(10, 25, 7))])

        // The notice fires Sunday 07:00; the patient opens the app at 07:30. Mon 26 is now in the horizon.
        clock.now = date(10, 25, 7, 30)
        center.deliver(upTo: clock.now)
        await reschedule(scheduler, [med])
        XCTAssertEqual(notices(center).map(\.trigger), [.at(date(10, 27, 7))])
        XCTAssertNotNil(center.pending["\(Reminder.slotPrefix)20261026-480"])
        XCTAssertEqual(center.removedDelivered, [Reminder.horizonNoticeID, Reminder.horizonNoticeID])
    }

    func testWorstCaseKeepsTheNoticeAndEvictsNoDose() async {
        XCTAssertEqual(NotificationBudget.maxHorizonNoticeRequests, 1)
        XCTAssertEqual(NotificationBudget.maxDoseRequests, 32)
        let everythingButNudges = NotificationBudget.maxDoseRequests + NotificationBudget.maxPRNRequests
            + NotificationBudget.maxRefillRequests + NotificationBudget.maxRenewalRequests
            + NotificationBudget.maxHorizonNoticeRequests
        XCTAssertEqual(everythingButNudges, 57)
        XCTAssertLessThanOrEqual(everythingButNudges, NotificationBudget.cap)

        // 6 meds, 8 slots, no slot identical on all weekdays: every dose is a one-off.
        let specs = [spec(days: [1, 3, 5, 7], custom: slotMinutes), spec(days: [2, 4, 6], custom: slotMinutes)]
            + (0..<4).map { _ in spec(custom: slotMinutes) }
        let center = FakeReminderCenter(), clock = Clock(date(10, 19, 0))
        let scheduler = makeScheduler(center, clock)
        func check(file: StaticString = #filePath, line: UInt = #line) {
            let doses = NotificationBudget.doseReminders(specs: specs, names: [:], meals: meals, now: clock.now,
                                                         calendar: cal)
            XCTAssertEqual(Set(doses.map(\.id)).subtracting(center.pending.keys), [], "dose evicted", file: file, line: line)
            XCTAssertEqual(notices(center).map(\.trigger), [.at(date(10, 21, 7))], file: file, line: line)
            XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap, file: file, line: line)
        }
        await reschedule(scheduler, specs, followUps: maxNudges)
        check()
        XCTAssertEqual(center.pending.count, NotificationBudget.cap)        // nudges fill the rest, no more
        for minute in slotMinutes {
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: maxNudges)
        }
        await reschedule(scheduler, specs, followUps: maxNudges)
        check()
    }

    func testSnoozeAndClearLeaveTheNoticeAlone() async {
        let med = spec(days: monWedFri, custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(10, 21, 7, 55))
        let scheduler = makeScheduler(center, clock)
        await reschedule(scheduler, [med])
        let before = center.pending[Reminder.horizonNoticeID], cleared = center.removedDelivered.count
        XCTAssertNotNil(before)

        clock.now = date(10, 21, 8, 5)
        await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: 480, minutes: 10, followUps: .init())
        XCTAssertEqual(center.pending[Reminder.horizonNoticeID], before)
        await scheduler.clear(minute: 480)
        XCTAssertEqual(center.pending[Reminder.horizonNoticeID], before)
        XCTAssertEqual(center.removedDelivered.count, cleared)  // only a reschedule clears the delivered notice
    }

    func testCopyIsFixedAndNamesNoMedication() async {
        let med = spec(days: monWedFri, custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(10, 21, 9))
        await reschedule(makeScheduler(center, clock), [med], names: [med.id: "Lisinopril 10 mg"])
        let n = center.pending[Reminder.horizonNoticeID]
        XCTAssertEqual(n?.title, "Keep your reminders on schedule")
        XCTAssertEqual(n?.body, "Open RemindRx to set up your next few days of dose reminders.")
        XCTAssertFalse((n?.title ?? "").contains("Lisinopril"))
        XCTAssertFalse((n?.body ?? "").contains("Lisinopril"))
        XCTAssertEqual(center.pending["\(Reminder.slotPrefix)20261023-480"]?.body, "Lisinopril 10 mg")   // doses still do
    }

    func testCustomWakeAcrossDSTMatchesDoseReminderArithmetic() {
        var early = meals
        early.wake = 5 * 60 + 30
        let monday = spec(days: [2], custom: [8 * 60])
        // Opened Thursday Oct 29: the horizon is Thu-Sat, so Monday Nov 2 is missing; the notice is on
        // Sunday Nov 1, the day US clocks fall back in America/Chicago.
        let n = notice([monday], at: date(10, 29, 10), meals: early)
        let expected = cal.date(byAdding: .minute, value: early.wake, to: cal.startOfDay(for: date(11, 1, 12)))!
        XCTAssertEqual(n?.trigger, .at(expected))
        XCTAssertEqual(cal.component(.day, from: expected), 1)
        // Same arithmetic as a one-off dose reminder at the wake-up minute that day.
        let atWake = spec(days: [1], custom: [early.wake])
        let dose = NotificationBudget.doseReminders(specs: [atWake], names: [:], meals: early, now: date(10, 30, 10),
                                                    calendar: cal).first { $0.id == "\(Reminder.slotPrefix)20261101-330" }
        XCTAssertEqual(dose?.trigger, n?.trigger)
    }
}
