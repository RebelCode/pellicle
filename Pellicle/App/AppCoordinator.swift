import Annotation
import AppKit
import Naming
import OSLog
import Utilities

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
        case .captureAreaThen(let after):
            capture(userInitiated: userInitiated, then: after) { await self.captureArea() }
        case .captureWindow:
            capture(userInitiated: userInitiated) { await self.captureWindow() }
        case .captureFullscreen:
            capture(userInitiated: userInitiated) { Shot(capture: try await CaptureService.shared.captureDisplay(Displays.screenUnderMouse())) }
        case .capturePreviousArea:
            guard let rect = settings.lastArea else {
                HUD.show("No previous area yet", symbol: "rectangle.dashed")
                return
            }
            capture(userInitiated: userInitiated) { Shot(capture: try await CaptureService.shared.captureRect(rect)) }
        case .captureScrolling:
            guard ensurePermission(userInitiated: userInitiated) else { return }
            ScrollCaptureController.shared.start(userInitiated: userInitiated)
        case .captureText:
            captureText(userInitiated: userInitiated, lineBreaks: .keep)
        case .captureTextWithoutLineBreaks:
            captureText(userInitiated: userInitiated, lineBreaks: .join)
        case .allInOne:
            allInOne(userInitiated: userInitiated)
        case .selfTimer(let seconds):
            selfTimer(seconds: seconds ?? settings.selfTimerSeconds, userInitiated: userInitiated)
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
        case .togglePauseRecording:
            RecordingController.shared.togglePause()
        case .toggleCameraFullFrame:
            RecordingController.shared.toggleCameraFullFrame()
        case .openHistory:
            activate(if: userInitiated)
            HistoryWindowController.show()
        case .openSettings:
            activate(if: userInitiated)
            SettingsWindowController.show()
        case .openFile(let url):
            openFile(url, userInitiated: userInitiated)
        case .openClipboard:
            switch ClipboardImage.read() {
            case .file(let url): openFile(url, userInitiated: userInitiated)
            case .image(let capture): perform(.annotate(capture), userInitiated: userInitiated)
            case nil: HUD.show("No image on the clipboard", symbol: "doc.on.clipboard")
            }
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
        case .toggleQuickAccess:
            QuickAccessController.shared.toggleHidden()
        case .saveAllQuickAccess:
            QuickAccessController.shared.saveAll()
        case .closeAllQuickAccess:
            QuickAccessController.shared.closeAll()
        case .editVideo(let url, let createdAt):
            activate(if: userInitiated)
            Task { await VideoEditorWindowController.open(url: url, createdAt: createdAt, focus: userInitiated) }
        }
    }

    /// The after-capture settings, without the name prompt; returns the capture with fileURL set when it was saved.
    @discardableResult
    func didCapture(_ capture: Capture, showQuickAccess: Bool = true) -> Capture {
        let capture = fresh(capture)
        if settings.playSound { OutputService.shared.playShutter() }
        return finish(capture, plan: plan(for: capture, override: nil), name: nil, showQuickAccess: showQuickAccess)
    }

    /// Runs the after-capture actions, or only `override`, asking for a file name first when that's turned on.
    func deliver(_ capture: Capture, then override: AfterCaptureAction? = nil) async {
        let capture = fresh(capture)
        if settings.playSound { OutputService.shared.playShutter() }
        var plan = plan(for: capture, override: override)
        var name: String?
        if plan.save, settings.askForName, lastActionUserInitiated {
            let output = OutputService.shared
            let base = output.baseName(for: capture)
            let fileExtension = output.fileExtension(for: capture)
            let screen = capture.sourceRect.flatMap { Displays.screen(mostlyContaining: Displays.appKitRect(fromGlobal: $0)) } ?? Displays.screenUnderMouse()
            if let typed = await NamePromptPanel.ask(defaultName: base, fileExtension: fileExtension, thumbnail: capture.image, on: screen) {
                name = FilenameTemplate.typedName(typed, fileExtension: fileExtension, fallback: base)
            } else {
                plan.save = false
            }
        }
        finish(capture, plan: plan, name: name, showQuickAccess: true)
    }

    private func plan(for capture: Capture, override: AfterCaptureAction?) -> AfterCapturePlan {
        AfterCapturePlan(
            showQuickAccess: settings.afterCaptureShowQuickAccess, copy: settings.afterCaptureCopy,
            save: settings.afterCaptureSave, annotate: settings.afterCaptureAnnotate,
            override: override, isVideo: capture.isVideo
        )
    }

    @discardableResult
    private func finish(_ capture: Capture, plan: AfterCapturePlan, name: String?, showQuickAccess: Bool) -> Capture {
        var capture = capture
        let output = OutputService.shared
        if plan.save {
            do {
                capture.fileURL = try output.save(capture, name: name)
            } catch {
                Logger.pellicle.error("Save failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
            }
        }
        if plan.copy {
            output.copy(capture)
        }
        HistoryStore.shared.add(capture)
        if plan.showQuickAccess {
            if showQuickAccess { QuickAccessController.shared.show(capture) }
        } else if plan.copy {
            HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
        } else if let url = capture.fileURL {
            HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
        }
        if plan.annotate {
            perform(.annotate(capture), userInitiated: lastActionUserInitiated)
        }
        if plan.pin {
            perform(.pin(capture), userInitiated: false)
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

    /// A finished still, and whether Control was held to copy it instead.
    private struct Shot {
        var capture: Capture
        var copy = false
    }

    private func capture(userInitiated: Bool, then override: AfterCaptureAction? = nil, _ body: @escaping () async throws -> Shot?) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            let shot: Shot?
            do {
                shot = try await body()
            } catch {
                Logger.pellicle.error("Capture failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Capture failed", symbol: "exclamationmark.triangle")
                shot = nil
            }
            isCapturing = false
            if let shot { await deliver(shot.capture, then: shot.copy ? .copy : override) }
        }
    }

    private func captureArea() async -> Shot? {
        guard let selection = await selectWithFocus(.screenshot) else { return nil }
        if selection.windowID == nil { settings.lastArea = selection.rect }
        return await still(selection)
    }

    private func captureWindow() async -> Shot? {
        guard let selection = await selectWithFocus(.window), selection.windowID != nil else { return nil }
        return await still(selection)
    }

    /// The clicked window, the frozen cut-out, or the area taken live.
    private func still(_ selection: AreaSelection) async -> Shot? {
        do {
            let capture: Capture
            if let windowID = selection.windowID {
                capture = try await CaptureService.shared.captureWindow(windowID)
            } else if let frozen = selection.frozenCapture {
                capture = frozen
            } else {
                capture = try await CaptureService.shared.captureRect(selection.rect)
            }
            return Shot(capture: capture, copy: selection.copy)
        } catch {
            Logger.pellicle.error("Capture failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    /// Waits out the self-timer over the selection, then takes it live, so whatever was opened meanwhile is in the shot.
    private func timed(_ selection: AreaSelection, seconds: Int) async -> Shot? {
        guard await SelfTimerCountdown.run(around: selection.rect, seconds: seconds) else { return nil }
        var live = selection
        live.frozenCapture = nil
        return await still(live)
    }

    private func selfTimer(seconds: Int, userInitiated: Bool) {
        capture(userInitiated: userInitiated) {
            guard let selection = await self.selectWithFocus(.selfTimer) else { return nil }
            return await self.timed(selection, seconds: seconds)
        }
    }

    private func allInOne(userInitiated: Bool) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            let selection = await AreaSelectionOverlay.selectAllInOne(activating: lastActionUserInitiated)
            guard let selection, let mode = selection.mode else {
                isCapturing = false
                return
            }
            if mode.usesArea, selection.windowID == nil { settings.lastArea = selection.rect }
            switch mode {
            case .area, .window, .fullscreen:
                let shot = selection.timer > 0 ? await timed(selection, seconds: selection.timer) : await still(selection)
                isCapturing = false
                if let shot { await deliver(shot.capture, then: shot.copy ? .copy : nil) }
            case .text:
                var source = selection
                if selection.timer > 0 { source.frozenCapture = nil }
                if await SelfTimerCountdown.run(around: selection.rect, seconds: selection.timer) {
                    await recognizeText(in: source)
                }
                isCapturing = false
            case .scrolling:
                isCapturing = false
                ScrollCaptureController.shared.start(userInitiated: lastActionUserInitiated, area: selection.rect, screen: selection.screen)
            case .video, .gif:
                isCapturing = false
                RecordingController.shared.start(gif: mode == .gif, userInitiated: lastActionUserInitiated, area: selection.rect)
            }
        }
    }

    private func captureText(userInitiated: Bool, lineBreaks: ReadingOrder.LineBreaks) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            guard let selection = await selectWithFocus(.text) else { return }
            await recognizeText(in: selection, lineBreaks: lineBreaks)
        }
    }

    private func recognizeText(in selection: AreaSelection, lineBreaks: ReadingOrder.LineBreaks = .keep) async {
        do {
            let capture = if let frozen = selection.frozenCapture { frozen } else { try await CaptureService.shared.captureRect(selection.rect) }
            if let image = capture.image {
                await TextCaptureController.shared.recognize(image: image, lineBreaks: lineBreaks, announce: true)
            }
        } catch {
            Logger.pellicle.error("Text capture failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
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
