import AppKit
import CoreGraphics
import Foundation
import Vision

enum OCRHelper {
    /// Captures a screen-space CGRect and runs Korean + English Vision text recognition.
    /// Used strictly as a fallback when an AX container renders text without exposing AXStaticText/AXTextArea.
    static func recognizeText(inScreenRect rect: CGRect, windowID: CGWindowID? = nil) -> [String] {
        guard rect.width > 4 && rect.height > 4 else { return [] }
        guard let image = CGWindowListCreateImage(
            rect,
            windowID != nil ? .optionIncludingWindow : .optionOnScreenOnly,
            windowID ?? kCGNullWindowID,
            [.bestResolution, .boundsIgnoreFraming]
        ) else {
            return []
        }

        var lines: [String] = []
        let request = VNRecognizeTextRequest { req, _ in
            guard let obs = req.results as? [VNRecognizedTextObservation] else { return }
            let sorted = obs.sorted { a, b in
                if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.02 {
                    return a.boundingBox.midY > b.boundingBox.midY
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            for o in sorted {
                if let top = o.topCandidates(1).first {
                    let s = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { lines.append(s) }
                }
            }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return lines
    }
}
