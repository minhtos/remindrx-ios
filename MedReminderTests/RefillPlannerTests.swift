import XCTest
@testable import MedReminder

final class RefillPlannerTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let everyDay = Set(1...7)

    private func date(_ month: Int, _ day: Int, _ h: Int = 0, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h, minute: m))!
    }

    private func supply(_ frequency: Frequency, days: Set<Int>? = nil, quantity: Int? = 30,
                        filled: Date? = nil) -> RefillSupply {
        RefillSupply(medicationID: UUID(), name: "Metformin 500 mg", frequency: frequency,
                     weekdays: days ?? everyDay, quantity: quantity, fillDate: filled)
    }

    // MARK: Doses per day and the round-down rule

    func testDosesPerDayAcrossFrequencies() {
        XCTAssertEqual(RefillPlanner.dosesPerDay(.timesDaily(3), weekdays: everyDay), 3)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.everyHours(8), weekdays: everyDay), 3)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.everyHours(5), weekdays: everyDay)!, 4.8, accuracy: 1e-9)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.bedtime, weekdays: everyDay), 1)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.timesDaily(2), weekdays: [2, 3, 4, 5, 6])!, 10.0 / 7, accuracy: 1e-9)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.bedtime, weekdays: [1, 4])!, 2.0 / 7, accuracy: 1e-9)
        XCTAssertNil(RefillPlanner.dosesPerDay(.timesDaily(1), weekdays: []))
    }

    func testDaysSupplyRoundsDownPartialDays() {
        // 30 at 4 a day is 7.5 days: the half day does not count.
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .timesDaily(4), weekdays: everyDay), 7)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 100, frequency: .timesDaily(3), weekdays: everyDay), 33)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 29, frequency: .timesDaily(2), weekdays: everyDay), 14)
        // 39 at 4 a day is 9.75 days: even most of a day rounds down.
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 39, frequency: .timesDaily(4), weekdays: everyDay), 9)
    }

    func testDaysSupplyExactWhenEvenlyDivisible() {
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .timesDaily(1), weekdays: everyDay), 30)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 90, frequency: .timesDaily(3), weekdays: everyDay), 30)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .bedtime, weekdays: everyDay), 30)
    }

    func testEveryHoursUsesTwentyFourOverN() {
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .everyHours(8), weekdays: everyDay), 10)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .everyHours(6), weekdays: everyDay), 7)   // 7.5
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .everyHours(5), weekdays: everyDay), 6)   // 6.25
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 10, frequency: .everyHours(24), weekdays: everyDay), 10)
    }

    func testPartialWeekScalesByActiveDays() {
        // Twice daily Mon-Fri: 10 doses a week. 30 -> 21 days exactly; 31 -> 21.7 -> 21.
        let weekdays: Set<Int> = [2, 3, 4, 5, 6]
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 30, frequency: .timesDaily(2), weekdays: weekdays), 21)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 31, frequency: .timesDaily(2), weekdays: weekdays), 21)
        // Bedtime 3 days a week: 10 tablets -> 70 / 3 = 23.3 -> 23.
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 10, frequency: .bedtime, weekdays: [2, 4, 6]), 23)
        // Every 12 hours on weekends: 24/12 x 2/7 = 4/7 a day; 10 -> 17.5 -> 17.
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 10, frequency: .everyHours(12), weekdays: [1, 7]), 17)
    }

    func testExactQuotientIsNotLostToFloatingPoint() {
        // 12 / (3/7) is exactly 28; a naive 12 / 0.428571... could floor to 27.
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 12, frequency: .timesDaily(1), weekdays: [2, 4, 6]), 28)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 3, frequency: .timesDaily(1), weekdays: [2, 4, 6]), 7)
    }

    func testAllSevenDaysMatchesPlainDailyRate() {
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 60, frequency: .timesDaily(2), weekdays: everyDay),
                       RefillPlanner.daysSupply(quantity: 60, frequency: .timesDaily(2), weekdays: [7, 6, 5, 4, 3, 2, 1]))
        XCTAssertEqual(RefillPlanner.dosesPerDay(.timesDaily(2), weekdays: everyDay), 2)
    }

    // MARK: Exclusions

    func testAsNeededGetsNoCalculationAndNoAlerts() {
        let prn = supply(.asNeeded, quantity: 30, filled: date(10, 1))
        XCTAssertNil(RefillPlanner.dosesPerDay(.asNeeded, weekdays: everyDay))
        XCTAssertNil(RefillPlanner.daysSupply(quantity: 30, frequency: .asNeeded, weekdays: everyDay))
        XCTAssertEqual(RefillPlanner.status(prn, now: date(10, 18), calendar: cal), .asNeeded)
        XCTAssertEqual(RefillPlanner.alerts(prn, now: date(10, 18), calendar: cal), [])
    }

    func testMissingQuantityOrFillDateGetsNoAlertsAndSaysWhatIsNeeded() {
        let now = date(10, 18)
        let cases: [(RefillSupply, RefillStatus)] = [
            (supply(.timesDaily(1), quantity: nil, filled: date(10, 1)), .needsDetails(quantity: true, fillDate: false)),
            (supply(.timesDaily(1), quantity: 30, filled: nil), .needsDetails(quantity: false, fillDate: true)),
            (supply(.timesDaily(1), quantity: nil, filled: nil), .needsDetails(quantity: true, fillDate: true)),
            (supply(.timesDaily(1), quantity: 0, filled: date(10, 1)), .needsDetails(quantity: true, fillDate: false)),
        ]
        for (s, expected) in cases {
            XCTAssertEqual(RefillPlanner.status(s, now: now, calendar: cal), expected)
            XCTAssertEqual(RefillPlanner.alerts(s, now: now, calendar: cal), [])
        }
    }

    func testNoScheduledDaysGetsNoAlerts() {
        let s = supply(.timesDaily(1), days: [], filled: date(10, 1))
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 18), calendar: cal), .noScheduledDays)
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 18), calendar: cal), [])
    }

    func testDraftWithoutFrequencyHasNoSupply() {
        var draft = MedicationDraft()
        draft.quantity = 30; draft.fillDate = date(10, 1)
        XCTAssertNil(draft.refillSupply)
        draft.frequency = .timesDaily(1)
        XCTAssertEqual(draft.refillSupply?.quantity, 30)
    }

    // MARK: Runout and alert dates

    func testRunoutIsFillDatePlusDaysSupply() {
        XCTAssertEqual(RefillPlanner.runoutDate(fillDate: date(10, 1, 15, 30), daysSupply: 30, calendar: cal), date(10, 31))
        // 30 at 4 a day: 7 days, not 8.
        let s = supply(.timesDaily(4), filled: date(10, 18, 9))
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 18, 12), calendar: cal), .remaining(days: 7, runout: date(10, 25)))
    }

    func testAlertsAtSevenAndFiveDaysBeforeRunout() {
        let s = supply(.timesDaily(1), filled: date(10, 1))     // runs out Oct 31
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 18, 8), calendar: cal), .remaining(days: 13, runout: date(10, 31)))
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 18, 8), calendar: cal), [
            RefillAlert(daysBefore: 7, fireDate: date(10, 24, 10)),
            RefillAlert(daysBefore: 5, fireDate: date(10, 26, 10)),
        ])
    }

    func testAlreadyInsideWindowSchedulesOnlyFutureAlerts() {
        let s = supply(.timesDaily(1), filled: date(10, 1))     // runs out Oct 31
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 25), calendar: cal),
                       [RefillAlert(daysBefore: 5, fireDate: date(10, 26, 10))])
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 26, 10, 1), calendar: cal), [])   // just missed: not sent late
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 28), calendar: cal), .remaining(days: 3, runout: date(10, 31)))
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 28), calendar: cal), [])

        // Added with only 6 days of supply: just the -5 alert, never a past-dated -7.
        let short = supply(.timesDaily(5), filled: date(10, 18))       // 30 / 5 = 6 days -> Oct 24
        XCTAssertEqual(RefillPlanner.alerts(short, now: date(10, 18, 12), calendar: cal),
                       [RefillAlert(daysBefore: 5, fireDate: date(10, 19, 10))])
    }

    func testAlreadyRanOutGetsNoAlerts() {
        let s = supply(.timesDaily(1), filled: date(9, 1))      // runs out Oct 1
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 18), calendar: cal), .ranOut(runout: date(10, 1)))
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 18), calendar: cal), [])
        // Runout day itself is not yet "ran out".
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 1, 20), calendar: cal), .remaining(days: 0, runout: date(10, 1)))
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 2), calendar: cal), .ranOut(runout: date(10, 1)))
    }

    func testRefillMovesRunoutAndAlerts() {
        var s = supply(.timesDaily(1), filled: date(9, 1))
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 18), calendar: cal), [])
        s.fillDate = date(10, 18); s.quantity = 90                  // refilled today: runs out Jan 16
        XCTAssertEqual(RefillPlanner.status(s, now: date(10, 18, 9), calendar: cal),
                       .remaining(days: 90, runout: cal.date(from: DateComponents(year: 2027, month: 1, day: 16))!))
        XCTAssertEqual(RefillPlanner.alerts(s, now: date(10, 18, 9), calendar: cal).map(\.daysBefore), [7, 5])
    }
}
