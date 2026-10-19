import Foundation

/// Medications that work best at a particular time relative to meals, whatever the routine default.
/// Matching is by exact drug-name token (or token sequence, e.g. "ferrous sulfate"), case-insensitive,
/// against the listed generic and brand names only: "esomeprazole" is its own entry and never matches
/// "omeprazole", liothyronine is a different drug from levothyroxine, and doxycycline and minocycline are
/// not tetracycline. A combination product never matches (none is listed). A match is only a suggestion;
/// the patient confirms the time like every other read.
struct SpecialTiming: Equatable {
    enum Rule: String, Equatable {
        /// Tier 1: a once-a-day (or weekly-pattern) morning dose at breakfast − 60. Sets the time of day only,
        /// never the days.
        case beforeBreakfast
        /// Tier 2: each meal-tied dose 1 hour before its meal (the before-meal offset becomes −60). A bedtime
        /// dose stays at bedtime.
        case beforeMeals
        /// Tier 3: educational text shown with the medication; no effect on any time.
        case noteOnly
    }

    /// The table entry's generic name, e.g. "levothyroxine" (also when matched by brand).
    var generic: String
    var rule: Rule
    /// Minutes relative to the meal (breakfast for Tier 1, each meal for Tier 2); 0 for a note.
    var minutesFromMeal: Int
    var reason: String
    /// Bumped when an entry's advice changes, so medications saved under the old advice are asked again.
    var version = 1

    /// Stable identity of the advice: table entry + tier + offset + version, e.g.
    /// "alendronate|beforeBreakfast|-60|1". Each medication records the one its reminder times follow
    /// (see `TimingReview`), so a new or changed rule is detected instead of silently moving the times.
    var ruleID: String { [generic, rule.rawValue, String(minutesFromMeal), String(version)].joined(separator: "|") }

    /// Recorded for a medication whose times follow no rule.
    static let noRuleID = "none"

    init(generic: String, rule: Rule, minutesFromMeal: Int, reason: String, version: Int = 1) {
        self.generic = generic
        self.rule = rule
        self.minutesFromMeal = minutesFromMeal
        self.reason = reason
        self.version = version
    }

    /// The rule a recorded id names: the table's entry (with its current wording) when it is still there,
    /// otherwise rebuilt from the id itself, so times saved under an old rule can still be reproduced.
    /// Nil for `noRuleID` or an unreadable id (no rule).
    init?(ruleID id: String) {
        if let entry = Self.table.first(where: { Self.timing(for: $0).ruleID == id }) {
            self = Self.timing(for: entry)
            return
        }
        let parts = id.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, !parts[0].isEmpty, let rule = Rule(rawValue: parts[1]),
              let minutes = Int(parts[2]), let version = Int(parts[3]) else { return nil }
        self = SpecialTiming(generic: parts[0], rule: rule, minutesFromMeal: minutes,
                             reason: rule == .noteOnly ? "" : Self.confirmedEarlierReason, version: version)
    }

    /// Tier 3's text, shown on its own (the timing tiers' reasons show with the suggested times).
    var note: String? { rule == .noteOnly ? reason : nil }

    private struct Entry {
        var generic: String
        var brands: [String] = []
        var rule: Rule
        var reason: String
        /// Tokens naming a form of the drug with different timing advice; any of them means no match.
        var excluding: Set<String> = []
        var version = 1
    }

    static let beforeMealMinutes = -60
    static let emptyStomachReason = "works best on an empty stomach — 1 hour before breakfast"
    static let bisphosphonateReason = emptyStomachReason
        + ". Take it with a full glass of plain water, stay upright for 30 to 60 minutes, and take nothing else by mouth before breakfast"
    static let ironReason = "is absorbed best on an empty stomach — 1 hour before breakfast is a suggestion, not a rule"
    static let beforeMealsReason = "works best on an empty stomach — 1 hour before each meal. A bedtime dose stays at bedtime"
    static let sildenafilNote = "Works faster on an empty stomach; high-fat meals can slow it down."
    static let fluoroquinoloneNote = "Best taken apart from calcium, iron, and antacids, which can block absorption."
    /// A rule no longer in the table that a medication's times still follow (the patient has not moved them).
    static let confirmedEarlierReason = "keeps the timing you confirmed earlier"

