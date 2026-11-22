import Foundation

/// Expected fields of the 3 sanitized reference bottles, shown beside OCR output for eyeball scoring.
struct ReferenceBottle: Identifiable {
    let id: Int
    let pharmacy: String
    let fields: [(label: String, value: String)]

    static let all: [ReferenceBottle] = [
        ReferenceBottle(id: 1, pharmacy: "Walmart", fields: [
            ("Name", "doxycycline monohydrate"),
            ("Strength", "100 mg"),
            ("Form", "capsule"),
            ("Sig", "Take 1 Capsule by mouth twice daily with food"),
            ("Frequency", "twice daily (BID)"),
            ("Quantity", "28 (printed \"QTY 28\")"),
            ("NDC printed", "NO"),
        ]),
        ReferenceBottle(id: 2, pharmacy: "Kelsey", fields: [
            ("Name", "prenatal vitamins"),
            ("Strength", "28-0.8 mg"),
            ("Form", "tablet"),
            ("Sig", "TAKE ONE TABLET BY MOUTH ONCE DAILY"),
            ("Frequency", "once daily (QD)"),
            ("Quantity", "100 (printed as bare \"#100\")"),
            ("NDC printed", "YES"),
        ]),
        ReferenceBottle(id: 3, pharmacy: "Kelsey", fields: [
            ("Name", "valacyclovir hydrochloride"),
            ("Strength", "500 mg"),
            ("Form", "tablet"),
            ("Frequency", "twice daily (BID)"),
            ("Quantity", "100 (printed \"#100\" directly above the dispense line)"),
            ("Fill date", "2026-04-21"),
            ("Not the fill date", "discard date 04/21/27 also on the label"),
            ("NDC printed", "YES"),
        ]),
    ]
}
