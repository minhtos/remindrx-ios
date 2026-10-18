import XCTest
import SwiftData
@testable import MedReminder

/// Mark refilled, rescan of a new bottle, and the explicit "directions did not change" statement, on stored
/// medications. A rescan updates the existing record through the same confirm-every-read gate as a new scan.
final class RenewalRecordTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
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

    private func date(_ month: Int, _ day: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h))!
    }

    private func storedMedications() throws -> [Medication] {
        try context.fetch(FetchDescriptor<Medication>())
    }

    private let label = "METFORMIN HCL 500 MG TABLET\nTAKE 1 TABLET BY MOUTH TWICE DAILY WITH MEALS\nQTY: 60"
    private let renewedLabel = "METFORMIN HCL 500 MG TABLET\nTAKE 1 TABLET BY MOUTH THREE TIMES DAILY WITH MEALS\nQTY: 180\nDATE FILLED: 10/18/2026"

    private func scan(_ text: String) -> MedicationDraft {
        MedicationDraft(parsed: RuleBasedInterpreter().parse(text))
    }

    @MainActor private func saved(refills: Int?) throws -> Medication {
        var draft = scan(label)
        draft.confirmedAgainstLabel = true
        draft.fillDate = date(9, 18)
        draft.refillsRemaining = refills
        return try XCTUnwrap(AddMedicationView.insert(draft, into: context))
    }

    // MARK: Refills remaining

    @MainActor func testRefillsRemainingIsSavedAndEditable() throws {
        let med = try saved(refills: 2)
        XCTAssertEqual(med.refillsRemaining, 2)
        XCTAssertEqual(med.refillSupply.refillsRemaining, 2)
        var edit = MedicationDraft(medication: med)
        XCTAssertEqual(edit.refillsRemaining, 2)
        edit.refillsRemaining = -3                                  // never stored below 0
        XCTAssertTrue(med.apply(edit))
        XCTAssertEqual(med.refillsRemaining, 0)
        XCTAssertNil(scan(label).refillsRemaining)                  // label reading does not extract it
    }

    @MainActor func testMarkRefilledDecrementsAndFloorsAtZero() throws {
        let med = try saved(refills: 2)
        XCTAssertFalse(med.markRefilled(fillDate: date(10, 18, 15), quantity: 60, calendar: cal))
        XCTAssertEqual(med.refillsRemaining, 1)
        XCTAssertEqual(med.fillDate, date(10, 18))
        XCTAssertFalse(med.newBottleReviewPending)

        XCTAssertFalse(med.markRefilled(fillDate: date(11, 17), quantity: 60, calendar: cal))
        XCTAssertEqual(med.refillsRemaining, 0)
        XCTAssertFalse(med.newBottleReviewPending)                  // last refill used: not a renewal yet

        // Refilled with none left: a renewal. The count stays at 0 and the new bottle needs review.
        XCTAssertTrue(med.markRefilled(fillDate: date(12, 16), quantity: 90, calendar: cal))
        XCTAssertEqual(med.refillsRemaining, 0)
        XCTAssertEqual(med.quantityDispensed, 90)
        XCTAssertTrue(med.newBottleReviewPending)
        XCTAssertEqual(med.frequency, .timesDaily(2))               // directions untouched by a refill
    }

    @MainActor func testMarkRefilledWithUnknownRefillsBehavesAsBefore() throws {
        let med = try saved(refills: nil)
        XCTAssertFalse(med.markRefilled(fillDate: date(10, 18), quantity: 60, calendar: cal))
        XCTAssertNil(med.refillsRemaining)
        XCTAssertFalse(med.newBottleReviewPending)
        XCTAssertNil(RefillPlanner.renewalAlert(med.refillSupply, now: date(10, 18, 9), calendar: cal))
    }

    @MainActor func testMarkRefilledReplacesAlertsInsteadOfDuplicating() async throws {
        let med = try saved(refills: 1)
        let center = FakeReminderCenter(), clock = Clock(date(10, 18, 7))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        func replan() async {
            await scheduler.reschedule(specs: [med.spec], names: [med.id: med.displayName], meals: .standard,
                                       followUps: .init(), resolved: [], refills: [med.refillSupply])
        }
        func refillTier() -> [String] { center.pending.keys.filter { $0.hasPrefix(Reminder.refillPrefix) }.sorted() }

        med.fillDate = date(10, 1)                                                      // runs out Oct 31
        await replan()
        XCTAssertEqual(refillTier().count, 2)
        med.markRefilled(fillDate: date(10, 18), quantity: 60, calendar: cal)          // last refill used
        await replan()
        await replan()
        let id = med.id.uuidString
        XCTAssertEqual(refillTier(), ["refill-\(id)-5", "refill-\(id)-7", "refill-\(id)-renewal"])
        XCTAssertEqual(center.pending["refill-\(id)-renewal"]?.sortDate, date(11, 7, 10))   // runout Nov 17 - 10
    }

    // MARK: Rescan of the new bottle

    @MainActor func testRescanUpdatesTheExistingRecordWithoutADuplicate() throws {
        let med = try saved(refills: 0)
        let id = med.id
        med.markRefilled(fillDate: date(10, 18), quantity: 60, calendar: cal)
        XCTAssertTrue(med.newBottleReviewPending)

        var rescan = scan(renewedLabel)
        XCTAssertTrue(rescan.needsLabelConfirmation)
        XCTAssertEqual(rescan.frequency, .timesDaily(3))
        XCTAssertNil(rescan.refillsRemaining)                       // not read from labels: the patient enters it
        rescan.refillsRemaining = 3
        rescan.fillDate = date(10, 18)                              // as checked on the review screen

        // Not yet confirmed against the label: nothing changes.
        XCTAssertFalse(AddMedicationView.update(med, with: rescan, in: context))
        XCTAssertEqual(med.frequency, .timesDaily(2))
        XCTAssertTrue(med.newBottleReviewPending)

        rescan.confirmedAgainstLabel = true
        XCTAssertTrue(AddMedicationView.update(med, with: rescan, in: context))
        let stored = try storedMedications()
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.id, id)
        XCTAssertEqual(med.frequency, .timesDaily(3))
        XCTAssertEqual(med.quantityDispensed, 180)
        XCTAssertEqual(med.refillsRemaining, 3)
        XCTAssertFalse(med.newBottleReviewPending)
        XCTAssertFalse(med.patientConfirmedUnchanged)
        // Schedule, countdown and ladder recompute from the new data: 180 at 3 a day is 60 days; refills
        // left, so no renewal alert.
        XCTAssertEqual(med.spec.frequency, .timesDaily(3))
        XCTAssertEqual(RefillPlanner.status(med.refillSupply, now: date(10, 18, 9), calendar: cal),
                       .remaining(days: 60, runout: date(12, 17)))
        XCTAssertNil(RefillPlanner.renewalAlert(med.refillSupply, now: date(10, 18, 9), calendar: cal))
    }

    @MainActor func testRescanKeepsTheUnreadableFrequencyGate() throws {
        let med = try saved(refills: 0)
        var rescan = scan("METFORMIN HCL 500 MG TABLET\nTAKE 1 TABLET BY MOUTH AS DIRECTED")
        XCTAssertNil(rescan.frequency)
        rescan.confirmedAgainstLabel = true
        XCTAssertFalse(AddMedicationView.update(med, with: rescan, in: context))
        XCTAssertEqual(med.frequency, .timesDaily(2))               // old directions not overwritten by a guess
        XCTAssertEqual(try storedMedications().count, 1)

        // A manual edit is not a scan, so it cannot stand in for one.
        XCTAssertFalse(med.applyRescan(MedicationDraft(medication: med)))
    }

    @MainActor func testRescanDiffAgainstTheSavedRecord() throws {
        let med = try saved(refills: 0)
        var rescan = scan(renewedLabel)
        rescan.fillDate = date(10, 18)
        let fields = rescan.changes(from: MedicationDraft(medication: med), calendar: cal).map(\.field)
        XCTAssertEqual(fields, [.instructions, .frequency, .quantity, .fillDate, .refillsRemaining])
    }

    // MARK: Explicit statement instead of a rescan

    @MainActor func testSameDirectionsStatementIsRecordedWithItsDate() throws {
        let med = try saved(refills: 0)
        med.markRefilled(fillDate: date(10, 18), quantity: 60, calendar: cal)
        XCTAssertFalse(med.patientConfirmedUnchanged)

        let now = date(10, 18, 9)
        med.confirmUnchanged(fillDate: date(10, 18, 8), quantity: 60, refillsRemaining: 5, at: now, calendar: cal)
        XCTAssertTrue(med.patientConfirmedUnchanged)
        XCTAssertEqual(med.patientConfirmedUnchangedAt, now)
        XCTAssertFalse(med.newBottleReviewPending)
        XCTAssertEqual(med.refillsRemaining, 5)
        XCTAssertEqual(med.fillDate, date(10, 18))
        XCTAssertEqual(med.frequency, .timesDaily(2))
        XCTAssertEqual(try storedMedications().count, 1)

        // The statement covers that bottle only: the next renewal asks again.
        med.refillsRemaining = 0
        XCTAssertTrue(med.markRefilled(fillDate: date(11, 17), quantity: 60, calendar: cal))
        XCTAssertNil(med.patientConfirmedUnchangedAt)
        XCTAssertTrue(med.newBottleReviewPending)
    }
}
