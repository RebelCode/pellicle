import AppKit
import OSLog
import Utilities
import Vision

nonisolated enum TextRecognizer {
    enum Outcome: Sendable, Equatable {
        case text(String)
        case code(String)
        case none
    }

    static func run(on image: CGImage) throws -> Outcome {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])

        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.automaticallyDetectsLanguage = true
        try handler.perform([textRequest])

        let lines = (textRequest.results ?? []).compactMap { observation -> RecognizedLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return RecognizedLine(text: candidate.string, x: box.minX, y: box.minY, width: box.width, height: box.height)
        }
        let text = ReadingOrder.text(from: lines)
        if !text.isEmpty { return .text(text) }

        let barcodeRequest = VNDetectBarcodesRequest()
        try handler.perform([barcodeRequest])
        if let payload = barcodeRequest.results?.lazy.compactMap(\.payloadStringValue).first(where: { !$0.isEmpty }) {
            return .code(payload)
        }
        return .none
    }
}

final class TextCaptureController {
    static let shared = TextCaptureController()

    /// keepLineBreaks false copies the text as one run, paragraphs apart; nil and true copy it line for line.
    func recognize(image: CGImage, keepLineBreaks: Bool? = nil) async {
        let outcome: TextRecognizer.Outcome
        do {
            outcome = try await Task.detached { try TextRecognizer.run(on: image) }.value
        } catch {
            Logger.pellicle.error("Text recognition failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn't read the text", symbol: "exclamationmark.triangle")
            return
        }
        switch outcome {
        case .text(let text):
            copy(keepLineBreaks == false ? ReadingOrder.withoutLineBreaks(text) : text)
            HUD.show("Copied text", symbol: "text.viewfinder")
        case .code(let payload):
            copy(payload)
            HUD.show("Copied QR code", symbol: "qrcode")
        case .none:
            HUD.show("No text found", symbol: "text.viewfinder")
        }
    }

    private func copy(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }
}
