import XCTest
@testable import MedReminder

/// Renewal ladder rules (pure): when no refills are left, one "start renewal" alert at runout - 10 days for a
/// ~30-day script (days of supply <= 45) or runout - 14 days for a ~90-day script, on top of the -7/-5 alerts.
final class RenewalLadderTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ month: Int, _ day: Int, _ h: Int = 0, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: h))!
    }

    private func supply(_ frequency: Frequency = .timesDaily(1), quantity: Int? = 30, filled: Date?,
                        refills: Int?) -> RefillSupply {
        RefillSupply(medicationID: UUID(), name: "Metformin 500 mg", frequency: frequency, weekdays: Set(1...7),
                     quantity: quantity, fillDate: filled, refillsRemaining: refills)
    }

    // MARK: Classification

    func testScriptLengthBoundaryAt45Days() {
        XCTAssertEqual(RefillPlanner.renewalDaysBefore(daysSupply: 30), 10)
        XCTAssertEqual(RefillPlanner.renewalDaysBefore(daysSupply: 45), 10)
        XCTAssertEqual(RefillPlanner.renewalDaysBefore(daysSupply: 46), 14)
        XCTAssertEqual(RefillPlanner.renewalDaysBefore(daysSupply: 90), 14)
    }

    func testClassificationUsesDaysSupplyNotQuantity() {
        let now = date(10, 18, 9)
        XCTAssertEqual(RefillPlanner.renewalAlert(supply(quantity: 45, filled: date(10, 18), refills: 0),
                                                  now: now, calendar: cal)?.daysBefore, 10)
        XCTAssertEqual(RefillPlanner.renewalAlert(supply(quantity: 46, filled: date(10, 18), refills: 0),
                                                  now: now, calendar: cal)?.daysBefore, 14)
        // 90 tablets twice daily is 45 days of supply: a ~30-day script by the rule.
        XCTAssertEqual(RefillPlanner.renewalAlert(supply(.timesDaily(2), quantity: 90, filled: date(10, 18), refills: 0),
                                                  now: now, calendar: cal)?.daysBefore, 10)
    }

    // MARK: Alert dates

    func testThirtyDayScriptRenewalAtRunoutMinus10() {
        let s = supply(quantity: 30, filled: date(10, 1), refills: 0)          // runs out Oct 31
        XCTAssertEqual(RefillPlanner.renewalAlert(s, now: date(10, 18, 8), calendar: cal),
                       RefillAlert(daysBefore: 10, fireDate: date(10, 21, 10)))
        // Additive: the -7/-5 alerts are exactly as without the ladder.
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 18, 8), calendar: cal).map(\.daysBefore), [7, 5])
    }

    func testNinetyDayScriptRenewalAtRunoutMinus14() {
        let s = supply(quantity: 90, filled: date(10, 18), refills: 0)         // runs out Jan 16, 2027
        XCTAssertEqual(RefillPlanner.renewalAlert(s, now: date(10, 18, 9), calendar: cal),
                       RefillAlert(daysBefore: 14, fireDate: date(1, 2, 10, year: 2027)))
    }

    func testRenewalIsNeverSentLate() {
        let s = supply(quantity: 30, filled: date(10, 1), refills: 0)          // -10 is Oct 21 10:00
        XCTAssertNil(RefillPlanner.renewalAlert(s, now: date(10, 21, 10), calendar: cal))
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 22), calendar: cal).map(\.daysBefore), [7, 5])
        let ranOut = supply(quantity: 30, filled: date(9, 1), refills: 0)
        XCTAssertNil(RefillPlanner.renewalAlert(ranOut, now: date(10, 18), calendar: cal))
    }

    // MARK: When there is no ladder

    func testNoRenewalWhenRefillsLeftOrUnknown() {
        let now = date(10, 18, 8)
        for refills in [1, 2, 5, nil] as [Int?] {
            let s = supply(quantity: 30, filled: date(10, 1), refills: refills)
            XCTAssertNil(RefillPlanner.renewalAlert(s, now: now, calendar: cal), "refills \(String(describing: refills))")
            XCTAssertEqual(RefillPlanner.alerts(s, now: now, calendar: cal),
                           RefillPlanner.alerts(supply(quantity: 30, filled: date(10, 1), refills: nil), now: now, calendar: cal))
        }
        XCTAssertEqual(NotificationBudget.refillReminders(supplies: [supply(quantity: 30, filled: date(10, 1), refills: 2)],
                                                          now: now, calendar: cal).count, 2)
    }

    func testNoRenewalWithoutQuantityOrFillDate() {
        XCTAssertNil(RefillPlanner.renewalAlert(supply(quantity: nil, filled: date(10, 1), refills: 0),
                                                now: date(10, 18), calendar: cal))
        XCTAssertNil(RefillPlanner.renewalAlert(supply(quantity: 30, filled: nil, refills: 0),
                                                now: date(10, 18), calendar: cal))
    }

    func testAsNeededIsExcludedFromRenewalLikeRefills() {
        let prn = supply(.asNeeded, quantity: 30, filled: date(10, 1), refills: 0)
        XCTAssertEqual(RefillPlanner.status(prn, now: date(10, 18), calendar: cal), .asNeeded)
        XCTAssertNil(RefillPlanner.renewalAlert(prn, now: date(10, 18), calendar: cal))
        XCTAssertTrue(NotificationBudget.refillReminders(supplies: [prn], now: date(10, 18), calendar: cal).isEmpty)
    }

    // MARK: Refill count and the new-bottle prompt

    func testRefillsAfterRefillCountsDownAndFloorsAtZero() {
        XCTAssertEqual(RefillPlanner.refillsAfterRefill(3), 2)
        XCTAssertEqual(RefillPlanner.refillsAfterRefill(1), 0)
        XCTAssertEqual(RefillPlanner.refillsAfterRefill(0), 0)
        XCTAssertNil(RefillPlanner.refillsAfterRefill(nil))
    }

    func testNewBottlePromptAtRunoutWithNoRefillsOrAfterRenewal() {
        let s = supply(quantity: 30, filled: date(10, 1), refills: 0)          // runs out Oct 31
        XCTAssertFalse(RefillPlanner.offersNewBottleScan(s, reviewPending: false, now: date(10, 20), calendar: cal))
        XCTAssertTrue(RefillPlanner.offersNewBottleScan(s, reviewPending: false, now: date(10, 31, 12), calendar: cal))
        XCTAssertTrue(RefillPlanner.offersNewBottleScan(s, reviewPending: false, now: date(11, 5), calendar: cal))
        for refills in [1, nil] as [Int?] {
            let other = supply(quantity: 30, filled: date(10, 1), refills: refills)
            XCTAssertFalse(RefillPlanner.offersNewBottleScan(other, reviewPending: false, now: date(11, 5), calendar: cal))
        }
        XCTAssertTrue(RefillPlanner.offersNewBottleScan(s, reviewPending: true, now: date(10, 20), calendar: cal))
    }

    @MainActor func testRefillsText() {
        XCTAssertEqual(RefillStatusView.refillsText(2), "2 refills left")
        XCTAssertEqual(RefillStatusView.refillsText(1), "1 refill left")
        XCTAssertEqual(RefillStatusView.refillsText(0), "No refills left — renewal needed")
    }

    // MARK: Changed fields on a rescan

    private func record() -> MedicationDraft {
        var d = MedicationDraft()
        d.name = "Metformin"; d.strength = "500 mg"
        d.instructions = "Take 1 tablet by mouth twice daily with meals"
        d.frequency = .timesDaily(2); d.relation = .with
        d.quantity = 60; d.fillDate = date(9, 18); d.refillsRemaining = 0
        return d
    }

    func testDiffIsEmptyWhenNothingChanged() {
        var same = record()
        same.name = "METFORMIN"                                     // case and spacing only
        same.instructions = "TAKE 1 TABLET BY MOUTH  TWICE DAILY WITH MEALS"
        same.fillDate = date(9, 18, 15)                             // same calendar day
        XCTAssertEqual(same.changes(from: record(), calendar: cal), [])
    }

    func testDiffListsExactlyTheChangedFields() {
        var scan = record()
        scan.instructions = "Take 1 tablet by mouth three times daily with meals"
        scan.frequency = .timesDaily(3)
        scan.quantity = 90
        scan.fillDate = date(10, 18)
        scan.refillsRemaining = 3
        let changes = scan.changes(from: record(), calendar: cal)
        XCTAssertEqual(changes.map(\.field), [.instructions, .frequency, .quantity, .fillDate, .refillsRemaining])
        let frequency = changes.first { $0.field == .frequency }
        XCTAssertEqual(frequency?.old, "Twice daily")
        XCTAssertEqual(frequency?.new, "3 times daily")
        XCTAssertEqual(changes.first { $0.field == .refillsRemaining }?.new, "3")
    }

    func testDiffFlagsUnreadFrequencyRelationDaysAndName() {
        var scan = record()
        scan.frequency = nil                                        // unreadable on the new label
        scan.relation = .before
        scan.weekdays = [2, 4, 6]
        scan.name = "Metoprolol"
        scan.refillsRemaining = nil
        let changes = scan.changes(from: record(), calendar: cal)
        XCTAssertEqual(changes.map(\.field), [.name, .frequency, .relation, .weekdays, .refillsRemaining])
        XCTAssertEqual(changes.first { $0.field == .frequency }?.new, "Not read — choose below")
        XCTAssertEqual(changes.first { $0.field == .refillsRemaining }?.new, "Not set")

        var prn = record(); prn.frequency = .asNeeded
        var prnScan = prn; prnScan.weekdays = []                    // PRN has no days to compare
        XCTAssertEqual(prnScan.changes(from: prn, calendar: cal), [])
    }
}

