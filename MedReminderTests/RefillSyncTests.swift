import XCTest
@testable import MedReminder

/// RefillSync planner rules (pure): one sync date, per-medication gap, and short fills (never stretched doses).
final class SyncPlannerTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ month: Int, _ day: Int, _ h: Int = 0, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: h))!
    }

    private func supply(_ name: String, _ frequency: Frequency = .timesDaily(1), days: Set<Int> = Set(1...7),
                        quantity: Int? = 30, filled: Date?, refills: Int? = nil) -> RefillSupply {
        RefillSupply(medicationID: UUID(), name: name, frequency: frequency, weekdays: days,
                     quantity: quantity, fillDate: filled, refillsRemaining: refills)
    }

    private func row(_ plan: SyncPlan, _ name: String) -> SyncRow? { plan.rows.first { $0.name == name } }

    // MARK: Proposal and targets

    func testDefaultProposalIsEarliestUpcomingRunout() {
        let supplies = [supply("A", filled: date(10, 1)),                      // runs out Oct 31
                        supply("B", filled: date(10, 10)),                     // Nov 9
                        supply("C", quantity: 90, filled: date(10, 5))]        // Jan 3
        let plan = SyncPlanner.plan(supplies, target: .earliestRunout, now: date(10, 18, 9), calendar: cal)
        XCTAssertEqual(plan.syncDate, date(10, 31))
        XCTAssertEqual(row(plan, "A")?.action, .refillOnSyncDate)
        XCTAssertEqual(row(plan, "B")?.action, .refillEarly(days: 9))
        XCTAssertEqual(row(plan, "C")?.action, .refillEarly(days: 64))
        XCTAssertTrue(plan.rows.allSatisfy { $0.shortFillDays == 0 })   // earliest date: nobody runs out first
        XCTAssertTrue(plan.excluded.isEmpty)
    }

    func testDayOfMonthTargetIsNextOccurrence() {
        let now = date(10, 18, 9)
        XCTAssertEqual(SyncPlanner.nextOccurrence(ofDay: 15, onOrAfter: now, calendar: cal), date(11, 15))
        XCTAssertEqual(SyncPlanner.nextOccurrence(ofDay: 18, onOrAfter: now, calendar: cal), date(10, 18))   // today counts
        XCTAssertEqual(SyncPlanner.nextOccurrence(ofDay: 20, onOrAfter: now, calendar: cal), date(10, 20))
        XCTAssertEqual(SyncPlanner.nextOccurrence(ofDay: 31, onOrAfter: date(2, 10, year: 2027), calendar: cal),
                       date(2, 28, year: 2027))                                                       // short month
        XCTAssertEqual(SyncPlanner.nextOccurrence(ofDay: 5, onOrAfter: date(12, 20), calendar: cal),
                       date(1, 5, year: 2027))                                                        // year wrap
        let plan = SyncPlanner.plan([supply("A", filled: date(10, 1))], target: .dayOfMonth(15), now: now, calendar: cal)
        XCTAssertEqual(plan.syncDate, date(11, 15))
    }

    func testSettingsMapToTargets() {
        XCTAssertEqual(RefillSyncSettings(enabled: true, dayOfMonth: 0).target, .earliestRunout)
        XCTAssertEqual(RefillSyncSettings(enabled: true, dayOfMonth: 15).target, .dayOfMonth(15))
        XCTAssertEqual(RefillSyncSettings(enabled: true, dayOfMonth: 15).activeTarget, .dayOfMonth(15))
        XCTAssertNil(RefillSyncSettings(enabled: false, dayOfMonth: 15).activeTarget)
        XCTAssertFalse(RefillSyncSettings.standard.enabled)                     // off until the patient turns it on
        XCTAssertEqual(RefillSyncSettings.dayChoices, Array(1...28))
    }

    // MARK: Gap and short fill

    func testGapShortFillAndExactZeroGap() {
        let supplies = [supply("A", filled: date(10, 1)),                                   // Oct 31: 15 days short
                        supply("B", .timesDaily(2), quantity: 60, filled: date(10, 10)),    // Nov 9: 6 days short
                        supply("C", filled: date(10, 16)),                                  // Nov 15: exactly on it
                        supply("D", quantity: 60, filled: date(10, 18))]                    // Dec 17: 32 days left
        let plan = SyncPlanner.plan(supplies, target: .dayOfMonth(15), now: date(10, 18, 9), calendar: cal)
        XCTAssertEqual(plan.syncDate, date(11, 15))
        XCTAssertEqual(row(plan, "A")?.gapDays, 15)
        XCTAssertEqual(row(plan, "A")?.action, .shortFill(days: 15, doses: 15))
        XCTAssertEqual(row(plan, "B")?.action, .shortFill(days: 6, doses: 12))              // 2 a day
        XCTAssertEqual(row(plan, "C")?.gapDays, 0)
        XCTAssertEqual(row(plan, "C")?.action, .refillOnSyncDate)
        XCTAssertEqual(row(plan, "C")?.shortFillDays, 0)
        XCTAssertEqual(row(plan, "D")?.gapDays, -32)
        XCTAssertEqual(row(plan, "D")?.action, .refillEarly(days: 32))
    }

    func testShortFillDosesRoundUpNeverDown() {
        let mwf: Set<Int> = [2, 4, 6]
        XCTAssertEqual(RefillPlanner.doses(forDays: 7, frequency: .timesDaily(1), weekdays: mwf), 3)   // exact
        XCTAssertEqual(RefillPlanner.doses(forDays: 8, frequency: .timesDaily(1), weekdays: mwf), 4)   // 3.43 -> 4
        XCTAssertEqual(RefillPlanner.doses(forDays: 5, frequency: .everyHours(8), weekdays: Set(1...7)), 15)
        XCTAssertEqual(RefillPlanner.doses(forDays: 0, frequency: .timesDaily(2), weekdays: Set(1...7)), 0)
        XCTAssertNil(RefillPlanner.doses(forDays: 5, frequency: .asNeeded, weekdays: Set(1...7)))
    }

    func testShortFillWordingAsksThePharmacy() {
        let plan = SyncPlanner.plan([supply("Metformin 500 mg", filled: date(10, 1))], target: .dayOfMonth(15),
                                    now: date(10, 18, 9), calendar: cal)
        let text = SyncPlanner.actionText(plan.rows[0]).lowercased()
        XCTAssertTrue(text.contains("ask your pharmacy for a short fill of about 15 days"))
        XCTAssertTrue(text.contains("to reach your sync date"))
        let summary = SyncPlanner.pharmacistSummary(plan)
        XCTAssertTrue(summary.contains("Metformin 500 mg"))
        XCTAssertTrue(summary.contains("short fill of about 15 days (15 doses)"))
        XCTAssertTrue(summary.contains("every dose as prescribed"))
    }

    // MARK: Safety law

    /// For every plan: whatever runs out before the sync date gets a short fill covering every day up to it
    /// (runout + short fill >= sync date, with enough doses); nothing else gets a short fill; no wording
    /// suggests stretching, skipping or spacing doses; and every alert fires before the medication's own runout.
    func testSafetyInvariantNoDoseIsEverImpliedPastRunout() {
        let frequencies: [Frequency] = [.timesDaily(1), .timesDaily(2), .timesDaily(3), .everyHours(8), .bedtime]
        let now = date(10, 18, 9)
        var checked = 0
        for (i, frequency) in frequencies.enumerated() {
            let supplies = (0..<6).map { k in
                supply("M\(i)-\(k)", frequency, days: k == 5 ? [2, 4, 6] : Set(1...7),
                       quantity: 20 + 17 * k, filled: date(10, 1 + 3 * k), refills: k % 2 == 0 ? 0 : 2)
            }
            for target in [SyncTarget.earliestRunout] + (1...28).map(SyncTarget.dayOfMonth) {
                let plan = SyncPlanner.plan(supplies, target: target, now: now, calendar: cal)
                guard let syncDate = plan.syncDate else { continue }
                for row in plan.rows {
                    let s = supplies.first(where: { $0.medicationID == row.medicationID })!
                    let covered = cal.date(byAdding: .day, value: row.shortFillDays, to: row.runout)!
                    XCTAssertGreaterThanOrEqual(covered, syncDate, "\(row.name) uncovered before \(syncDate)")
                    if case .shortFill(let days, let doses) = row.action {
                        XCTAssertEqual(days, row.gapDays)
                        let perDay = RefillPlanner.dosesPerDay(s.frequency, weekdays: s.weekdays)!
                        XCTAssertGreaterThanOrEqual(Double(doses) + 1e-9, Double(days) * perDay)
                    } else {
                        XCTAssertLessThanOrEqual(row.gapDays, 0)
                    }
                    XCTAssertLessThanOrEqual(SyncPlanner.alertAnchor(row, syncDate: syncDate), row.runout)
                    for reminder in SyncPlanner.reminders(row, syncDate: syncDate, now: now, calendar: cal) {
                        XCTAssertLessThan(reminder.sortDate, row.runout, "\(reminder.id) fires after runout")
                    }
                    let words = (SyncPlanner.actionText(row) + SyncPlanner.pharmacistSummary(plan)).lowercased()
                    for banned in ["stretch", "skip", "every other", "fewer dose", "half dose", "make it last"] {
                        XCTAssertFalse(words.contains(banned), "suggests '\(banned)'")
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 500)
    }

    // MARK: Eligibility

    func testExclusionsAndRenewalFlag() {
        let supplies = [supply("Prn", .asNeeded, filled: date(10, 1)),
                        supply("NoQty", quantity: nil, filled: date(10, 1)),
                        supply("NoDate", filled: nil),
                        supply("Out", filled: date(9, 1)),                                  // ran out Oct 1
                        supply("Renew", filled: date(10, 10), refills: 0),                  // Nov 9
                        supply("Ok", filled: date(10, 12), refills: 3)]                     // Nov 11
        let plan = SyncPlanner.plan(supplies, target: .earliestRunout, now: date(10, 18, 9), calendar: cal)
        XCTAssertEqual(plan.rows.map(\.name), ["Renew", "Ok"])
        XCTAssertEqual(plan.syncDate, date(11, 9))                       // excluded runouts don't set the date
        XCTAssertEqual(row(plan, "Renew")?.renewalNeeded, true)
        XCTAssertEqual(row(plan, "Ok")?.renewalNeeded, false)
        let reasons = Dictionary(uniqueKeysWithValues: plan.excluded.map { ($0.name, $0.reason) })
        XCTAssertEqual(reasons["Prn"], .asNeeded)
        XCTAssertEqual(reasons["NoQty"], .needsDetails(quantity: true, fillDate: false))
        XCTAssertEqual(reasons["NoDate"], .needsDetails(quantity: false, fillDate: true))
        XCTAssertEqual(reasons["Out"], .ranOut(runout: date(10, 1)))

        XCTAssertTrue(SyncPlanner.exclusionText(.asNeeded).contains("As-needed"))
        XCTAssertTrue(SyncPlanner.exclusionText(.needsDetails(quantity: true, fillDate: false)).contains("quantity dispensed"))
        XCTAssertTrue(SyncPlanner.exclusionText(.needsDetails(quantity: false, fillDate: true)).contains("fill date"))
        XCTAssertTrue(SyncPlanner.renewalText.contains("Renewal needed first"))
        XCTAssertTrue(SyncPlanner.pharmacistSummary(plan).contains("Not included: Prn, NoQty, NoDate, Out."))
    }

    func testNothingSyncableHasNoDate() {
        let plan = SyncPlanner.plan([supply("Prn", .asNeeded, filled: date(10, 1))], target: .dayOfMonth(15),
                                    now: date(10, 18), calendar: cal)
        XCTAssertNil(plan.syncDate)
        XCTAssertTrue(plan.rows.isEmpty)
        XCTAssertEqual(plan.excluded.count, 1)
        XCTAssertTrue(NotificationBudget.refillReminders(supplies: [supply("Prn", .asNeeded, filled: date(10, 1))],
                                                         now: date(10, 18), calendar: cal, sync: .dayOfMonth(15)).isEmpty)
    }
}

/// Synced refill and renewal alerts go through the same `reschedule` -> `commit` budget gate, refill tier.
/// Uses `FakeReminderCenter` and `Clock` from NotificationBudgetTests.swift.
final class RefillSyncSchedulingTests: XCTestCase {
    let meals = MealTimes.standard
    var cal: Calendar = {                       // UTC: no DST day (e.g. Nov 1) shifts the 10:00 alert times
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let slotMinutes = [6 * 60, 8 * 60, 10 * 60, 12 * 60, 14 * 60, 16 * 60, 18 * 60, 20 * 60]
    let maxNudges = FollowUpSettings(enabled: true, intervalMinutes: 15, count: 3)

    private func date(_ month: Int, _ day: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h))!
    }

    private func spec(days: Set<Int> = Set(1...7), custom: [Int]) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .timesDaily(custom.count), relation: .none,
                       weekdays: days, customMinutes: custom)
    }

    private func supply(_ spec: MedicationSpec, name: String = "Med", quantity: Int? = 30, filled: Date?,
                        refills: Int? = nil) -> RefillSupply {
        RefillSupply(medicationID: spec.id, name: name, frequency: spec.frequency, weekdays: spec.weekdays,
                     quantity: quantity, fillDate: filled, refillsRemaining: refills)
    }

    private func refillTier(_ center: FakeReminderCenter) -> [Reminder] {
        center.pending.values.filter { $0.id.hasPrefix(Reminder.refillPrefix) }.sorted { $0.id < $1.id }
    }

    private func reschedule(_ scheduler: NotificationScheduler, _ specs: [MedicationSpec], _ supplies: [RefillSupply],
                            sync: SyncTarget?, followUps: FollowUpSettings = .init()) async {
        await scheduler.reschedule(specs: specs, names: Dictionary(uniqueKeysWithValues: specs.map { ($0.id, "Med") }),
                                   meals: meals, followUps: followUps, resolved: [], refills: supplies, sync: sync)
    }

    func testSyncedAlertsCountBackFromSyncDateAndShortFillMedsKeepTheirRunout() async {
        let early = spec(custom: [8 * 60]), late = spec(custom: [20 * 60])
        let supplies = [supply(early, name: "Lisinopril 10 mg", filled: date(10, 10)),     // Nov 9: 6 days short
                        supply(late, name: "Atorvastatin 20 mg", quantity: 60, filled: date(10, 18))]   // Dec 17
        let center = FakeReminderCenter(), clock = Clock(date(10, 18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [early, late], supplies, sync: .dayOfMonth(15))          // sync date Nov 15

        let e = early.id.uuidString, l = late.id.uuidString
        XCTAssertEqual(center.pending["refill-\(l)-7"]?.sortDate, date(11, 8, 10))
        XCTAssertEqual(center.pending["refill-\(l)-5"]?.sortDate, date(11, 10, 10))
        XCTAssertEqual(center.pending["refill-\(l)-7"]?.body,
                       "Atorvastatin 20 mg — your refill sync date is in about 7 days. Refill it early that day.")
        // Runs out before the sync date: alerts stay before its own runout, and ask for the short fill.
        XCTAssertEqual(center.pending["refill-\(e)-7"]?.sortDate, date(11, 2, 10))
        XCTAssertEqual(center.pending["refill-\(e)-5"]?.sortDate, date(11, 4, 10))
        XCTAssertTrue(center.pending["refill-\(e)-7"]?.body.contains("short fill of about 6 days to reach your refill sync date") ?? false)
        XCTAssertEqual(refillTier(center).count, 4)
        XCTAssertTrue(refillTier(center).allSatisfy { $0.kind == .refill && $0.minute == Reminder.noSlot })

        // Dose reminders are identical with sync on or off.
        let doses = center.pending.values.filter { $0.kind == .dose }.sorted { $0.id < $1.id }
        let plain = FakeReminderCenter()
        let unsynced = NotificationScheduler(center: plain, calendar: cal, now: { clock.now })
        await reschedule(unsynced, [early, late], supplies, sync: nil)
        XCTAssertEqual(plain.pending.values.filter { $0.kind == .dose }.sorted { $0.id < $1.id }, doses)
    }

    func testRenewalLadderCountsBackFromSyncDate() async {
        let med = spec(custom: [8 * 60])
        let supplies = [supply(med, quantity: 60, filled: date(10, 18), refills: 0)]          // 60 days: -14
        let center = FakeReminderCenter(), clock = Clock(date(10, 18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [med], supplies, sync: nil)
        XCTAssertEqual(center.pending["refill-\(med.id.uuidString)-renewal"]?.sortDate, date(12, 3, 10))
        await reschedule(scheduler, [med], supplies, sync: .dayOfMonth(15))
        let renewal = center.pending["refill-\(med.id.uuidString)-renewal"]
        XCTAssertEqual(renewal?.sortDate, date(11, 1, 10))                                  // Nov 15 - 14
        XCTAssertTrue(renewal?.body.contains("prescriber's office") ?? false)
        XCTAssertTrue(renewal?.body.contains("until your refill sync date") ?? false)
        XCTAssertEqual(refillTier(center).count, 3)
    }

    func testSyncOffRestoresPerMedicationAlertsExactly() async {
        let a = spec(custom: [8 * 60]), b = spec(custom: [20 * 60])
        let supplies = [supply(a, filled: date(10, 10), refills: 0), supply(b, quantity: 60, filled: date(10, 18))]
        let center = FakeReminderCenter(), clock = Clock(date(10, 18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [a, b], supplies, sync: nil)
        let before = refillTier(center)
        XCTAssertEqual(before, NotificationBudget.refillReminders(supplies: supplies, now: clock.now, calendar: cal)
            .sorted { $0.id < $1.id })

        await reschedule(scheduler, [a, b], supplies, sync: .dayOfMonth(15))
        await reschedule(scheduler, [a, b], supplies, sync: .dayOfMonth(15))
        XCTAssertEqual(refillTier(center).count, before.count)                              // replaced, not added
        XCTAssertNotEqual(refillTier(center), before)

        await reschedule(scheduler, [a, b], supplies, sync: nil)
        XCTAssertEqual(refillTier(center), before)
    }

    func testMedicationAddedLaterJoinsThePlan() async {
        let a = spec(custom: [8 * 60]), c = spec(custom: [20 * 60])
        let center = FakeReminderCenter(), clock = Clock(date(10, 18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        let first = [supply(a, filled: date(10, 10))]                                       // Nov 9
        await reschedule(scheduler, [a], first, sync: .earliestRunout)
        XCTAssertEqual(center.pending["refill-\(a.id.uuidString)-7"]?.sortDate, date(11, 2, 10))

        let both = first + [supply(c, filled: date(10, 3))]                                 // Nov 2: new earliest
        await reschedule(scheduler, [a, c], both, sync: .earliestRunout)
        XCTAssertEqual(center.pending["refill-\(a.id.uuidString)-7"]?.sortDate, date(10, 26, 10))
        XCTAssertEqual(center.pending["refill-\(a.id.uuidString)-5"]?.sortDate, date(10, 28, 10))
        XCTAssertEqual(center.pending["refill-\(c.id.uuidString)-7"]?.sortDate, date(10, 26, 10))
        XCTAssertEqual(refillTier(center).count, 4)
    }

    func testExcludedMedicationsGetNoAlertsWithSync() async {
        let prn = MedicationSpec(id: UUID(), frequency: .asNeeded, relation: .none, weekdays: Set(1...7), customMinutes: [])
        let missing = spec(custom: [8 * 60]), out = spec(custom: [12 * 60])
        let supplies = [supply(prn, filled: date(10, 1), refills: 0), supply(missing, quantity: nil, filled: date(10, 1)),
                        supply(out, filled: date(9, 1))]
        let center = FakeReminderCenter(), clock = Clock(date(10, 18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await reschedule(scheduler, [prn, missing, out], supplies, sync: .dayOfMonth(15))
        XCTAssertTrue(refillTier(center).isEmpty)
    }

    // MARK: Budget

    func testWorstCaseWithSyncActiveNeverPassesCapAndKeepsDoses() async {
        let specs = [spec(days: [1, 3, 5, 7], custom: slotMinutes), spec(days: [2, 4, 6], custom: slotMinutes)]
            + (0..<4).map { _ in spec(custom: slotMinutes) }
        XCTAssertNoThrow(try ScheduleEngine.validate(specs, meals: meals))
        let supplies = specs.map { supply($0, quantity: 480, filled: date(10, 19), refills: 0) }
        let center = FakeReminderCenter(), clock = Clock(date(10, 19, 0))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        let refillTierMax = NotificationBudget.maxRefillRequests + NotificationBudget.maxRenewalRequests
        XCTAssertLessThanOrEqual(NotificationBudget.maxDoseRequests + refillTierMax, NotificationBudget.cap)
        func doses() -> [Reminder] {
            NotificationBudget.doseReminders(specs: specs, names: [:], meals: meals, now: clock.now, calendar: cal)
        }
        func check(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertLessThanOrEqual(center.pending.count, NotificationBudget.cap, file: file, line: line)
            XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap, file: file, line: line)
            let evicted = Set(doses().map(\.id)).subtracting(center.pending.keys)
            XCTAssertTrue(evicted.isEmpty, "dose reminders evicted: \(evicted.sorted())", file: file, line: line)
            XCTAssertEqual(refillTier(center).count, refillTierMax, file: file, line: line)
        }

        await reschedule(scheduler, specs, supplies, sync: .dayOfMonth(15), followUps: maxNudges)
        check()
        XCTAssertEqual(center.pending.count, NotificationBudget.cap)
        for minute in slotMinutes {
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: maxNudges)
            check()
        }
        await reschedule(scheduler, specs, supplies, sync: .earliestRunout, followUps: maxNudges)
        check()
        await reschedule(scheduler, specs, supplies, sync: nil, followUps: maxNudges)
        check()
    }
}
