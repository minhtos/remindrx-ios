import SwiftUI

/// An SF Symbol on a quiet surface disc. Decorative: the text next to it carries the meaning.
struct SymbolBadge: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(Theme.Font.time)
            .imageScale(.large)
            .foregroundStyle(Theme.Palette.primary)
            .padding(Theme.Space.l)
            .background(Theme.Palette.surface, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A screen with nothing in it yet: icon, title, one sentence, and exactly one primary action.
/// Scrolls instead of truncating at accessibility text sizes.
struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String
    let actionHint: String
    let action: () -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: Theme.Space.m) {
                    SymbolBadge(symbol: symbol)
                    Text(title)
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(message)
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.inkMuted)
                    Button(actionTitle, action: action)
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityHint(actionHint)
                        .padding(.top, Theme.Space.s)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Theme.Space.l)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .background(Theme.Palette.canvas)
    }
}
