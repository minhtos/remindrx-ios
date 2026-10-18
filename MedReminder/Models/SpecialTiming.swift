import Foundation

/// Medications whose once-a-day dose works best at a particular time, whatever the routine default.
/// Matching is by exact drug-name token, case-insensitive: "esomeprazole" is its own entry and never
/// matches "omeprazole", and liothyronine is a different drug from levothyroxine. A match is only a
/// suggestion; the patient confirms the time like every other read.
struct SpecialTiming: Equatable {
    /// The table entry's generic name, e.g. "levothyroxine" (also when matched by brand).
    var generic: String
    /// Minutes relative to breakfast.
    var minutesFromBreakfast: Int
    var reason: String

    private struct Entry {
        var generic: String
        var brands: [String]
    }

    static let beforeBreakfastMinutes = -60
    static let emptyStomachReason = "works best on an empty stomach — 1 hour before breakfast"

    /// Levothyroxine and the whole proton-pump-inhibitor class: 1 hour before breakfast.
    private static let beforeBreakfast: [Entry] = [
        Entry(generic: "levothyroxine", brands: ["synthroid", "levoxyl", "tirosint", "unithroid", "euthyrox"]),
        Entry(generic: "omeprazole", brands: ["prilosec"]),
        Entry(generic: "esomeprazole", brands: ["nexium"]),
        Entry(generic: "pantoprazole", brands: ["protonix"]),
        Entry(generic: "lansoprazole", brands: ["prevacid"]),
        Entry(generic: "dexlansoprazole", brands: ["dexilant"]),
        Entry(generic: "rabeprazole", brands: ["aciphex"]),
    ]

    /// Every name in the table (generics and brands), for tests and review.
    static var allNames: [String] { beforeBreakfast.flatMap { [$0.generic] + $0.brands } }

    static func match(name: String) -> SpecialTiming? {
        let tokens = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        guard let entry = beforeBreakfast.first(where: { tokens.contains($0.generic) || !tokens.isDisjoint(with: $0.brands) })
        else { return nil }
        return SpecialTiming(generic: entry.generic, minutesFromBreakfast: beforeBreakfastMinutes,
                             reason: emptyStomachReason)
    }
}
