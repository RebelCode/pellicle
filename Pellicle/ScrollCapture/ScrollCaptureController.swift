import AppKit

final class ScrollCaptureController {
    static let shared = ScrollCaptureController()

    func start() {
        HUD.show("Scrolling capture is coming soon", symbol: "scroll")
    }
}
