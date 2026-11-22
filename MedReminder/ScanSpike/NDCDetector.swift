import Foundation

/// Pure NDC candidate extraction. Port of remindrx-android DrugMatcher.ndcKeys (same patterns, same
/// key normalization). No drug database here: it only returns candidate keys and what matched.
enum NDCDetector {
    struct Match: Equatable {
        let display: String
        let keys: Set<String>
    }

    struct Result: Equatable {
        let matches: [Match]
        var keys: Set<String> { matches.reduce(into: []) { $0.formUnion($1.keys) } }
    }

    // Android: (?<![\d-])(\d{4,5})[-–](\d{3,4})(?:[-–]\d{1,2})?(?!\d)
    private static let hyphen = try! NSRegularExpression(
        pattern: #"(?<![\d-])(\d{4,5})[-–](\d{3,4})(?:[-–]\d{1,2})?(?!\d)"#)
    // Android: \bNDC\s*[:#]?\s*(\d{10,11})\b, case-insensitive
    private static let plain = try! NSRegularExpression(
        pattern: #"\bNDC\s*[:#]?\s*(\d{10,11})\b"#, options: [.caseInsensitive])

    static func detect(in text: String) -> Result {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var matches: [Match] = []

        for m in hyphen.matches(in: text, range: full) {
            let key = ns.substring(with: m.range(at: 1)) + ns.substring(with: m.range(at: 2))
            matches.append(Match(display: ns.substring(with: m.range), keys: [key]))
        }
        for m in plain.matches(in: text, range: full) {
            let digits = ns.substring(with: m.range(at: 1))
            matches.append(Match(display: ns.substring(with: m.range),
                                 keys: [String(digits.prefix(8)), String(digits.prefix(9))]))
        }
        return Result(matches: matches)
    }
}
