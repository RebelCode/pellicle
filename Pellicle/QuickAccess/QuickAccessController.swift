import AppKit
import OSLog

/// Stack of floating capture thumbnails in a screen corner. Oldest sits in the corner, newest on top.
final class QuickAccessController {
    static let shared = QuickAccessController()

    private let settings = SettingsStore.shared
    private var panels: [QuickAccessPanel] = []
    private var converting: Set<UUID> = []
    private var screen: NSScreen?
    private let maxVisible = 5
    private let margin: CGFloat = 16
    private let spacing: CGFloat = 12

    func show(_ capture: Capture, forceHover: Bool = false, previewProgress: Double? = nil) {
        if panels.isEmpty { screen = Displays.screenUnderMouse() }
        let panel = QuickAccessPanel(capture: capture, forceHover: forceHover, previewProgress: previewProgress)
        panel.onDismiss = { [weak self, weak panel] in
            guard let self, let panel else { return }
            panels.removeAll { $0 === panel }
            layout(animated: true)
        }
        panel.onConvertToGIF = { [weak self, weak panel] in
            guard let self, let panel else { return }
            convertToGIF(panel.capture, afterCaptureActions: false)
        }
        panels.append(panel)
        evictOverflow(keeping: panel)
        layout(animated: true)
        panel.slideIn(from: settings.quickAccessCorner)
    }

    /// Record GIF: converts the recording, then applies the after-capture settings to the GIF. With the overlay
    /// on, the card shows progress and stays until the conversion ends; the result never depends on the card.
    func deliverRecordedGIF(_ capture: Capture) {
        if settings.afterCaptureShowQuickAccess {
            show(capture)
        } else {
            HUD.show("Converting to GIF…", symbol: "hourglass")
        }
        convertToGIF(capture, afterCaptureActions: true)
    }

    private func convertToGIF(_ capture: Capture, afterCaptureActions: Bool) {
        guard case .video(let video, nil) = capture.kind, !converting.contains(capture.id) else { return }
        let id = capture.id
        converting.insert(id)
        panel(for: id)?.showProgress(0)
        let target = video.deletingPathExtension().appendingPathExtension("gif")
        let fps = settings.gifFPS
        let maxWidth = settings.gifMaxWidth
        Task {
            do {
                try await GIFConverter.convert(video: video, to: target, fps: fps, maxWidth: maxWidth) { value in
                    Task { @MainActor in
                        let controller = QuickAccessController.shared
                        guard controller.converting.contains(id) else { return }
                        controller.panel(for: id)?.showProgress(value)
                    }
                }
                var result = panel(for: id)?.capture ?? capture
                result.kind = .video(video, gifURL: target)
                result.fileURL = nil
                if afterCaptureActions {
                    result = AppCoordinator.shared.didCapture(result, showQuickAccess: false)
                } else {
                    HUD.show("GIF ready", symbol: "checkmark.circle")
                }
                converting.remove(id)
                panel(for: id)?.conversionFinished(result)
            } catch {
                Logger.pellicle.error("GIF conversion failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't convert to GIF", symbol: "exclamationmark.triangle")
                converting.remove(id)
                panel(for: id)?.conversionFailed()
                if afterCaptureActions {
                    AppCoordinator.shared.didCapture(panel(for: id)?.capture ?? capture, showQuickAccess: false)
                }
            }
        }
    }

    private func panel(for id: UUID) -> QuickAccessPanel? {
        panels.first { $0.capture.id == id }
    }

    /// Drops the oldest cards that don't fit, never the new one and never one that is converting.
    private func evictOverflow(keeping newest: QuickAccessPanel) {
        let limit = (screen?.visibleFrame.height ?? .infinity) - margin * 2
        while panels.count > maxVisible || stackHeight() > limit {
            guard let oldest = panels.first(where: { $0 !== newest && !$0.isConverting }) else { break }
            panels.removeAll { $0 === oldest }
            oldest.dismiss(animated: true, notify: false)
        }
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
