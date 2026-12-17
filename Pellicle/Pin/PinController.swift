import AppKit

final class PinController {
    static let shared = PinController()

    func pin(capture: Capture) {
        HUD.show("Pinning is coming soon", symbol: "pin")
    }
}
