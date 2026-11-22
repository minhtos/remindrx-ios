import XCTest
@testable import MedReminder

final class NDCDetectorTests: XCTestCase {
    private func keys(_ text: String) -> Set<String> { NDCDetector.detect(in: text).keys }

    // MARK: hyphenated forms

    func testHyphenated542() {
        let r = NDCDetector.detect(in: "NDC 12345-6789-01 TAB")
        XCTAssertEqual(r.keys, ["123456789"])
        XCTAssertEqual(r.matches.map(\.display), ["12345-6789-01"])
    }

    func testHyphenated532() { XCTAssertEqual(keys("12345-678-90"), ["12345678"]) }
    func testHyphenated442() { XCTAssertEqual(keys("1234-5678-90"), ["12345678"]) }
    func testHyphenated541() {
        let r = NDCDetector.detect(in: "12345-6789-0")
        XCTAssertEqual(r.keys, ["123456789"])
        XCTAssertEqual(r.matches.first?.display, "12345-6789-0")
    }

    func testHyphenatedWithoutPackageGroup() { XCTAssertEqual(keys("NDC 12345-6789"), ["123456789"]) }
    func testEnDashSeparator() { XCTAssertEqual(keys("12345\u{2013}6789\u{2013}01"), ["123456789"]) }

    func testMultipleMatchesUnion() {
        XCTAssertEqual(keys("12345-6789-01 and 1234-5678-90"), ["123456789", "12345678"])
    }

    // MARK: NDC-labeled bare digits

    func testPlain11Digit() {
        let r = NDCDetector.detect(in: "NDC 12345678901")
        XCTAssertEqual(r.keys, ["12345678", "123456789"])
        XCTAssertEqual(r.matches.first?.display, "NDC 12345678901")
    }

    func testPlain10DigitColonLowercase() { XCTAssertEqual(keys("ndc: 1234567890"), ["12345678", "123456789"]) }
    func testPlainHashNoSpace() { XCTAssertEqual(keys("NDC#1234567890"), ["12345678", "123456789"]) }
    func testPlainWithoutLabelDoesNotMatch() { XCTAssertEqual(keys("1234567890"), []) }
    func testPlainWrongLengthDoesNotMatch() {
        XCTAssertEqual(keys("NDC 123456789"), [])
        XCTAssertEqual(keys("NDC 123456789012"), [])
    }

    // MARK: non-matches

    func testDateSlashesDoNotMatch() { XCTAssertEqual(keys("DISCARD AFTER 04/21/27"), []) }
    func testIsoDateDoesNotMatch() { XCTAssertEqual(keys("FILLED 2026-04-21"), []) }
    func testPhoneNumbersDoNotMatch() {
        XCTAssertEqual(keys("PHONE 555-123-4567"), [])
        XCTAssertEqual(keys("(555) 123-4567"), [])
        XCTAssertEqual(keys("1-800-555-1234"), [])
    }
    func testRxNumbersDoNotMatch() {
        XCTAssertEqual(keys("RX# 1234567"), [])
        XCTAssertEqual(keys("Rx 1234567-01"), [])
    }
    func testEmptyAndProse() {
        XCTAssertEqual(keys(""), [])
        XCTAssertEqual(keys("TAKE ONE TABLET BY MOUTH ONCE DAILY QTY 28"), [])
    }

    /// Faithful-port behavior, pinned on purpose: Android's ndcHyphen cannot tell ZIP+4 (5-4) from a
    /// 5-4 NDC without a package group, so it yields a key. With no database here it is only a
    /// candidate; a lookup downstream rejects it. Without the hyphen there is no match.
    func testZipPlus4IsOnlyACandidateKey() {
        XCTAssertEqual(keys("MIAMI FL 33101-1234"), ["331011234"])
        XCTAssertEqual(keys("MIAMI FL 331011234"), [])
    }
}

final class ScanSpikeGeometryTests: XCTestCase {
    func testStripVisionROI() {
        let r = ScanSpikeGeometry.stripVisionROI
        XCTAssertEqual(r.origin.x, 0.30, accuracy: 1e-9)
        XCTAssertEqual(r.size.width, 0.40, accuracy: 1e-9)
        XCTAssertEqual(r.origin.y, 0, accuracy: 1e-9)
        XCTAssertEqual(r.size.height, 1.0, accuracy: 1e-9)
    }

    func testTopLeftToVisionFlipsY() {
        // Top-left origin: a band 20% down, 30% tall. Bottom-left y = 1 - 0.2 - 0.3 = 0.5.
        let v = ScanSpikeGeometry.visionRect(fromTopLeft: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.3))
        XCTAssertEqual(v.origin.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(v.origin.y, 0.5, accuracy: 1e-9)
        XCTAssertEqual(v.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(v.height, 0.3, accuracy: 1e-9)
    }

    func testTopBandMapsToHighVisionY() {
        let v = ScanSpikeGeometry.visionRect(fromTopLeft: CGRect(x: 0, y: 0, width: 1, height: 0.25))
        XCTAssertEqual(v.origin.y, 0.75, accuracy: 1e-9)
    }

    func testFullHeightStripIsFlipInvariant() {
        XCTAssertEqual(ScanSpikeGeometry.visionRect(fromTopLeft: ScanSpikeGeometry.stripTopLeft),
                       ScanSpikeGeometry.stripTopLeft)
    }

    func testPixelRectFromVisionROI() {
        let vision = CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.3)   // bottom-left origin
        let p = ScanSpikeGeometry.pixelRect(fromVision: vision, imageSize: CGSize(width: 1000, height: 2000))
        // top-left origin: y = (1 - 0.5 - 0.3) * 2000 = 400
        XCTAssertEqual(p.origin.x, 100, accuracy: 1e-6)
        XCTAssertEqual(p.origin.y, 400, accuracy: 1e-6)
        XCTAssertEqual(p.width, 500, accuracy: 1e-6)
        XCTAssertEqual(p.height, 600, accuracy: 1e-6)
    }

    func testStripPixelRect() {
        let p = ScanSpikeGeometry.pixelRect(fromVision: ScanSpikeGeometry.stripVisionROI,
                                            imageSize: CGSize(width: 1000, height: 2000))
        XCTAssertEqual(p.origin.x, 300, accuracy: 1e-6)
        XCTAssertEqual(p.origin.y, 0, accuracy: 1e-6)
        XCTAssertEqual(p.width, 400, accuracy: 1e-6)
        XCTAssertEqual(p.height, 2000, accuracy: 1e-6)
    }
}
