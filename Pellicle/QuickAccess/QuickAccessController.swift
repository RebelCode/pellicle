import AppKit

/// Stack of floating capture thumbnails in a screen corner. Oldest sits in the corner, newest on top.
final class QuickAccessController {
    static let shared = QuickAccessController()

    private let settings = SettingsStore.shared
    private var panels: [QuickAccessPanel] = []
    private var screen: NSScreen?
    private let maxVisible = 5
    private let margin: CGFloat = 16
    private let spacing: CGFloat = 12

    func show(_ capture: Capture, forceHover: Bool = false, convertToGIF: Bool = false, previewProgress: Double? = nil) {
        if panels.isEmpty { screen = Displays.screenUnderMouse() }
        let panel = QuickAccessPanel(capture: capture, forceHover: forceHover, convertToGIF: convertToGIF, previewProgress: previewProgress)
        panel.onDismiss = { [weak self, weak panel] in
            guard let self, let panel else { return }
            panels.removeAll { $0 === panel }
            layout(animated: true)
        }
        panels.append(panel)
        while panels.count > maxVisible || stackHeight() > (screen?.visibleFrame.height ?? .infinity) - margin * 2, panels.count > 1 {
            let oldest = panels.removeFirst()
            oldest.dismiss(animated: true, notify: false)
        }
        layout(animated: true)
        panel.slideIn(from: settings.quickAccessCorner)
    }

    private func stackHeight() -> CGFloat {
        panels.reduce(0) { $0 + $1.cardSize.height + spacing }
    }

    private func layout(animated: Bool) {
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        var y = visible.minY + margin
        for panel in panels {
            let cardX = settings.quickAccessCorner == .bottomLeft ? visible.minX + margin : visible.maxX - margin - panel.cardSize.width
            let frame = panel.frame(forCardOrigin: NSPoint(x: cardX, y: y))
            y += panel.cardSize.height + spacing
            if panel.isVisible && animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(frame, display: true)
                }
            } else {
                panel.setFrame(frame, display: false)
            }
        }
    }
}
