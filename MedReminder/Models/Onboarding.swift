import Foundation

/// First-run introduction: its pages, in order, and the flag that records it was seen.
/// Explains only; it never requests a system permission (see OnboardingView).
enum Onboarding {
    enum Key {
        /// Read by `@AppStorage` in RootView. Renaming it would show onboarding again to everyone.
        static let completed = "onboarding.completed"
    }

    enum Page: Int, CaseIterable, Identifiable {
        case welcome, permissions, safety
        var id: Int { rawValue }
        var isLast: Bool { Onboarding.next(after: self) == nil }
    }

    /// The page after `page`, or nil when `page` is the last one (finishing completes onboarding).
    static func next(after page: Page) -> Page? {
        Page(rawValue: page.rawValue + 1)
    }

    static func isCompleted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: Key.completed)
    }
}
