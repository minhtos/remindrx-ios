import CoreGraphics

/// Region-of-interest math for the capture spike. Vision uses normalized coordinates with a
/// BOTTOM-LEFT origin; UIKit/SwiftUI/pixel space is top-left.
enum ScanSpikeGeometry {
    /// Central vertical strip in top-left normalized coordinates: x 0.30, width 0.40, full height.
    static let stripTopLeft = CGRect(x: 0.30, y: 0, width: 0.40, height: 1.0)

    /// The same strip as handed to `VNRequest.regionOfInterest`.
    static var stripVisionROI: CGRect { visionRect(fromTopLeft: stripTopLeft) }

    /// Top-left normalized rect -> Vision (bottom-left) normalized rect.
    static func visionRect(fromTopLeft r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: 1 - r.minY - r.height, width: r.width, height: r.height)
    }

    /// Vision normalized rect -> top-left pixel rect, for overlays and tests.
    static func pixelRect(fromVision r: CGRect, imageSize: CGSize) -> CGRect {
        CGRect(x: r.minX * imageSize.width,
               y: (1 - r.minY - r.height) * imageSize.height,
               width: r.width * imageSize.width,
               height: r.height * imageSize.height)
    }
}
