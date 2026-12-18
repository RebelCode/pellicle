import Annotation
import AppKit
import OSLog

final class AppCoordinator {
    static let shared = AppCoordinator()

    private let settings = SettingsStore.shared
    private var isCapturing = false
    private var lastActionUserInitiated = false

    func perform(_ action: AppAction, userInitiated: Bool) {
        lastActionUserInitiated = userInitiated
        switch action {
        case .captureArea:
            capture(userInitiated: userInitiated) { await self.captureArea() }
        case .captureWindow:
            capture(userInitiated: userInitiated) { await self.captureWindow() }
        case .captureFullscreen:
            capture(userInitiated: userInitiated) { try await CaptureService.shared.captureDisplay(Displays.screenUnderMouse()) }
        case .capturePreviousArea:
            guard let rect = settings.lastArea else {
                HUD.show("No previous area yet", symbol: "rectangle.dashed")
                return
            }
            capture(userInitiated: userInitiated) { try await CaptureService.shared.captureRect(rect) }
        case .captureScrolling:
            guard ensurePermission(userInitiated: userInitiated) else { return }
            ScrollCaptureController.shared.start(userInitiated: userInitiated)
        case .captureText:
            captureText(userInitiated: userInitiated)
        case .recordScreen, .recordGIF:
            let controller = RecordingController.shared
            guard controller.state != .idle || ensurePermission(userInitiated: userInitiated) else { return }
            if case .recordGIF = action {
                controller.toggle(gif: true, userInitiated: userInitiated)
            } else {
                controller.toggle(gif: false, userInitiated: userInitiated)
            }
        case .stopRecording:
            RecordingController.shared.stop()
        case .openHistory:
            activate(if: userInitiated)
            HistoryWindowController.show()
        case .openSettings:
            activate(if: userInitiated)
            SettingsWindowController.show()
        case .openFile(let url):
            openFile(url, userInitiated: userInitiated)
        case .annotate(let capture):
            activate(if: userInitiated)
            EditorWindowController.open(capture: capture, focus: userInitiated)
        case .pin(let capture):
            PinController.shared.pin(capture: capture)
        case .togglePins:
            PinController.shared.toggleHidden()
        case .closeAllPins:
            PinController.shared.closeAll()
        case .restoreQuickAccess:
            QuickAccessController.shared.restoreLast()
        case .editVideo(let url, let createdAt):
            activate(if: userInitiated)
            Task { await VideoEditorWindowController.open(url: url, createdAt: createdAt, focus: userInitiated) }
        }
    }

    /// Returns the capture with fileURL set when the save setting wrote it.
    @discardableResult
    func didCapture(_ capture: Capture, showQuickAccess: Bool = true) -> Capture {
        var capture = fresh(capture)
        let output = OutputService.shared
        if settings.playSound {
            output.playShutter()
        }
        if settings.afterCaptureSave {
            do {
                capture.fileURL = try output.save(capture)
            } catch {
                Logger.pellicle.error("Save failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
            }
        }
        if settings.afterCaptureCopy {
            output.copy(capture)
        }
        HistoryStore.shared.add(capture)
        if settings.afterCaptureShowQuickAccess {
            if showQuickAccess { QuickAccessController.shared.show(capture) }
        } else if settings.afterCaptureCopy {
            HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
        } else if capture.fileURL != nil {
            HUD.show("Saved", symbol: "checkmark.circle")
        }
        if settings.afterCaptureAnnotate && !capture.isVideo {
            perform(.annotate(capture), userInitiated: lastActionUserInitiated)
        }
        return capture
    }

    /// Marks a capture as just taken and, when the setting asks for it, renders the default preset into it.
    func fresh(_ capture: Capture) -> Capture {
        var capture = capture
        capture.isFresh = true
        if settings.beautifyAutoApplyOutside, let style = settings.autoBeautifyStyle(for: capture) {
            capture.applyStyle(style)
        }
        return capture
    }

    func ensurePermission(userInitiated: Bool) -> Bool {
        if Permissions.hasScreenRecording { return true }
        activate(if: userInitiated)
        PermissionWindowController.show()
        return false
    }

    func activate(if userInitiated: Bool) {
        if userInitiated {
            NSApp.activate()
        }
    }

    private func capture(userInitiated: Bool, _ body: @escaping () async throws -> Capture?) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                if let capture = try await body() {
                    didCapture(capture)
                }
            } catch {
                Logger.pellicle.error("Capture failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func captureArea() async -> Capture? {
        guard let selection = await selectWithFocus(.screenshot) else { return nil }
        do {
            if let windowID = selection.windowID {
                return try await CaptureService.shared.captureWindow(windowID)
            }
            settings.lastArea = selection.rect
            if let frozen = selection.frozenCapture { return frozen }
            return try await CaptureService.shared.captureRect(selection.rect)
        } catch {
            Logger.pellicle.error("Area capture failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    private func captureWindow() async -> Capture? {
        guard let selection = await selectWithFocus(.window), let windowID = selection.windowID else { return nil }
        do {
            return try await CaptureService.shared.captureWindow(windowID)
        } catch {
            Logger.pellicle.error("Window capture failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    private func captureText(userInitiated: Bool) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            guard let selection = await selectWithFocus(.text) else { return }
            do {
                let capture = if let frozen = selection.frozenCapture { frozen } else { try await CaptureService.shared.captureRect(selection.rect) }
                if let image = capture.image {
                    await TextCaptureController.shared.recognize(image: image)
                }
            } catch {
                Logger.pellicle.error("Text capture failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            }
        }
    }

    /// Activates Pellicle for the overlay only when a person triggered it.
    private func selectWithFocus(_ purpose: SelectionPurpose) async -> AreaSelection? {
        await AreaSelectionOverlay.select(purpose: purpose, activating: lastActionUserInitiated)
    }

    private func openFile(_ url: URL?, userInitiated: Bool) {
        guard let url else {
            guard userInitiated else { return }
            NSApp.activate()
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image, .movie, .pellicleDocument]
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let picked = panel.url else { return }
            openFile(picked, userInitiated: true)
            return
        }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if type?.conforms(to: .pellicleDocument) == true || url.pathExtension.lowercased() == PellicleDocumentPackage.fileExtension {
            activate(if: userInitiated)
            EditorWindowController.open(documentAt: url, focus: userInitiated)
            return
        }
        if type?.conforms(to: .movie) == true {
            perform(.editVideo(url, createdAt: Date()), userInitiated: userInitiated)
            return
        }
        guard type?.conforms(to: .image) == true, let capture = Capture(contentsOf: url) else {
            HUD.show("Couldn't open that image", symbol: "exclamationmark.triangle")
            return
        }
        perform(.annotate(capture), userInitiated: userInitiated)
    }
}
