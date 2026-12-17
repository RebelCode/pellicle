import CoreGraphics

final class TextCaptureController {
    static let shared = TextCaptureController()

    func recognize(image: CGImage) async {
        HUD.show("Text capture is coming soon", symbol: "text.viewfinder")
    }
}
