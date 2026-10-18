import XCTest
import SwiftData
@testable import MedReminder

/// Prompt J: special-timing re-review. A rule that newly applies to (or changes for) a saved medication never
/// moves its reminder times by itself: it waits for the patient as a "Review timing change" prompt, and the
/// reminders keep the confirmed times meanwhile. Uses `FakeReminderCenter` and `Clock` from
/// NotificationBudgetTests.swift.
final class TimingReviewTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    let meals = MealTimes.standard   // wake 7:00, bkfst 8:00, lunch 12:30, dinner 18:00, bed 22:00
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    override func setUpWithError() throws {
        container = try ModelContainer(for: Medication.self, DoseEvent.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    override func tearDown() {
        context = nil
        container = nil
    }

    private func date(_ day: Int, _ h: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h))!
    }

    private func rule(_ name: String) -> SpecialTiming { SpecialTiming.match(name: name)! }

    private func spec(_ f: Frequency = .timesDaily(1), _ r: MealRelation = .none) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: f, relation: r, weekdays: Set(1...7), customMinutes: [])
    }

    private func times(_ med: Medication, _ m: MealTimes? = nil) -> [Int] {
        ScheduleEngine.times(for: med.spec, meals: m ?? meals)
    }

    /// Saved through the normal confirmation flow (the only creation site).
    @MainActor private func saved(_ name: String, _ frequency: Frequency = .timesDaily(1),
                                  _ relation: MealRelation = .none, days: Set<Int> = Set(1...7),
                                  custom: [Int] = []) throws -> Medication {
        var draft = MedicationDraft()
        draft.name = name
        draft.frequency = frequency
        draft.relation = relation
        draft.weekdays = days
        draft.customMinutes = custom
        return try XCTUnwrap(AddMedicationView.insert(draft, into: context))
    }

    /// As saved by an earlier app version, before the table had a rule for it: its times follow no rule.
    @MainActor private func savedBeforeRule(_ name: String, _ frequency: Frequency = .timesDaily(1),
                                            _ relation: MealRelation = .none, days: Set<Int> = Set(1...7),
                                            custom: [Int] = []) throws -> Medication {
        let med = try saved(name, frequency, relation, days: days, custom: custom)
        med.timingRuleID = SpecialTiming.noRuleID
        return med
    }

    @MainActor private func replan(_ scheduler: NotificationScheduler, _ meds: [Medication]) async {
        await scheduler.reschedule(specs: meds.map(\.spec),
                                   names: Dictionary(uniqueKeysWithValues: meds.map { ($0.id, $0.displayName) }),
                                   meals: meals, followUps: .init(), resolved: [])
    }

    private func doseReminders(_ center: FakeReminderCenter) -> [Reminder] {
        center.pending.values.filter { $0.id.hasPrefix(Reminder.slotPrefix) }.sorted { $0.id < $1.id }
    }

    // MARK: A newly applying rule waits for the patient

    @MainActor func testNewBreakfastRuleOnASavedMedicationWaitsForThePatient() async throws {
        let med = try savedBeforeRule("Alendronate")
        XCTAssertEqual(times(med), [8 * 60])                            // breakfast: no rule when it was saved
        let center = FakeReminderCenter(), clock = Clock(date(19, 6))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await replan(scheduler, [med])
        let before = doseReminders(center)
        XCTAssertEqual(before.map(\.id), ["\(Reminder.slotPrefix)0-480"])

        XCTAssertTrue(med.reconcileTiming(meals: meals))
        XCTAssertTrue(med.timingReviewPending)
        XCTAssertEqual(med.proposedTimingRuleID, rule("Alendronate").ruleID)
        XCTAssertEqual(med.proposedTimingMinutes, [7 * 60])
        XCTAssertEqual(med.timingRuleID, SpecialTiming.noRuleID)        // the confirmed rule stays recorded
        XCTAssertEqual(med.customMinutes, [])
        XCTAssertEqual(times(med), [8 * 60])                            // stored times do not move

        await replan(scheduler, [med])
        XCTAssertEqual(doseReminders(center), before)                   // same ids, same trigger times
        XCTAssertFalse(med.reconcileTiming(meals: meals))               // asked once, not again on every replan
    }

    @MainActor func testConfirmAppliesTheSuggestedTimesThroughTheBudgetGate() async throws {
        let med = try savedBeforeRule("Alendronate")
        let center = FakeReminderCenter(), clock = Clock(date(19, 6))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        med.reconcileTiming(meals: meals)
        await replan(scheduler, [med])
        XCTAssertEqual(doseReminders(center).map(\.minute), [8 * 60])

        med.confirmTimingChange()
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertNil(med.proposedTimingRuleID)
        XCTAssertNil(med.proposedTimingMinutes)
        XCTAssertNil(med.timingProposal(meals: meals))
        XCTAssertEqual(med.timingRuleID, rule("Alendronate").ruleID)    // the applied-rule record moves on
        XCTAssertEqual(times(med), [7 * 60])

        await replan(scheduler, [med])
        XCTAssertEqual(doseReminders(center).map(\.id), ["\(Reminder.slotPrefix)0-420"])   // 8:00 replaced
        XCTAssertEqual(doseReminders(center).first?.trigger, .daily(minute: 7 * 60))
        XCTAssertLessThanOrEqual(center.pending.count, NotificationBudget.cap)
        XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap)
        XCTAssertFalse(med.reconcileTiming(meals: meals))               // nothing left to ask
    }

    @MainActor func testKeepMyCurrentTimesRecordsTheDecisionForThatRuleOnly() throws {
        let med = try savedBeforeRule("Alendronate")
        med.reconcileTiming(meals: meals)
        med.keepCurrentTiming()
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertNil(med.proposedTimingMinutes)
        XCTAssertEqual(med.declinedTimingRuleID, rule("Alendronate").ruleID)
        XCTAssertEqual(med.timingRuleID, SpecialTiming.noRuleID)
        XCTAssertEqual(times(med), [8 * 60])

        // The same rule never asks again, replan after replan.
        XCTAssertFalse(med.reconcileTiming(meals: meals))
        XCTAssertFalse(med.reconcileTiming(meals: meals))
        XCTAssertFalse(med.timingReviewPending)

        // Editing later does not quietly take the declined rule either.
        var edit = MedicationDraft(medication: med)
        edit.quantity = 4
        XCTAssertTrue(med.apply(edit))
        XCTAssertEqual(med.timingRuleID, SpecialTiming.noRuleID)
        XCTAssertFalse(med.reconcileTiming(meals: meals))
        XCTAssertEqual(times(med), [8 * 60])

        // A later version of the advice, or a different offset, is a different rule: it may ask again.
        var revised = rule("Alendronate")
        revised.version = 2
        let next = TimingReview.reconcile(med.timingRecord, spec: med.spec, live: revised, meals: meals)
        XCTAssertTrue(next.pending)
        XCTAssertEqual(next.proposedRuleID, revised.ruleID)
        XCTAssertEqual(next.proposedMinutes, [7 * 60])
        var moved = rule("Alendronate")
        moved.minutesFromMeal = -30
        XCTAssertNotEqual(moved.ruleID, rule("Alendronate").ruleID)
        XCTAssertEqual(TimingReview.reconcile(med.timingRecord, spec: med.spec, live: moved, meals: meals).proposedMinutes,
                       [7 * 60 + 30])
    }

    @MainActor func testBeforeMealsTierChangeBehavesTheSame() throws {
        let med = try savedBeforeRule("Sucralfate", .timesDaily(3), .before)
        XCTAssertEqual(times(med), [450, 720, 1050])                    // 30 minutes before each meal
        XCTAssertTrue(med.reconcileTiming(meals: meals))
        XCTAssertTrue(med.timingReviewPending)
        XCTAssertEqual(med.proposedTimingMinutes, [420, 690, 1020])     // 1 hour before each meal
        XCTAssertEqual(times(med), [450, 720, 1050])

        let proposal = try XCTUnwrap(med.timingProposal(meals: meals))
        XCTAssertEqual(proposal.current, [450, 720, 1050])
        XCTAssertEqual(proposal.proposed, [420, 690, 1020])
        XCTAssertTrue(proposal.reason.contains("1 hour before each meal"), proposal.reason)

        med.confirmTimingChange()
        XCTAssertEqual(times(med), [420, 690, 1020])
        XCTAssertFalse(med.reconcileTiming(meals: meals))

        // A change to the tier's offset asks again; keeping the current times records it like Tier 1.
        var revised = rule("Sucralfate")
        revised.minutesFromMeal = -45
        revised.version = 2
        let next = TimingReview.reconcile(med.timingRecord, spec: med.spec, live: revised, meals: meals)
        XCTAssertTrue(next.pending)
        XCTAssertEqual(next.proposedMinutes, [435, 705, 1035])
        let kept = TimingReview.keepCurrent(next)
        XCTAssertFalse(kept.pending)
        XCTAssertEqual(kept.appliedRuleID, rule("Sucralfate").ruleID)
        XCTAssertEqual(kept.declinedRuleID, revised.ruleID)
        XCTAssertEqual(TimingReview.reconcile(kept, spec: med.spec, live: revised, meals: meals), kept)
    }

    @MainActor func testNoteOnlyTierNeverPrompts() throws {
        for name in ["Ciprofloxacin", "Cipro", "Sildenafil", "Viagra", "Levofloxacin"] {
            for frequency in [Frequency.timesDaily(1), .timesDaily(2), .timesDaily(4), .everyHours(12), .bedtime,
                              .asNeeded] {
                let med = try savedBeforeRule(name, frequency)
                let before = times(med)
                med.reconcileTiming(meals: meals)
                XCTAssertFalse(med.timingReviewPending, "\(name) \(frequency)")
                XCTAssertEqual(med.timingRuleID, rule(name).ruleID, name)      // recorded: the note simply appears
                XCTAssertEqual(times(med), before, "\(name) \(frequency)")
                context.delete(med)
            }
        }
        // A revised note is recorded the same way, without a prompt.
        var revised = rule("Ciprofloxacin")
        revised.version = 2
        let r = TimingReview.reconcile(TimingRecord(appliedRuleID: rule("Ciprofloxacin").ruleID), spec: spec(),
                                       live: revised, meals: meals)
        XCTAssertFalse(r.pending)
        XCTAssertEqual(r.appliedRuleID, revised.ruleID)
    }

    @MainActor func testCustomTimesAreNeverTouched() throws {
        let med = try savedBeforeRule("Alendronate", custom: [9 * 60])
        XCTAssertFalse(med.reconcileTiming(meals: meals))
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertEqual(med.timingRuleID, SpecialTiming.noRuleID)
        XCTAssertEqual(times(med), [9 * 60])

        // A pending review ends when the patient sets their own times.
        let other = try savedBeforeRule("Levothyroxine")
        other.reconcileTiming(meals: meals)
        XCTAssertTrue(other.timingReviewPending)
        other.customMinutes = [6 * 60 + 30]
        other.reconcileTiming(meals: meals)
        XCTAssertFalse(other.timingReviewPending)
        XCTAssertNil(other.timingProposal(meals: meals))
        XCTAssertEqual(times(other), [6 * 60 + 30])
    }

    @MainActor func testNewMedicationTakesTheRuleInItsOwnReviewWithoutAFlag() throws {
        var draft = MedicationDraft(parsed: RuleBasedInterpreter().parse("ALENDRONATE 70 MG\nTake 1 tablet by mouth daily"))
        draft.confirmedAgainstLabel = true
        XCTAssertEqual(draft.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [7 * 60])  // shown at review
        let med = try XCTUnwrap(AddMedicationView.insert(draft, into: context))
        XCTAssertEqual(med.timingRuleID, rule("Alendronate").ruleID)
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertFalse(med.reconcileTiming(meals: meals))
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertEqual(times(med), [7 * 60])
    }

    @MainActor func testSettingsChangeMovesTheTimesWithoutAPrompt() throws {
        var later = meals
        later.breakfast = 9 * 60
        let med = try saved("Alendronate")
        XCTAssertFalse(med.reconcileTiming(meals: later))
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertEqual(times(med, later), [8 * 60])                     // the confirmed rule follows breakfast

        // While a review is pending, a Settings change moves the confirmed times and refreshes the proposal;
        // it is still the one review, not a second prompt.
        let pending = try savedBeforeRule("Levothyroxine")
        pending.reconcileTiming(meals: meals)
        pending.reconcileTiming(meals: later)
        XCTAssertTrue(pending.timingReviewPending)
        XCTAssertEqual(pending.proposedTimingRuleID, rule("Levothyroxine").ruleID)
        XCTAssertEqual(pending.proposedTimingMinutes, [8 * 60])
        XCTAssertEqual(times(pending, later), [9 * 60])
    }

    @MainActor func testRecordsFromBeforeRuleTrackingKeepTheirTimes() throws {
        let med = try saved("Alendronate")
        med.timingRuleID = nil                                          // saved before this field existed
        XCTAssertEqual(times(med), [7 * 60])                            // its reminders already follow the table
        XCTAssertTrue(med.reconcileTiming(meals: meals))
        XCTAssertEqual(med.timingRuleID, rule("Alendronate").ruleID)
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertEqual(times(med), [7 * 60])
    }

    // MARK: The prompt

    @MainActor func testPendingProposalIsStoredAndSurvivesARestart() throws {
        let med = try savedBeforeRule("Alendronate")
        med.reconcileTiming(meals: meals)
        try context.save()

        let fresh = ModelContext(container)
        let stored = try XCTUnwrap(fresh.fetch(FetchDescriptor<Medication>()).first)
        XCTAssertTrue(stored.timingReviewPending)
        XCTAssertEqual(stored.proposedTimingMinutes, [7 * 60])
        let proposal = try XCTUnwrap(stored.timingProposal(meals: meals))
        XCTAssertEqual(proposal.name, "Alendronate")
        XCTAssertEqual(proposal.current, [8 * 60])
        XCTAssertEqual(proposal.proposed, [7 * 60])
        XCTAssertEqual(proposal.reason, DoseNote.specialTiming(generic: "alendronate",
                                                               reason: SpecialTiming.bisphosphonateReason).text)
        XCTAssertTrue(proposal.reason.hasPrefix("Alendronate works best on an empty stomach — 1 hour before breakfast"))
    }

    @MainActor func testEditingWhilePendingKeepsTheCurrentTimes() throws {
        let med = try savedBeforeRule("Alendronate")
        med.reconcileTiming(meals: meals)
        var edit = MedicationDraft(medication: med)
        XCTAssertEqual(edit.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [8 * 60])   // what is in effect
        edit.quantity = 4
        XCTAssertTrue(med.apply(edit))
        XCTAssertEqual(med.timingRuleID, SpecialTiming.noRuleID)
        XCTAssertTrue(med.timingReviewPending)                          // an edit does not answer the review
        XCTAssertEqual(times(med), [8 * 60])

        // Renaming it to another drug is a new read: the form shows that drug's rule from the table.
        edit.name = "Levothyroxine"
        XCTAssertEqual(edit.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [7 * 60])
    }

    @MainActor func testRescanResolvesThePendingReview() throws {
        let med = try savedBeforeRule("ALENDRONATE")
        med.reconcileTiming(meals: meals)
        XCTAssertTrue(med.timingReviewPending)
        var rescan = MedicationDraft(parsed: RuleBasedInterpreter().parse("ALENDRONATE 70 MG\nTake 1 tablet by mouth daily"))
        rescan.confirmedAgainstLabel = true                             // the review showed the rule's 7:00
        XCTAssertTrue(AddMedicationView.update(med, with: rescan, in: context))
        XCTAssertFalse(med.timingReviewPending)
        XCTAssertNil(med.proposedTimingMinutes)
        XCTAssertEqual(med.timingRuleID, rule("Alendronate").ruleID)
        XCTAssertEqual(times(med), [7 * 60])
    }

    func testRuleLeavingTheTableIsAlsoAReview() {
        let applied = rule("Alendronate")
        let r = TimingReview.reconcile(TimingRecord(appliedRuleID: applied.ruleID), spec: spec(), live: nil, meals: meals)
        XCTAssertTrue(r.pending)
        XCTAssertEqual(r.proposedRuleID, SpecialTiming.noRuleID)
        XCTAssertEqual(r.proposedMinutes, [8 * 60])
        XCTAssertTrue(TimingReview.reason(SpecialTiming.noRuleID, name: "Alendronate").contains("no longer suggests"))

        // A rule no longer in the table still reproduces the times it gave.
        let retired = "etidronate|beforeBreakfast|-60|1"
        var s = spec()
        s.specialTiming = SpecialTiming(ruleID: retired)
        XCTAssertEqual(ScheduleEngine.times(for: s, meals: meals), [7 * 60])
        XCTAssertEqual(SpecialTiming(ruleID: retired)?.reason, SpecialTiming.confirmedEarlierReason)
        XCTAssertNil(SpecialTiming(ruleID: SpecialTiming.noRuleID))
        XCTAssertNil(SpecialTiming(ruleID: "not a rule"))

        // Answers only count for a pending review.
        let idle = TimingRecord(appliedRuleID: SpecialTiming.noRuleID)
        XCTAssertEqual(TimingReview.confirm(idle), idle)
        XCTAssertEqual(TimingReview.keepCurrent(idle), idle)
    }

    // MARK: Reminders keep running meanwhile

    @MainActor func testPendingWeeklyMedicationKeepsFiringOnItsConfirmedTimes() async throws {
        // Weekly on Monday (Oct 19, 2026 is a Monday): one-off requests, so ids and fire dates both count.
        let med = try savedBeforeRule("Alendronate", .weekly(.once), days: [2])
        let center = FakeReminderCenter(), clock = Clock(date(19, 6))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        await replan(scheduler, [med])
        let before = doseReminders(center)
        XCTAssertEqual(before.map(\.sortDate), [date(19, 8)])

        XCTAssertTrue(med.reconcileTiming(meals: meals))
        XCTAssertTrue(med.timingReviewPending)
        await replan(scheduler, [med])
        XCTAssertEqual(doseReminders(center), before)

        // A week later, still pending: next Monday's reminder is at the confirmed 8:00, not the proposed 7:00.
        clock.now = date(26, 5)
        center.deliver(upTo: clock.now)
        med.reconcileTiming(meals: meals)
        await replan(scheduler, [med])
        XCTAssertTrue(med.timingReviewPending)
        XCTAssertEqual(doseReminders(center).map(\.sortDate), [date(26, 8)])
        XCTAssertEqual(doseReminders(center).map(\.minute), [8 * 60])
        XCTAssertEqual(med.weekdays, [2])                               // days stay the patient's anchor
    }
}
