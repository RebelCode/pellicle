import Annotation
import AppKit
import Imaging
import Naming
import OSLog
import Utilities

final class AppCoordinator {
    static let shared = AppCoordinator()

    private let settings = SettingsStore.shared
    private var isCapturing = false
    private var lastActionUserInitiated = false

    /// `showsCursor` overrides the pointer setting for this one capture, as a pellicle:// link's cursor parameter does.
    func perform(_ action: AppAction, userInitiated: Bool, showsCursor: Bool? = nil) {
        lastActionUserInitiated = userInitiated
        let pointer = showsCursor ?? settings.captureCursor
        switch action {
        case .captureArea:
            capture(userInitiated: userInitiated) { await self.captureArea(pointer: pointer) }
        case .captureAreaThen(let after):
            capture(userInitiated: userInitiated, then: after) { await self.captureArea(pointer: pointer) }
        case .captureWindow:
            capture(userInitiated: userInitiated) { await self.captureWindow() }
        case .captureFullscreen:
            capture(userInitiated: userInitiated) {
                let screen = Displays.screenUnderMouse()
                let shown = self.pointer(pointer)
                let capture = try await CaptureService.shared.captureDisplay(screen).drawingPointer(shown)
                return Shot(capture: CaptureService.shared.croppingNotch(capture, on: screen))
            }
        case .capturePreviousArea:
            guard let rect = settings.lastArea else {
                HUD.show("No previous area yet", symbol: "rectangle.dashed")
                return
            }
            capture(userInitiated: userInitiated) {
                let shown = self.pointer(pointer)
                return Shot(capture: try await CaptureService.shared.captureRect(rect).drawingPointer(shown))
            }
        case .captureScrolling:
            guard ensurePermission(userInitiated: userInitiated) else { return }
            ScrollCaptureController.shared.start(userInitiated: userInitiated)
        case .captureText:
            captureText(userInitiated: userInitiated, lineBreaks: .keep)
        case .captureTextWithoutLineBreaks:
            captureText(userInitiated: userInitiated, lineBreaks: .join)
        case .allInOne:
            allInOne(userInitiated: userInitiated, pointer: pointer)
        case .selfTimer(let seconds):
            selfTimer(seconds: seconds ?? settings.selfTimerSeconds, userInitiated: userInitiated, pointer: pointer)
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
        case .automated(let request):
            automated(request, userInitiated: userInitiated)
        }
    }

    private func automated(_ request: AutomatedCapture, userInitiated: Bool) {
        let then = request.then
        let service = CaptureService.shared
        let pointer = request.cursor ?? settings.captureCursor
        switch request.kind {
        case .area:
            if let area = request.area {
                capture(userInitiated: userInitiated, then: then) { Shot(capture: try await service.captureRect(area).drawingPointer(self.pointer(pointer))) }
            } else {
                capture(userInitiated: userInitiated, then: then) { await self.captureArea(pointer: pointer) }
            }
        case .window:
            capture(userInitiated: userInitiated, then: then) { await self.captureWindow() }
        case .fullscreen:
            let screen = request.screen ?? Displays.screenUnderMouse()
            capture(userInitiated: userInitiated, then: then) {
                let capture = try await service.captureDisplay(screen).drawingPointer(self.pointer(pointer))
                return Shot(capture: service.croppingNotch(capture, on: screen))
            }
        case .previousArea:
            guard let rect = settings.lastArea else {
                HUD.show("No previous area yet", symbol: "rectangle.dashed")
                return
            }
            capture(userInitiated: userInitiated, then: then) { Shot(capture: try await service.captureRect(rect).drawingPointer(self.pointer(pointer))) }
        case .selfTimer(let seconds):
            let seconds = seconds ?? settings.selfTimerSeconds
            guard let area = request.area else { return selfTimer(seconds: seconds, userInitiated: userInitiated, pointer: pointer, then: then) }
            capture(userInitiated: userInitiated, then: then) {
                guard await SelfTimerCountdown.run(around: area, seconds: seconds) else { return nil }
                return Shot(capture: try await service.captureRect(area).drawingPointer(self.pointer(pointer)))
            }
        case .allInOne:
            allInOne(userInitiated: userInitiated, pointer: pointer, area: request.area)
        case .text(let lineBreaks):
            captureText(userInitiated: userInitiated, lineBreaks: lineBreaks, area: request.area)
        case .scrolling(let start, let autoScroll):
            guard ensurePermission(userInitiated: userInitiated) else { return }
            ScrollCaptureController.shared.start(
                userInitiated: userInitiated, area: request.area, screen: request.screen, autoStart: start, autoScroll: autoScroll
            )
        case .recording(let gif):
            guard let area = request.area else { return perform(gif ? .recordGIF : .recordScreen, userInitiated: userInitiated) }
            let controller = RecordingController.shared
            guard controller.state == .idle, ensurePermission(userInitiated: userInitiated) else { return }
            controller.start(gif: gif, userInitiated: userInitiated, area: area)
        }
    }

