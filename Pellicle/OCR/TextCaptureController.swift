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

    static func run(on image: CGImage, lineBreaks: ReadingOrder.LineBreaks = .keep) throws -> Outcome {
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
        let text = ReadingOrder.text(from: lines, lineBreaks: lineBreaks)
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

    /// Where recognised text goes; self-tests swap in a private pasteboard.
    var pasteboard = NSPasteboard.general
    /// Opens a link from the confirmation; self-tests record it instead.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// Reads the text in the image and copies it. announce plays the text capture sound, for captures from the screen.
    func recognize(image: CGImage, lineBreaks: ReadingOrder.LineBreaks = .keep, announce: Bool = false) async {
        let outcome: TextRecognizer.Outcome
        do {
            outcome = try await Task.detached { try TextRecognizer.run(on: image, lineBreaks: lineBreaks) }.value
        } catch {
            Logger.pellicle.error("Text recognition failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn't read the text", symbol: "exclamationmark.triangle")
            return
        }
        deliver(outcome, announce: announce)
    }

    func deliver(_ outcome: TextRecognizer.Outcome, announce: Bool) {
        let detectsLinks = SettingsStore.shared.textCaptureDetectsLinks
        switch outcome {
        case .text(let text):
            if announce { OutputService.shared.playTextCapture() }
            let links = detectsLinks ? TextLinks.find(in: text) : []
            copy(text, links: links)
            if let link = detectsLinks ? TextLinks.soleLink(in: text) : nil {
                HUD.show("Copied link", symbol: "link", action: open(link))
            } else if links.isEmpty {
                HUD.show("Copied text", symbol: "text.viewfinder")
            } else {
                HUD.show(links.count == 1 ? "Copied text with a link" : "Copied text with \(links.count) links", symbol: "text.viewfinder")
            }
        case .code(let payload):
            if announce { OutputService.shared.playTextCapture() }
            let link = detectsLinks ? TextLinks.soleLink(in: payload) : nil
            copy(payload, links: link.map { [TextLinks.Link(range: NSRange(location: 0, length: (payload as NSString).length), url: $0)] } ?? [])
            HUD.show(link == nil ? "Copied QR code" : "Copied link from QR code", symbol: "qrcode", action: link.map(open))
        case .none:
            HUD.show("No text found", symbol: "text.viewfinder")
        }
    }

    private func open(_ url: URL) -> HUD.Action {
        HUD.Action(title: url.scheme == "mailto" ? "Write" : "Open") { [weak self] in self?.openURL(url) }
    }

    /// Plain text for every app, plus rich text with live links when the text has any, and the URL itself when the
    /// text is nothing but one link.
    private func copy(_ string: String, links: [TextLinks.Link]) {
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        guard !links.isEmpty else { return }
        let attributed = TextLinks.attributed(string, links: links)
        if let rtf = try? attributed.data(from: NSRange(location: 0, length: attributed.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pasteboard.setData(rtf, forType: .rtf)
        }
        if links.count == 1, let link = links.first, link.range.length == (string.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).length {
            pasteboard.setString(link.url.absoluteString, forType: .URL)
        }
    }
}
