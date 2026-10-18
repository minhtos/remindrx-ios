import SwiftUI

/// First-run introduction, shown once as a full-screen cover from RootView. It only explains:
/// the camera prompt comes from iOS the first time the patient taps "Scan label", and the
/// notification prompt from RootView once this cover is dismissed.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page: Onboarding.Page = .welcome

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            HStack {
                Spacer()
                Button("Skip", action: onFinish)
                    .font(Theme.Font.body)
                    .frame(minWidth: Theme.Size.touchMin, minHeight: Theme.Size.touchMin)
                    .accessibilityHint("Closes the introduction")
                    .opacity(page.isLast ? 0 : 1)
                    .disabled(page.isLast)
                    .accessibilityHidden(page.isLast)
            }
            TabView(selection: $page) {
                ForEach(Onboarding.Page.allCases) { page in
                    OnboardingPageView(page: page).tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            PageIndicator(current: page)
            Button(page.isLast ? "Get started" : "Continue") {
                if let next = Onboarding.next(after: page) {
                    withAnimation { page = next }
                } else {
                    onFinish()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityHint(page.isLast ? "Closes the introduction" : "Shows the next page")
        }
        .padding([.horizontal, .bottom], Theme.Space.l)
        .background(Theme.Palette.canvas)
    }
}

private struct OnboardingPageView: View {
    let page: Onboarding.Page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                SymbolBadge(symbol: symbol)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(title)
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(lead)
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.inkMuted)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(rows, id: \.title) { row in
                        OnboardingRow(symbol: row.symbol, title: row.title, detail: row.detail)
                    }
                }
                if let note {
                    Text(note)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Palette.inkMuted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, Theme.Space.m)
        }
    }

    private var symbol: String {
        switch page {
        case .welcome: "pills.fill"
        case .permissions: "hand.raised"
        case .safety: "checkmark.shield"
        }
    }

    private var title: String {
        switch page {
        case .welcome: "Welcome to RemindRx"
        case .permissions: "Two permissions, asked when needed"
        case .safety: "You always review the label before saving"
        }
    }

    private var lead: String {
        switch page {
        case .welcome: "Medication reminders, set up from the label on your bottle."
        case .permissions: "RemindRx asks for each one only when a feature needs it."
        case .safety: "RemindRx never saves a medication on its own."
        }
    }

    private var rows: [(symbol: String, title: String, detail: String)] {
        switch page {
        case .welcome:
            [("doc.text.viewfinder", "Scan your prescription label", "Use the camera, or choose a photo of the label."),
             ("iphone", "Read on your iPhone", "The label's text is read on this device."),
             ("bell.badge", "Follow your dose schedule", "Reminders at the right times, built around your day.")]
        case .permissions:
            [("camera", "Camera", "To read your label. iOS asks the first time you tap Scan label. You can choose a photo instead."),
             ("bell", "Notifications", "To remind you when a dose is due. iOS asks once, right after this introduction.")]
        case .safety:
            [("doc.text.magnifyingglass", "Check every detail", "After a scan, compare the name, strength and directions with your label."),
             ("checkmark.circle", "Confirm it yourself", "Switch on \u{201C}I have checked these details against my label\u{201D} before you save."),
             ("questionmark.circle", "No guessing", "If we can't read how often to take it, we won't guess. You choose.")]
        }
    }

    private var note: String? {
        switch page {
        case .welcome: nil
        case .permissions: "You can change either one at any time in the Settings app."
        case .safety: "RemindRx is a reminder tool, not medical advice. Always follow your prescriber's and pharmacist's instructions."
        }
    }
}

private struct OnboardingRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: symbol)
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Palette.primary)
                .frame(minWidth: Theme.Size.touchMin)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title).font(Theme.Font.title).foregroundStyle(Theme.Palette.ink)
                Text(detail).font(Theme.Font.body).foregroundStyle(Theme.Palette.inkMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Current page is a wider capsule, so position is shown by shape as well as colour.
private struct PageIndicator: View {
    let current: Onboarding.Page

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ForEach(Onboarding.Page.allCases) { page in
                Capsule()
                    .fill(page == current ? Theme.Palette.primary : Theme.Palette.hairline)
                    .frame(width: page == current ? Theme.Space.l : Theme.Space.s, height: Theme.Space.s)
            }
        }
        .animation(.default, value: current)
        .accessibilityElement()
        .accessibilityLabel("Page \(current.rawValue + 1) of \(Onboarding.Page.allCases.count)")
    }
}
