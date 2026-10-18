import XCTest
import SwiftData
@testable import MedReminder

/// Safety rules for turning a label read into a schedule:
/// an unreadable frequency is never guessed, and a scan counts only after the patient confirms it.
final class MedicationDraftTests: XCTestCase {
    let meals = MealTimes.standard

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        container = try ModelContainer(for: Medication.self, DoseEvent.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    override func tearDown() {
        context = nil
        container = nil
    }

    private func scan(_ text: String) -> MedicationDraft {
        MedicationDraft(parsed: RuleBasedInterpreter().parse(text))
    }

    private func storedMedications() throws -> [Medication] {
        try context.fetch(FetchDescriptor<Medication>())
    }

    /// Exactly what Rescheduler hands the notification scheduler: slots built from stored medications.
    private func scheduledSlotCount() throws -> Int {
        let specs = try storedMedications().filter(\.isActive).map(\.spec)
        return (1...7).reduce(0) { $0 + ScheduleEngine.slots(for: specs, on: $1, meals: meals).count }
    }

    @MainActor func testUnreadableLabelAssignsNoFrequencyAndBlocksSaveUntilChosen() throws {
        var draft = scan("LISINOPRIL 10 MG TABLET\nTAKE 1 TABLET BY MOUTH AS DIRECTED")
        XCTAssertNil(draft.frequency)
        XCTAssertTrue(draft.frequencyUnreadable)
        XCTAssertNil(draft.spec())

        draft.confirmedAgainstLabel = true
        XCTAssertFalse(draft.isReadyToSave)
        XCTAssertNil(AddMedicationView.insert(draft, into: context))
        XCTAssertEqual(try storedMedications().count, 0)
        XCTAssertEqual(try scheduledSlotCount(), 0)

        draft.frequency = .timesDaily(2)
        XCTAssertTrue(draft.isReadyToSave)
        XCTAssertNotNil(AddMedicationView.insert(draft, into: context))
        XCTAssertEqual(try storedMedications().map(\.frequency), [.timesDaily(2)])
    }

    func testManualEntryStartsWithNoFrequency() {
        var draft = MedicationDraft()
        draft.name = "Metformin"
        XCTAssertNil(draft.frequency)
        XCTAssertFalse(draft.needsLabelConfirmation)
        XCTAssertFalse(draft.isReadyToSave)
        XCTAssertNil(Medication(draft: draft))
    }

    @MainActor func testUnconfirmedScanSavesNothingAndSchedulesNothing() throws {
        let draft = scan("METFORMIN HCL 500 MG TABLET\nTAKE 1 TABLET BY MOUTH TWICE DAILY WITH MEALS")
        XCTAssertEqual(draft.frequency, .timesDaily(2))
        XCTAssertTrue(draft.needsLabelConfirmation)
        XCTAssertFalse(draft.confirmedAgainstLabel)

        XCTAssertFalse(draft.isReadyToSave)
        XCTAssertNil(AddMedicationView.insert(draft, into: context))
        XCTAssertEqual(try storedMedications().count, 0)
        XCTAssertEqual(try scheduledSlotCount(), 0)
    }

    @MainActor func testConfirmedScanSchedulesAsBefore() throws {
        var draft = scan("METFORMIN HCL 500 MG TABLET\nTAKE 1 TABLET BY MOUTH TWICE DAILY WITH MEALS")
        draft.confirmedAgainstLabel = true

        let med = try XCTUnwrap(AddMedicationView.insert(draft, into: context))
        XCTAssertEqual(med.frequency, .timesDaily(2))
        XCTAssertEqual(med.mealRelation, .with)
        XCTAssertEqual(try storedMedications().count, 1)
        for weekday in 1...7 {
            XCTAssertEqual(ScheduleEngine.slots(for: [med.spec], on: weekday, meals: meals).map(\.minute),
                           [meals.breakfast, meals.dinner])
        }
    }

    func testRemoteReaderRejectsOutOfRangeFrequency() {
        for raw in ["daily:0", "daily:-1", "daily:9", "hours:2", "hours:25", "hours:0", "weekly:1", "daily", nil] {
            XCTAssertNil(RemoteInterpreter.frequency(from: raw), "\(raw ?? "nil") should be rejected")
        }
        XCTAssertEqual(RemoteInterpreter.frequency(from: "daily:2"), .timesDaily(2))
        XCTAssertEqual(RemoteInterpreter.frequency(from: "hours:8"), .everyHours(8))
        XCTAssertEqual(RemoteInterpreter.frequency(from: "bedtime"), .bedtime)
    }

    func testOutOfRangeDraftFrequencyIsNotSaved() {
        var parsed = ParsedLabel()
        parsed.name = "Drug"
        parsed.frequency = .timesDaily(0)
        var draft = MedicationDraft(parsed: parsed)
        draft.confirmedAgainstLabel = true
        XCTAssertNil(draft.frequency)
        XCTAssertTrue(draft.frequencyUnreadable)

        draft.frequency = .everyHours(1)
        XCTAssertFalse(draft.isReadyToSave)
        XCTAssertNil(Medication(draft: draft))
    }
}