    private static let table: [Entry] = [
        // Tier 1: levothyroxine and the whole proton-pump-inhibitor class (Prompt H).
        Entry(generic: "levothyroxine", brands: ["synthroid", "levoxyl", "tirosint", "unithroid", "euthyrox"],
              rule: .beforeBreakfast, reason: emptyStomachReason),
        Entry(generic: "omeprazole", brands: ["prilosec"], rule: .beforeBreakfast, reason: emptyStomachReason),
        Entry(generic: "esomeprazole", brands: ["nexium"], rule: .beforeBreakfast, reason: emptyStomachReason),
        Entry(generic: "pantoprazole", brands: ["protonix"], rule: .beforeBreakfast, reason: emptyStomachReason),
        Entry(generic: "lansoprazole", brands: ["prevacid"], rule: .beforeBreakfast, reason: emptyStomachReason),
        Entry(generic: "dexlansoprazole", brands: ["dexilant"], rule: .beforeBreakfast, reason: emptyStomachReason),
        Entry(generic: "rabeprazole", brands: ["aciphex"], rule: .beforeBreakfast, reason: emptyStomachReason),
        // Tier 1: bisphosphonates, with the class instructions. Delayed-release risedronate is taken right
        // after breakfast instead, so it is excluded.
        Entry(generic: "alendronate", brands: ["fosamax"], rule: .beforeBreakfast, reason: bisphosphonateReason),
        Entry(generic: "risedronate", brands: ["actonel"], rule: .beforeBreakfast, reason: bisphosphonateReason,
              excluding: ["dr", "delayed"]),
        Entry(generic: "ibandronate", brands: ["boniva"], rule: .beforeBreakfast, reason: bisphosphonateReason),
        // Tier 1: iron salts (suggestion only).
        Entry(generic: "ferrous sulfate", rule: .beforeBreakfast, reason: ironReason),
        Entry(generic: "ferrous gluconate", rule: .beforeBreakfast, reason: ironReason),
        Entry(generic: "ferrous fumarate", rule: .beforeBreakfast, reason: ironReason),
        // Tier 2: 1 hour before each meal. Doxycycline and minocycline are deliberately absent.
        Entry(generic: "sucralfate", brands: ["carafate"], rule: .beforeMeals, reason: beforeMealsReason),
        Entry(generic: "ampicillin", rule: .beforeMeals, reason: beforeMealsReason),
        Entry(generic: "tetracycline", rule: .beforeMeals, reason: beforeMealsReason),
        // Tier 3: notes only, no time change.
        Entry(generic: "sildenafil", brands: ["viagra"], rule: .noteOnly, reason: sildenafilNote),
        Entry(generic: "ciprofloxacin", brands: ["cipro"], rule: .noteOnly, reason: fluoroquinoloneNote),
        Entry(generic: "levofloxacin", rule: .noteOnly, reason: fluoroquinoloneNote),
    ]

    /// Every name in the table (generics and brands), for tests and review.
    static var allNames: [String] { table.flatMap { [$0.generic] + $0.brands } }

    static func names(_ rule: Rule) -> [String] {
        table.filter { $0.rule == rule }.flatMap { [$0.generic] + $0.brands }
    }

    static func match(name: String) -> SpecialTiming? {
        let lower = name.lowercased()
        let tokens = lower.split { !$0.isLetter }.map(String.init)
        guard !isCombination(lower, tokens: tokens),
              let entry = table.first(where: { entry in
                  entry.excluding.isDisjoint(with: tokens)
                      && ([entry.generic] + entry.brands).contains { Self.hasPhrase(tokens, $0) }
              })
        else { return nil }
        return timing(for: entry)
    }

    private static func timing(for entry: Entry) -> SpecialTiming {
        SpecialTiming(generic: entry.generic, rule: entry.rule,
                      minutesFromMeal: entry.rule == .noteOnly ? 0 : beforeMealMinutes, reason: entry.reason,
                      version: entry.version)
    }

    /// "alendronate/cholecalciferol", "Fosamax Plus D", "Actonel with Calcium", "ampicillin-sulbactam".
    /// A hyphen inside "delayed-release" / "extended-release" is a dosage form, not a second drug.
    private static func isCombination(_ name: String, tokens: [String]) -> Bool {
        name.contains { "/+&,".contains($0) }
            || !Set(tokens).isDisjoint(with: ["and", "plus", "with"])
            || name.range(of: #"\p{L}-(?!release\b)\p{L}"#, options: .regularExpression) != nil
    }

    /// Whether the name's tokens contain the phrase's tokens contiguously, in order.
    private static func hasPhrase(_ tokens: [String], _ phrase: String) -> Bool {
        let words = phrase.split(separator: " ").map(String.init)
        guard !words.isEmpty, tokens.count >= words.count else { return false }
        return (0...(tokens.count - words.count)).contains { Array(tokens[$0..<$0 + words.count]) == words }
    }
}
