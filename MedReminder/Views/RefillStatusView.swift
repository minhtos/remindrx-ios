import SwiftUI

/// Days of supply left for one medication, and refills left when known. State is carried by icon + text,
/// never color alone.
struct RefillStatusView: View {
    let status: RefillStatus
    var refillsRemaining: Int? = nil
    var font: Font = Theme.Font.body

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Label(text, systemImage: icon)
                .foregroundStyle(needsAttention ? Theme.Palette.warning : Theme.Palette.inkMuted)
            if let refillsRemaining {
                Label(Self.refillsText(refillsRemaining),
                      systemImage: refillsRemaining == 0 ? "exclamationmark.circle" : "arrow.clockwise")
                    .foregroundStyle(refillsRemaining == 0 ? Theme.Palette.warning : Theme.Palette.inkMuted)
            }
        }
        .font(font)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "2 refills left", "1 refill left", or the renewal state when none are left.
    static func refillsText(_ refills: Int) -> String {
        switch refills {
        case ...0: "No refills left — renewal needed"
        case 1: "1 refill left"
        default: "\(refills) refills left"
        }
    }

    private var needsAttention: Bool {
        switch status {
        case .remaining(let days, _): days <= (RefillPlanner.alertDaysBefore.max() ?? 0)
        case .ranOut: true
        default: false
        }
    }

    private var icon: String {
        switch status {
        case .remaining: needsAttention ? "exclamationmark.circle" : "calendar"
        case .ranOut: "exclamationmark.triangle"
        case .asNeeded, .needsDetails, .noScheduledDays: "info.circle"
        }
    }

    private var text: String {
        switch status {
        case .remaining(0, _):
            "Runs out today. Time to refill."
        case .remaining(let days, let runout):
            "About \(days) day\(days == 1 ? "" : "s") left — runs out around \(Self.day(runout))"
        case .ranOut(let runout):
            "Ran out around \(Self.day(runout)). After you refill, update the quantity and fill date."
        case .asNeeded:
            "As-needed medications don't get refill or renewal alerts, because how much you use varies."
        case .needsDetails(true, true):
            "Add the quantity dispensed and the fill date to get refill alerts."
        case .needsDetails(true, false):
            "Add the quantity dispensed to get refill alerts."
        case .needsDetails(false, _):
            "Add the fill date to get refill alerts."
        case .noScheduledDays:
            "Choose at least one day to estimate your supply."
        }
    }

    private static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }
}