/// Renewal alerts go through the same `reschedule` -> `commit` budget gate, in the refill tier.
/// Uses `FakeReminderCenter` and `Clock` from NotificationBudgetTests.swift.
final class RenewalSchedulingTests: XCTestCase {
    let meals = MealTimes.standard
    var cal = Calendar(identifier: .gregorian)
    let slotMinutes = [6 * 60, 8 * 60, 10 * 60, 12 * 60, 14 * 60, 16 * 60, 18 * 60, 20 * 60]
    let maxNudges = FollowUpSettings(enabled: true, intervalMinutes: 15, count: 3)

    private func date(_ day: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h))!
    }

    private func spec(days: Set<Int> = Set(1...7), custom: [Int]) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .timesDaily(custom.count), relation: .none,
                       weekdays: days, customMinutes: custom)
    }

    private func supply(_ spec: MedicationSpec, quantity: Int? = 30, filled: Date?, refills: Int?) -> RefillSupply {
        RefillSupply(medicationID: spec.id, name: "Metformin 500 mg", frequency: spec.frequency,
                     weekdays: spec.weekdays, quantity: quantity, fillDate: filled, refillsRemaining: refills)
    }

    private func refillTier(_ center: FakeReminderCenter) -> [Reminder] {
        center.pending.values.filter { $0.id.hasPrefix(Reminder.refillPrefix) }.sorted { $0.id < $1.id }
    }

    private func reschedule(_ scheduler: NotificationScheduler, _ specs: [MedicationSpec], _ supplies: [RefillSupply],
                            followUps: FollowUpSettings = .init()) async {
        await scheduler.reschedule(specs: specs, names: Dictionary(uniqueKeysWithValues: specs.map { ($0.id, "Med") }),
                                   meals: meals, followUps: followUps, resolved: [], refills: supplies)
    }

    func testRenewalAlertIsAddedToRefillTierWithStableID() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1), refills: 0)])     // runs out Oct 31

        let id = med.id.uuidString
        XCTAssertEqual(Set(refillTier(center).map(\.id)), ["refill-\(id)-7", "refill-\(id)-5", "refill-\(id)-renewal"])
        let renewal = center.pending["refill-\(id)-renewal"]
        XCTAssertEqual(renewal?.kind, .refill)
        XCTAssertEqual(renewal?.minute, Reminder.noSlot)
        XCTAssertNil(renewal?.doseEvent)
        XCTAssertEqual(renewal?.sortDate, date(21, 10))
        XCTAssertEqual(renewal?.title, Reminder.renewalTitle)
        let body = renewal?.body ?? ""
        XCTAssertTrue(body.contains("Metformin 500 mg"))
        XCTAssertTrue(body.contains("no refills left"))
        XCTAssertTrue(body.contains("prescriber's office"))
        XCTAssertEqual(center.pending["refill-\(id)-7"]?.body, "Metformin 500 mg — about 7 days left.")
    }

    func testRenewalReplacedNotDuplicatedAndRemovedWhenRefillsKnown() async {
        let med = spec(custom: [8 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1), refills: 1)])
        XCTAssertEqual(refillTier(center).count, 2)                                         // refills left: as today

        // Marked refilled: last refill used, new fill. The ladder starts for this bottle.
        let refilled = supply(med, quantity: 30, filled: date(18), refills: RefillPlanner.refillsAfterRefill(1))
        await reschedule(scheduler, [med], [refilled])                                      // runs out Nov 17
        await reschedule(scheduler, [med], [refilled])
        XCTAssertEqual(refillTier(center).count, 3)
        XCTAssertEqual(center.pending["refill-\(med.id.uuidString)-renewal"]?.sortDate,
                       cal.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 10)))

        // Renewed with refills: the renewal alert goes, -7/-5 stay.
        await reschedule(scheduler, [med], [supply(med, quantity: 30, filled: date(18), refills: 2)])
        XCTAssertEqual(refillTier(center).map(\.id).sorted(),
                       ["refill-\(med.id.uuidString)-5", "refill-\(med.id.uuidString)-7"])
        await reschedule(scheduler, [med], [supply(med, quantity: 30, filled: date(18), refills: nil)])
        XCTAssertEqual(refillTier(center).count, 2)
    }

    func testAsNeededWithNoRefillsSchedulesNothing() async {
        let med = MedicationSpec(id: UUID(), frequency: .asNeeded, relation: .none, weekdays: Set(1...7), customMinutes: [])
        let center = FakeReminderCenter(), clock = Clock(date(18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], [supply(med, filled: date(1), refills: 0)])
        XCTAssertTrue(refillTier(center).isEmpty)
    }

    // MARK: Budget

    func testWorstCaseConstantsWithRenewalsFitUnderCap() {
        XCTAssertEqual(NotificationBudget.maxRenewalRequests, 6)                // one per medication
        XCTAssertEqual(NotificationBudget.maxDoseRequests + NotificationBudget.maxRefillRequests
                       + NotificationBudget.maxRenewalRequests, 50)
        XCTAssertLessThanOrEqual(NotificationBudget.maxDoseRequests + NotificationBudget.maxRefillRequests
                                 + NotificationBudget.maxRenewalRequests, NotificationBudget.cap)
    }

    func testWorstCaseWithRenewalsNeverPassesCapAndKeepsDosesAndRefillTier() async {
        let specs = [spec(days: [1, 3, 5, 7], custom: slotMinutes), spec(days: [2, 4, 6], custom: slotMinutes)]
            + (0..<4).map { _ in spec(custom: slotMinutes) }
        XCTAssertNoThrow(try ScheduleEngine.validate(specs, meals: meals))
        let supplies = specs.map { supply($0, quantity: 480, filled: date(19), refills: 0) }
        let center = FakeReminderCenter(), clock = Clock(date(19, 0))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        let refillTierMax = NotificationBudget.maxRefillRequests + NotificationBudget.maxRenewalRequests
        func doses() -> [Reminder] {
            NotificationBudget.doseReminders(specs: specs, names: [:], meals: meals, now: clock.now, calendar: cal)
        }
        func check(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertLessThanOrEqual(center.pending.count, NotificationBudget.cap, file: file, line: line)
            XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap, file: file, line: line)
            let evicted = Set(doses().map(\.id)).subtracting(center.pending.keys)
            XCTAssertTrue(evicted.isEmpty, "dose reminders evicted: \(evicted.sorted())", file: file, line: line)
            XCTAssertEqual(refillTier(center).count, refillTierMax, file: file, line: line)
            XCTAssertEqual(refillTier(center).filter { $0.id.hasSuffix("-renewal") }.count,
                           NotificationBudget.maxRenewalRequests, file: file, line: line)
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
        // 24 doses + 8 snoozes + 18 refill-tier alerts leave at most 10 for nudges.
        XCTAssertLessThanOrEqual(center.pending.values.filter { $0.kind == .followUp }.count,
                                 NotificationBudget.cap - 24 - slotMinutes.count - refillTierMax)
    }
}
