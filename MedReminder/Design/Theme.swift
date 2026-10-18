import SwiftUI
import UIKit

// Tokens mirror /DESIGN.md. Views must use these; no literal colors or spacing in views.

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

enum Theme {
    enum Palette {
        static let primary = Color(light: 0x0066cc, dark: 0x2997ff)
        static let onPrimary = Color(light: 0xffffff, dark: 0x000000)
        static let canvas = Color(light: 0xffffff, dark: 0x000000)
        static let surface = Color(light: 0xf5f5f7, dark: 0x1c1c1e)
        static let ink = Color(light: 0x1d1d1f, dark: 0xf5f5f7)
        static let inkMuted = Color(light: 0x6e6e73, dark: 0x98989d)
        static let hairline = Color(light: 0xe0e0e0, dark: 0x38383a)
        static let success = Color(light: 0x1a7f37, dark: 0x30d158)
        static let warning = Color(light: 0xb25e00, dark: 0xff9f0a)
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let card: CGFloat = 18
        static let field: CGFloat = 10
    }

    enum Size {
        static let touchMin: CGFloat = 44
        static let button: CGFloat = 52
        static let swipeTrack: CGFloat = 64
        static let swipeThumb: CGFloat = 56
    }

    enum Font {
        static let time = SwiftUI.Font.title.weight(.semibold).monospacedDigit()
        static let title = SwiftUI.Font.headline
        static let body = SwiftUI.Font.body
        static let caption = SwiftUI.Font.footnote
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.title)
            .foregroundStyle(Theme.Palette.onPrimary)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.button)
            .background(Theme.Palette.primary, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.title)
            .foregroundStyle(Theme.Palette.primary)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.button)
            .overlay(Capsule().stroke(Theme.Palette.primary, lineWidth: 1.5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(Theme.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
    }
}

// MARK: - Time helpers

extension Date {
    static func from(minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: (minutes / 60) % 24, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    var minutesOfDay: Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: self)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

extension Int {
    var clockString: String { Date.from(minutes: self).formatted(date: .omitted, time: .shortened) }
}

extension Binding where Value == Int {
    /// Bridge minutes-after-midnight storage to a DatePicker.
    var asDate: Binding<Date> {
        Binding<Date>(get: { Date.from(minutes: wrappedValue) }, set: { wrappedValue = $0.minutesOfDay })
    }
}
