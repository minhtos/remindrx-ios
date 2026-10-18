import XCTest
@testable import MedReminder

final class ScheduleEngineTests: XCTestCase {
    let meals = MealTimes.standard   // wake 7:00, bkfst 8:00, lunch 12:30, dinner 18:00, bed 22:00

    private func spec(_ f: Frequency, _ r: MealRelation = .none, days: Set<Int> = Set(1...7), custom: [Int] = []) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: f, relation: r, weekdays: days, customMinutes: custom)
    }

    func testTwiceDailyAfterMeals() {
        XCTAssertEqual(ScheduleEngine.minutes(frequency: .timesDaily(2), relation: .after, meals: meals), [8 * 60 + 30, 18 * 60 + 30])
    }

    func testThreeTimesBeforeMeals() {
        XCTAssertEqual(ScheduleEngine.minutes(frequency: .timesDaily(3), relation: .before, meals: meals),
                       [7 * 60 + 30, 12 * 60, 17 * 60 + 30])
    }

    func testFourTimesDailyEndsAtBedtime() {
        let m = ScheduleEngine.minutes(frequency: .timesDaily(4), relation: .with, meals: meals)
        XCTAssertEqual(m.last, 22 * 60)
        XCTAssertEqual(m.count, 4)
    }

    func testEveryEightHoursFromWake() {
        XCTAssertEqual(ScheduleEngine.minutes(frequency: .everyHours(8), relation: .none, meals: meals), [7 * 60, 15 * 60, 23 * 60])
    }

    func testEveryThreeHoursFillsEightSlots() {
        XCTAssertEqual(ScheduleEngine.minutes(frequency: .everyHours(3), relation: .none, meals: meals).count, 8)
    }

    func testAsNeededHasNoReminders() {
        XCTAssertTrue(ScheduleEngine.times(for: spec(.asNeeded, custom: [600]), meals: meals).isEmpty)
    }

    func testBedtime() {
        XCTAssertEqual(ScheduleEngine.minutes(frequency: .bedtime, relation: .none, meals: meals), [22 * 60])
    }

    func testMedicationsSharingATimeShareASlot() {
        let a = spec(.timesDaily(1)), b = spec(.timesDaily(1))
        let slots = ScheduleEngine.slots(for: [a, b], on: 2, meals: meals)
        XCTAssertEqual(slots.count, 1)
        XCTAssertEqual(Set(slots[0].medicationIDs), [a.id, b.id])
    }

    func testWeekdayFilter() {
        let monOnly = spec(.timesDaily(1), days: [2])
        XCTAssertEqual(ScheduleEngine.slots(for: [monOnly], on: 2, meals: meals).count, 1)
        XCTAssertTrue(ScheduleEngine.slots(for: [monOnly], on: 3, meals: meals).isEmpty)
    }

    func testCustomTimesOverrideDerived() {
        let s = spec(.timesDaily(2), custom: [9 * 60, 21 * 60])
        XCTAssertEqual(ScheduleEngine.times(for: s, meals: meals), [9 * 60, 21 * 60])
    }

    func testMedicationLimit() {
        let seven = (0..<7).map { _ in spec(.timesDaily(1)) }
        XCTAssertThrowsError(try ScheduleEngine.validate(seven, meals: meals)) {
            XCTAssertEqual($0 as? ScheduleError, .tooManyMedications)
        }
    }

    func testSlotLimit() {
        // 6 meds x 2 distinct custom times each = 12 slots (> 8)
        let specs = (0..<6).map { i in spec(.timesDaily(2), custom: [360 + i * 60, 900 + i * 60]) }
        XCTAssertThrowsError(try ScheduleEngine.validate(specs, meals: meals)) {
            XCTAssertEqual($0 as? ScheduleError, .tooManySlots(12))
        }
    }

    func testSixMedsEightSlotsIsValid() {
        let specs = (0..<6).map { _ in spec(.everyHours(3)) }  // all share the same 8 slots
        XCTAssertNoThrow(try ScheduleEngine.validate(specs, meals: meals))
    }

    func testFrequencyRoundTrip() {
        for f in [Frequency.timesDaily(3), .everyHours(8), .bedtime, .asNeeded] {
            XCTAssertEqual(Frequency(rawValue: f.rawValue), f)
        }
    }
}
