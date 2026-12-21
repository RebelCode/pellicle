import AppKit
import OSLog
import Utilities

/// Stack of floating capture thumbnails in a screen corner. Oldest sits in the corner, newest furthest from it.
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
    /// Hidden for now with Show or Hide Thumbnails; the cards wait, their timers paused, until shown again.
    private(set) var isHidden = false

    var canRestore: Bool { !recentlyClosed.isEmpty }
    var count: Int { panels.count }

    /// The card showing this capture, if it's on screen.
    func cardView(for id: UUID) -> QuickAccessView? {
        panel(for: id)?.cardView
    }

    func show(_ capture: Capture, forceHover: Bool = false, previewProgress: Double? = nil) {
        if panels.isEmpty { screen = Self.screen(for: capture, preference: settings.quickAccessDisplay) }
        if isHidden { reveal() }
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
        panel.onSaveAll = { [weak self] in self?.saveAll() }
        panels.append(panel)
        panel.prepare(displayScale: screen?.backingScaleFactor ?? 2) { [weak self, weak panel] in
            guard let self, let panel, panels.contains(where: { $0 === panel }) else { return }
            evictOverflow(keeping: panel)
            layout(animated: true)
            panel.slideIn(from: settings.quickAccessCorner)
        }
    }

    /// Brings back several captures at once, such as a selection in History. Only the newest that fit are
    /// shown, oldest first so the newest lands on top; returns how many were shown.
    @discardableResult
    func show(newestFirst captures: [Capture]) -> Int {
        let shown = QuickAccessStack.restoreOrder(newestFirst: captures, limit: maxVisible)
        Task {
            for capture in shown {
                show(capture)
                // A beat between cards so each slides in on its own instead of the stack arriving as a block.
                try? await Task.sleep(for: .milliseconds(70))
            }
        }
        return shown.count
    }

    func closeAll() {
        if isHidden { isHidden = false }
        for panel in panels.reversed() {
            panel.dismiss(animated: !panel.isConcealed)
        }
    }

    /// Saves every card to the capture folder, then closes them. Cards still converting stay.
    func saveAll() {
        var saved: [URL] = []
        var failed = 0
        for panel in panels where !panel.isConverting {
            if let url = panel.saveForSaveAll() { saved.append(url) } else { failed += 1 }
        }
        if failed > 0 {
            HUD.show(failed == 1 ? "Couldn't save one capture" : "Couldn't save \(failed) captures", symbol: "exclamationmark.triangle")
        } else if let folder = saved.first?.deletingLastPathComponent().lastPathComponent {
            HUD.show(saved.count == 1 ? "Saved to \(folder)" : "Saved \(saved.count) captures to \(folder)", symbol: "checkmark.circle")
        } else {
            HUD.show("No thumbnails to save", symbol: "square.stack")
            return
        }
        if isHidden { isHidden = false }
        for panel in panels.reversed() where !panel.isConverting && panel.capture.fileURL != nil {
            panel.dismiss(animated: !panel.isConcealed)
        }
    }

    /// Hides the cards without closing them, or shows them again.
    func toggleHidden() {
        if isHidden {
            reveal()
        } else {
            guard !panels.isEmpty else {
                HUD.show("No thumbnails to hide", symbol: "square.stack")
                return
            }
            isHidden = true
            panels.forEach { $0.conceal() }
        }
    }

    private func reveal() {
        isHidden = false
        layout(animated: false)
        panels.forEach { $0.reveal() }
    }

    /// The screen the stack opens on for the display preference.
    static func screen(for capture: Capture, preference: QuickAccessDisplay) -> NSScreen {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return Displays.screenUnderMouse() }
        let pointer = screens.firstIndex(of: Displays.screenUnderMouse()) ?? 0
        let holder = capture.sourceRect
            .map { Displays.appKitRect(fromGlobal: $0) }
            .flatMap { area in Displays.screen(mostlyContaining: area).flatMap { $0.frame.intersects(area) ? $0 : nil } }
        let index = preference.resolve(
            displayIDs: screens.map { $0.persistentID ?? "\($0.displayID)" },
            pointerIndex: pointer, captureIndex: holder.flatMap { screens.firstIndex(of: $0) }
        )
        return screens[index]
    }

    /// Brings back the card closed most recently.
    func restoreLast() {
        guard let capture = recentlyClosed.popLast() else {
            if isHidden { return reveal() }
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
    func deliverRecordedGIF(_ capture: Capture, userInitiated: Bool) {
        if settings.afterCaptureShowQuickAccess {
            show(capture)
        } else {
            HUD.show("Converting to GIF…", symbol: "hourglass")
        }
        convertToGIF(capture, afterCaptureActions: true, userInitiated: userInitiated)
    }

    private func convertToGIF(_ capture: Capture, afterCaptureActions: Bool, userInitiated: Bool = false) {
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
                    result = AppCoordinator.shared.didCapture(result, showQuickAccess: false, userInitiated: userInitiated)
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
                    AppCoordinator.shared.didCapture(panel(for: id)?.capture ?? capture, showQuickAccess: false, userInitiated: userInitiated)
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
        QuickAccessStack.height(cardSizes: panels.map(\.cardSize), spacing: spacing)
    }

    private func layout(animated: Bool) {
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let origins = QuickAccessStack.origins(
            cardSizes: panels.map(\.cardSize), in: visible, corner: settings.quickAccessCorner, margin: margin, spacing: spacing
        )
        for (panel, origin) in zip(panels, origins) {
            // With two or more cards, the newest wears a dot so a fresh capture is easy to find in the stack.
            panel.setNewest(panels.count > 1 && panel === panels.last, animated: animated && panel.isVisible)
            let frame = panel.frame(forCardOrigin: origin)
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
