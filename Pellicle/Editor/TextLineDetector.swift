import CoreGraphics
import Vision

/// The lines of text in an image, for the highlighter to fit its band to.
nonisolated enum TextLineDetector {
    /// Line boxes in document points, top-left origin, for an image shown at `size` points.
    static func lines(in image: CGImage, size: CGSize) -> [CGRect] {
        let request = VNRecognizeTextRequest()
        // Only the line boxes matter here, and the fast reader finds them in a fraction of the time.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).map { observation in
            let box = observation.boundingBox
            return CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
        }
    }
}
