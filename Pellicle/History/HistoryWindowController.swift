import AppKit

final class HistoryWindowController: NSWindowController {
    static func show() {
        HUD.show("History is coming soon", symbol: "clock.arrow.circlepath")
    }
}
