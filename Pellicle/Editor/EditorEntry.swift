import AppKit

final class EditorWindowController: NSWindowController {
    static func open(capture: Capture) {
        HUD.show("Annotation is coming soon", symbol: "pencil.tip.crop.circle")
    }
}