    /// The after-capture settings, without the name prompt; returns the capture with fileURL set when it was saved.
    /// `userInitiated` is where this capture started, carried with it rather than read from the latest action, so
    /// a link firing while it was under way can't change it; unknown counts as started by a link.
    @discardableResult
    func didCapture(_ capture: Capture, showQuickAccess: Bool = true, userInitiated: Bool = false) -> Capture {
        let capture = fresh(capture)
        if settings.playSound { OutputService.shared.playShutter() }
        return finish(capture, plan: plan(for: capture, override: nil), name: nil, showQuickAccess: showQuickAccess, userInitiated: userInitiated)
    }

    /// Runs the after-capture actions, or only `override`, asking for a file name first when that's turned on.
    /// `userInitiated` travels with the capture as in `didCapture`.
    func deliver(_ capture: Capture, then override: AfterCaptureAction? = nil, userInitiated: Bool = false) async {
        let capture = fresh(capture)
        if settings.playSound { OutputService.shared.playShutter() }
        var plan = plan(for: capture, override: override)
        var name: String?
        if plan.save, settings.askForName, userInitiated {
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
        finish(capture, plan: plan, name: name, showQuickAccess: true, userInitiated: userInitiated)
    }

    private func plan(for capture: Capture, override: AfterCaptureAction?) -> AfterCapturePlan {
        AfterCapturePlan(screenshot: settings.screenshotChoices, recording: settings.recordingChoices, override: override, isVideo: capture.isVideo)
    }

    @discardableResult
    private func finish(_ capture: Capture, plan: AfterCapturePlan, name: String?, showQuickAccess: Bool, userInitiated: Bool) -> Capture {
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
        if plan.upload {
            if userInitiated {
                UploadController.shared.upload(capture)
            } else {
                UploadController.shared.confirm(name: capture.fileURL?.lastPathComponent ?? "the capture") { UploadController.shared.upload(capture) }
            }
        }
        return capture
    }

    /// Marks a capture as just taken, redraws it in sRGB when that's on, and, when the setting asks for it,
    /// renders the default preset into it.
    func fresh(_ capture: Capture) -> Capture {
        var capture = capture
        capture.isFresh = true
        if settings.convertToSRGB, case .image(let image, let scale) = capture.kind, capture.unstyled == nil {
            capture.kind = .image(ImageEncoder.convertedToSRGB(image), scale: scale)
        }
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
            if let shot { await deliver(shot.capture, then: shot.copy ? .copy : override, userInitiated: userInitiated) }
        }
    }

    /// The pointer is taken before the overlay opens, so the shot shows it where it was, not the crosshair.
    private func captureArea(pointer: Bool) async -> Shot? {
        let shown = self.pointer(pointer)
        guard let selection = await selectWithFocus(.screenshot) else { return nil }
        if selection.windowID == nil { settings.lastArea = selection.rect }
        return await still(selection, pointer: shown)
    }

    private func pointer(_ wanted: Bool) -> CursorSnapshot? {
        wanted ? CursorSnapshot.current() : nil
    }

    private func captureWindow() async -> Shot? {
        guard let selection = await selectWithFocus(.window), selection.windowID != nil else { return nil }
        return await still(selection)
    }

