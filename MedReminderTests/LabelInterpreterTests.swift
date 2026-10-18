import XCTest
@testable import MedReminder

final class LabelInterpreterTests: XCTestCase {
    let parser = RuleBasedInterpreter()

    func testFullLabel() {
        let text = """
        WALGREENS PHARMACY
        JOHN DOE
        METFORMIN HCL 500 MG TABLET
        TAKE 1 TABLET BY MOUTH TWICE DAILY WITH MEALS
        QTY: 60  REFILLS: 3
        DATE FILLED: 09/15/2026
        """
        let p = parser.parse(text)
        XCTAssertEqual(p.name, "Metformin Hcl")
        XCTAssertEqual(p.strength, "500 mg")
        XCTAssertEqual(p.frequency, .timesDaily(2))
        XCTAssertEqual(p.relation, .with)
        XCTAssertEqual(p.quantity, 60)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: p.fillDate ?? .distantPast)
        XCTAssertEqual([c.year, c.month, c.day], [2026, 9, 15])
    }

    private func sig(_ s: String) -> ParsedLabel { parser.parse("DRUGNAME 10 MG\n\(s)") }

    func testEveryNHours() { XCTAssertEqual(sig("Take 1 tablet by mouth every 8 hours").frequency, .everyHours(8)) }
    func testQ6H() { XCTAssertEqual(sig("Take 1 tablet q6h").frequency, .everyHours(6)) }
    func testBedtime() { XCTAssertEqual(sig("Take 1 tablet at bedtime").frequency, .bedtime) }
    func testQID() { XCTAssertEqual(sig("Take 1 tablet q.i.d. after meals").frequency, .timesDaily(4)) }
    func testTID() { XCTAssertEqual(sig("Take 1 tablet 3 times a day").frequency, .timesDaily(3)) }
    func testOnceDaily() { XCTAssertEqual(sig("Take 1 tablet by mouth once daily").frequency, .timesDaily(1)) }
    func testEveryMorning() { XCTAssertEqual(sig("Take 1 tablet every morning").frequency, .timesDaily(1)) }
    func testPRNWinsOverInterval() { XCTAssertEqual(sig("Take 1 tablet every 6 hours as needed for pain").frequency, .asNeeded) }
    func testUnknownFrequencyIsNil() { XCTAssertNil(sig("Take 1 tablet as directed").frequency) }
    func testTooFrequentIntervalIsNil() { XCTAssertNil(sig("Take 1 tablet every 2 hours").frequency) }
    // Prompt H: once weekly and every other day are now read as weekly patterns (days chosen at confirmation);
    // they must still never become once daily, and unsupported longer schedules stay unread.
    func testWeeklyIsNilNotOnceDaily() {
        XCTAssertEqual(sig("Take 1 tablet by mouth once weekly").frequency, .weekly(.once))
        XCTAssertEqual(sig("Take 1 tablet every other day").frequency, .weekly(.everyOtherDay))
        XCTAssertNil(sig("Take 1 tablet by mouth once monthly").frequency)
        XCTAssertNil(sig("Take 1 tablet twice weekly").frequency)
    }
    func testUnsupportedCountIsNilNotOnceDaily() { XCTAssertNil(sig("Take 1 tablet 5 times daily").frequency) }

    func testBeforeMeal() { XCTAssertEqual(sig("Take daily 30 minutes before breakfast").relation, .before) }
    func testEmptyStomach() { XCTAssertEqual(sig("Take once daily on an empty stomach").relation, .before) }
    func testAfterMeal() { XCTAssertEqual(sig("Take twice daily after meals").relation, .after) }
    func testWithOrWithoutFoodIsNone() { XCTAssertEqual(sig("Take daily with or without food").relation, .none) }
    func testNoMentionIsNone() { XCTAssertEqual(sig("Take once daily").relation, .none) }
}
