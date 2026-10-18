import XCTest
@testable import MedReminder

final class FollowUpPlannerTests: XCTestCase {
    let meals = MealTimes.standard
    var cal = Calendar(identifier: .gregorian)

    private func date(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))!
    }

    private func spec(custom: [Int]) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .timesDaily(custom.count), relation: .none,
                       weekdays: Set(1...7), customMinutes: custom)
    }

    private func plan(_ specs: [MedicationSpec], settings: FollowUpSettings = .init(),
                      resolved: Set<ResolvedDose> = [], snooze: [Int: Date] = [:],
                      now: Date, horizon: Int = 1, budget: Int = 100) -> [PlannedFollowUp] {
        FollowUpPlanner.plan(specs: specs, meals: meals, settings: settings, resolved: resolved,
                             snoozeUntil: snooze, now: now, calendar: cal, horizonDays: horizon, budget: budget)
    }

    func testPlansIntervalsAfterSlot() {
        let s = spec(custom: [8 * 60])
        let result = plan([s], now: date(7, 7))
        XCTAssertEqual(result.map(\.fireDate), [date(7, 8, 30), date(7, 9)])
        XCTAssertEqual(result.map(\.attempt), [1, 2])
    }

    func testSkipsFollowUpsAlreadyInThePast() {
        let result = plan([spec(custom: [8 * 60])], now: date(7, 8, 45))
        XCTAssertEqual(result.map(\.fireDate), [date(7, 9)])
    }

    func testResolvedDoseGetsNoFollowUps() {
        let s = spec(custom: [8 * 60])
        let done = ResolvedDose(day: cal.startOfDay(for: date(7, 7)), minute: 8 * 60, medicationID: s.id)
        XCTAssertTrue(plan([s], resolved: [done], now: date(7, 7)).isEmpty)
    }

    func testStopsBeforeNextSlot() {
        // Slots at 8:00 and 9:00; with a 30-min interval only the 8:30 follow-up fits (9:00 is the next dose).
        let s = spec(custom: [8 * 60, 9 * 60])
        let forEight = plan([s], now: date(7, 7)).filter { $0.minute == 8 * 60 }
        XCTAssertEqual(forEight.map(\.fireDate), [date(7, 8, 30)])
    }

    func testSnoozeShiftsFollowUps() {
        let s = spec(custom: [8 * 60])
        let result = plan([s], snooze: [8 * 60: date(7, 8, 40)], now: date(7, 8, 10))
        XCTAssertEqual(result.map(\.fireDate), [date(7, 9, 10), date(7, 9, 40)])
    }

    func testDisabledOrZeroCountPlansNothing() {
        let s = spec(custom: [8 * 60])
        XCTAssertTrue(plan([s], settings: .init(enabled: false), now: date(7, 7)).isEmpty)
        XCTAssertTrue(plan([s], settings: .init(count: 0), now: date(7, 7)).isEmpty)
    }

    func testBudgetKeepsNearestFirst() {
        let result = plan([spec(custom: [8 * 60])], now: date(7, 7), horizon: 3, budget: 3)
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.first?.fireDate, date(7, 8, 30))
        XCTAssertEqual(result.last?.fireDate, date(8, 8, 30))
    }

    func testListsOnlyUnconfirmedMedications() {
        let a = spec(custom: [8 * 60]), b = spec(custom: [8 * 60])
        let doneA = ResolvedDose(day: cal.startOfDay(for: date(7, 7)), minute: 8 * 60, medicationID: a.id)
        let result = plan([a, b], resolved: [doneA], now: date(7, 7))
        XCTAssertEqual(result.first?.medicationIDs, [b.id])
    }
}
