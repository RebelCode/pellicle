import AppKit
import OSLog
import Utilities

/// Stack of floating capture thumbnails in a screen corner. Oldest sits in the corner, newest on top.
final class QuickAccessController {
    static let shared = QuickAccessController()

    private let settings = SettingsStore.shared
    private var panels: [QuickAccessPanel] = []
    private var converting: [UUID: Task<Void, Never>] = [:]
    /// Conversions asked for from a card, which end with it; Record GIF's keeps going without one.
    private var cardConversions: Set<UUID> = []
    private var screen: NSScreen?
    /// Captures of cards that were closed, newest last, so the last one can be brought back.
    private(set) var recentlyClosed: [Capture] = []
    private let maxVisible = 5
    private let maxRecentlyClosed = 10
    private let margin = Design.Space.lg
    private let spacing = Design.Space.md

    var canRestore: Bool { !recentlyClosed.isEmpty }

    func show(_ capture: Capture, forceHover: Bool = false, previewProgress: Double? = nil) {
        if panels.isEmpty { screen = Displays.screenUnderMouse() }
        recentlyClosed.removeAll { $0.id == capture.id }
        let panel = QuickAccessPanel(capture: capture, size: settings.quickAccessSize, forceHover: forceHover, previewProgress: previewProgress)
        panel.onDismiss = { [weak self, weak panel] restorable in
            guard let self, let panel else { return }
            panels.removeAll { $0 === panel }
            if cardConversions.contains(panel.capture.id) { converting[panel.capture.id]?.cancel() }
            if restorable { remember(panel.capture) }
            layout(animated: true)
        }
        panel.onConvertToGIF = { [weak self, weak panel] in
            guard let self, let panel else { return }
            convertToGIF(panel.capture, afterCaptureActions: false)
        }
        panel.onCancelConversion = { [weak self, weak panel] in
            guard let self, let panel else { return }
            converting[panel.capture.id]?.cancel()
        }
        panel.onCloseAll = { [weak self] in self?.closeAll() }
        panels.append(panel)
        panel.prepare(displayScale: screen?.backingScaleFactor ?? 2) { [weak self, weak panel] in
            guard let self, let panel, panels.contains(where: { $0 === panel }) else { return }
            evictOverflow(keeping: panel)
            layout(animated: true)
            panel.slideIn(from: settings.quickAccessCorner)
        }
    }

    func closeAll() {
        for panel in panels.reversed() {
            panel.dismiss(animated: true)
        }
    }

    /// Brings back the card closed most recently.
    func restoreLast() {
        guard let capture = recentlyClosed.popLast() else {
            HUD.show("No closed thumbnails", symbol: "square.stack")
            return
        }
        show(capture)
    }

    /// A closed card brought back after its capture was annotated shows, copies and drags the annotated image.
    func updateClosedCard(_ id: UUID, image: CGImage, scale: CGFloat) {
        for index in recentlyClosed.indices where recentlyClosed[index].id == id {
            recentlyClosed[index].kind = .image(image, scale: scale)
            recentlyClosed[index].fileURL = nil
        }
    }

    private func remember(_ capture: Capture) {
        recentlyClosed.removeAll { $0.id == capture.id }
        recentlyClosed.append(capture)
        if recentlyClosed.count > maxRecentlyClosed {
            recentlyClosed.removeFirst(recentlyClosed.count - maxRecentlyClosed)
        }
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
        guard case .video(let video, nil) = capture.kind, converting[capture.id] == nil else { return }
        let id = capture.id
        if !afterCaptureActions { cardConversions.insert(id) }
        panel(for: id)?.showProgress(0)
        let target = video.deletingPathExtension().appendingPathExtension("gif")
        let fps = settings.gifFPS
        let maxWidth = settings.gifMaxWidth
        converting[id] = Task {
            do {
                try await GIFConverter.convert(video: video, to: target, fps: fps, maxWidth: maxWidth) { value in
                    Task { @MainActor in
                        let controller = QuickAccessController.shared
                        guard controller.converting[id]?.isCancelled == false else { return }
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
                converting[id] = nil
                cardConversions.remove(id)
                panel(for: id)?.conversionFinished(result)
            } catch {
                if !(error is CancellationError) {
                    Logger.pellicle.error("GIF conversion failed: \(error.localizedDescription, privacy: .public)")
                    HUD.show("Couldn't convert to GIF", symbol: "exclamationmark.triangle")
                }
                converting[id] = nil
                cardConversions.remove(id)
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
            remember(oldest.capture)
            oldest.dismiss(animated: true, notify: false)
        }
    }

    private func stackHeight() -> CGFloat {
        panels.reduce(0) { $0 + $1.cardSize.height + spacing }
    }

    private func layout(animated: Bool) {
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var y = visible.minY + margin
        for panel in panels {
            let cardX = settings.quickAccessCorner == .bottomLeft ? visible.minX + margin : visible.maxX - margin - panel.cardSize.width
            let frame = panel.frame(forCardOrigin: NSPoint(x: cardX, y: y))
            y += panel.cardSize.height + spacing
            panel.restingFrame = frame
            if panel.isSwiping || panel.frame == frame { continue }
            if panel.isVisible && animated && !reduceMotion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.34
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                    panel.animator().setFrame(frame, display: true)
                }
            } else {
                panel.setFrame(frame, display: panel.isVisible)
            }
        }
    }

    #if DEBUG
    var debugPanels: [QuickAccessPanel] { panels }
    var debugConversionCount: Int { converting.count }
    #endif
}