    /// The clicked window, the frozen cut-out, or the area taken live. A menu or popover was captured as the
    /// overlay opened; a window that has closed since is cut from the frozen frame instead.
    private func still(_ selection: AreaSelection, pointer: CursorSnapshot? = nil) async -> Shot? {
        do {
            var capture: Capture
            if let windowID = selection.windowID {
                if let ready = selection.windowCapture {
                    capture = ready
                } else {
                    do {
                        capture = try await CaptureService.shared.captureWindow(windowID)
                    } catch CaptureError.windowNotFound where selection.frozenCapture != nil {
                        capture = selection.frozenCapture!
                        capture.isWindow = true
                    }
                }
            } else if let frozen = selection.frozenCapture {
                capture = frozen
            } else {
                capture = try await CaptureService.shared.captureRect(selection.rect)
            }
            capture = capture.drawingPointer(pointer)
            capture.skipsAutoStyle = selection.skipsPreset
            return Shot(capture: capture, copy: selection.copy)
        } catch {
            Logger.pellicle.error("Capture failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    /// Waits out the self-timer over the selection, then takes it live, so whatever was opened meanwhile is in the shot,
    /// with the pointer where it is when the timer runs out.
    private func timed(_ selection: AreaSelection, seconds: Int, pointer: Bool) async -> Shot? {
        guard await SelfTimerCountdown.run(around: selection.rect, seconds: seconds) else { return nil }
        var live = selection
        live.frozenCapture = nil
        live.windowCapture = nil
        return await still(live, pointer: self.pointer(pointer))
    }

    private func selfTimer(seconds: Int, userInitiated: Bool, pointer: Bool, then override: AfterCaptureAction? = nil) {
        capture(userInitiated: userInitiated, then: override) {
            guard let selection = await self.selectWithFocus(.selfTimer) else { return nil }
            return await self.timed(selection, seconds: seconds, pointer: pointer)
        }
    }

    private func allInOne(userInitiated: Bool, pointer: Bool, area: CGRect? = nil) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            let shown = self.pointer(pointer)
            let selection = await AreaSelectionOverlay.selectAllInOne(activating: lastActionUserInitiated, area: area)
            guard let selection, let mode = selection.mode else {
                isCapturing = false
                return
            }
            if mode.usesArea, selection.windowID == nil { settings.lastArea = selection.rect }
            switch mode {
            case .area, .window, .fullscreen:
                var shot = selection.timer > 0 ? await timed(selection, seconds: selection.timer, pointer: pointer) : await still(selection, pointer: shown)
                if mode == .fullscreen, let full = shot?.capture { shot?.capture = CaptureService.shared.croppingNotch(full, on: selection.screen) }
                isCapturing = false
                if let shot { await deliver(shot.capture, then: shot.copy ? .copy : nil, userInitiated: userInitiated) }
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

    /// With an area, reads it straight away; without one, opens the overlay to pick it.
    private func captureText(userInitiated: Bool, lineBreaks: ReadingOrder.LineBreaks, area: CGRect? = nil) {
        guard !isCapturing, ensurePermission(userInitiated: userInitiated) else { return }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            if let area {
                return await recognizeText(in: area, frozen: nil, lineBreaks: lineBreaks)
            }
            guard let selection = await selectWithFocus(.text) else { return }
            await recognizeText(in: selection, lineBreaks: lineBreaks)
        }
    }

    private func recognizeText(in selection: AreaSelection, lineBreaks: ReadingOrder.LineBreaks = .keep) async {
        await recognizeText(in: selection.rect, frozen: selection.frozenCapture, lineBreaks: lineBreaks)
    }

    private func recognizeText(in rect: CGRect, frozen: Capture?, lineBreaks: ReadingOrder.LineBreaks) async {
        do {
            let capture = if let frozen { frozen } else { try await CaptureService.shared.captureRect(rect) }
            if let image = capture.image {
                await TextCaptureController.shared.recognize(image: image, lineBreaks: lineBreaks, announce: true)
            }
        } catch {
            Logger.pellicle.error("Text capture failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Capture failed", symbol: "exclamationmark.triangle")
        }
    }

    #if DEBUG
    /// What a confirmed selection turns into, for the self-tests.
    func debugStill(_ selection: AreaSelection, pointer: CursorSnapshot? = nil) async -> Capture? {
        await still(selection, pointer: pointer)?.capture
    }
    #endif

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
            Task { await HistoryStore.shared.addOpened(Capture(kind: .video(url, gifURL: nil), fileURL: url), from: url) }
            perform(.editVideo(url, createdAt: Date()), userInitiated: userInitiated)
            return
        }
        guard type?.conforms(to: .image) == true, let opened = Capture(contentsOf: url) else {
            HUD.show("Couldn't open that image", symbol: "exclamationmark.triangle")
            return
        }
        Task {
            // The editor opens on History's entry for the file, so its annotations are kept there too.
            let capture = await HistoryStore.shared.addOpened(opened, from: url)
            perform(.annotate(capture), userInitiated: userInitiated)
        }
    }
}
