import UIKit
import Vision

/// Two-pass on-device OCR for the capture spike. Output is verbatim: one recognized line per row,
/// top candidate only, no parsing or cleanup.
enum ScanSpikeRecognizer {
    struct Output: Equatable {
        /// Pass 1: central vertical strip (`ScanSpikeGeometry.stripVisionROI`).
        let strip: String
        /// Pass 2: full frame, no region of interest.
        let full: String
    }

    static func runBothPasses(on image: UIImage) async throws -> Output {
        guard let cg = image.cgImage else { return Output(strip: "", full: "") }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let strip = try await recognize(cgImage: cg, orientation: orientation, roi: ScanSpikeGeometry.stripVisionROI)
        let full = try await recognize(cgImage: cg, orientation: orientation, roi: nil)
        return Output(strip: strip, full: full)
    }

    private static func recognize(cgImage: CGImage, orientation: CGImagePropertyOrientation,
                                  roi: CGRect?) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let lines = (request.results as? [VNRecognizedTextObservation])?
                    .compactMap { $0.topCandidates(1).first?.string } ?? []
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            if let roi { request.regionOfInterest = roi }
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
                do { try handler.perform([request]) } catch { /* completion handler reports the error */ }
            }
        }
    }
}
