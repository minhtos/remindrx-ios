import SwiftUI

/// The patient's two choices for a pending special-timing change (see `TimingReview`).
struct TimingReviewActions {
    var proposal: TimingProposal
    var onConfirm: () -> Void
    var onKeep: () -> Void
}

/// "Review timing change": what a special-timing rule would move, and why. Reminders keep the current times
/// until the patient chooses, so the text says so. Both choices look alike: neither is the nudged default.
struct TimingReviewSummary: View {
    let proposal: TimingProposal

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Label("Review timing change", systemImage: "clock.arrow.2.circlepath")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Palette.ink)
            Text(proposal.name).font(Theme.Font.body).foregroundStyle(Theme.Palette.ink)
            Text(proposal.reason).font(Theme.Font.body).foregroundStyle(Theme.Palette.inkMuted)
            times("Your times now", proposal.current)
            times("Suggested times", proposal.proposed)
            Text("Your reminders stay at your times now until you choose.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Palette.inkMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func times(_ title: String, _ minutes: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
            Text(minutes.map(\.clockString).joined(separator: ", "))
                .font(Theme.Font.body)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.ink)
        }
    }
}

/// The two choices, for a card (the form puts them in rows of their own).
struct TimingReviewButtons: View {
    let actions: TimingReviewActions

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            Button("Use the suggested times", action: actions.onConfirm)
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Moves the reminders for \(actions.proposal.name) to the suggested times.")
            Button("Keep my current times", action: actions.onKeep)
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Your reminders stay as they are, and this suggestion will not ask again.")
        }
    }
}
