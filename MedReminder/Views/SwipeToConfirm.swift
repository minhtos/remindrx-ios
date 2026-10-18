import SwiftUI
import UIKit

/// Slide-to-confirm control. VoiceOver / Switch Control users get a plain button instead.
struct SwipeToConfirm: View {
    let label: String
    let onConfirm: () -> Void

    @State private var offset: CGFloat = 0
    @State private var confirmed = false

    private let inset = Theme.Space.xs

    var body: some View {
        GeometryReader { geo in
            let maxX = max(geo.size.width - Theme.Size.swipeThumb - inset * 2, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Palette.primary.opacity(0.12))
                Text(label)
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.Palette.primary)
                    .frame(maxWidth: .infinity)
                    .opacity(1 - Double(offset / maxX))
                Circle()
                    .fill(Theme.Palette.primary)
                    .frame(width: Theme.Size.swipeThumb, height: Theme.Size.swipeThumb)
                    .overlay(
                        Image(systemName: confirmed ? "checkmark" : "chevron.right")
                            .font(.title3.bold())
                            .foregroundStyle(Theme.Palette.onPrimary)
                    )
                    .padding(inset)
                    .offset(x: offset)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                guard !confirmed else { return }
                                offset = min(max(0, value.translation.width), maxX)
                            }
                            .onEnded { _ in
                                if offset > maxX * 0.85 {
                                    confirmed = true
                                    offset = maxX
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    onConfirm()
                                } else {
                                    withAnimation(.spring(duration: 0.25)) { offset = 0 }
                                }
                            }
                    )
            }
        }
        .frame(height: Theme.Size.swipeTrack)
        .accessibilityRepresentation { Button(label, action: onConfirm) }
    }
}
