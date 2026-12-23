import AppKit
#if DEBUG
import Annotation
import Recording
#endif
import Imaging
import Naming
import Utilities
import OSLog

enum URLRouter {
    /// trusted is true only for the -pellicleURL launch argument, never for links opened through Launch Services.
    static func handle(_ url: URL, trusted: Bool) {
        guard url.scheme?.lowercased() == "pellicle" else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        func fileURL(_ name: String) -> URL? { value(name).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } }

        let automationAllowed = trusted || SettingsStore.shared.allowURLAutomation
        let activate = automationAllowed && value("activate") == "1"
        let route = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }.joined(separator: "/")
        let coordinator = AppCoordinator.shared
        Logger.pellicle.info("URL route \(route, privacy: .public)")

        switch route {
        case "open-history": coordinator.perform(.openHistory, userInitiated: activate)
        case "open-settings":
            if let tab = value("tab").flatMap(settingsTab(named:)) {
                coordinator.activate(if: activate)
                SettingsWindowController.show(tab: tab)
            } else {
                coordinator.perform(.openSettings, userInitiated: activate)
            }
        default:
            // The gate comes first: with automation off nothing in the link is parsed and no file is touched.
            switch AutomationLink.evaluate(route: route, allowed: automationAllowed, resolve: { automation(for: route, value: value, activate: activate) }) {
            case .blocked:
                Logger.pellicle.error("Ignored \(route, privacy: .public): URL automation is off in Settings")
                return
            case .resolved(let automation):
                switch automation {
                case .action(let action): coordinator.perform(action, userInitiated: activate)
                case .run(let work): work()
                case .invalid(let reason):
                    Logger.pellicle.error("Ignored \(route, privacy: .public): \(reason, privacy: .public)")
                    HUD.show("Couldn\u{2019}t follow that link: \(reason)", symbol: "exclamationmark.triangle")
                }
                return
            case .notAutomation:
                break
            }
            #if DEBUG
            guard trusted else {
                Logger.pellicle.error("Ignored \(route, privacy: .public): debug routes only run from the launch argument")
                return
            }
            handleDebug(route, value: value, fileURL: fileURL, activate: activate)
            #else
            Logger.pellicle.error("Unknown URL route \(route, privacy: .public)")
            #endif
        }
    }

    enum Automation {
        case action(AppAction)
        case run(() -> Void)
        case invalid(String)
    }

    /// Settings tab names a link may use, including the names other apps' links use for the same panes.
    static func settingsTab(named name: String) -> SettingsTab? {
        switch name.lowercased() {
        case "screenshots", "annotate", "wallpaper": .capture
        case "advanced": .general
        default: SettingsTab(name: name)
        }
    }

    /// Routes that capture, record or open a file. Links from other apps only reach these with URL automation on.
    /// Capture routes take x, y, width and height in points from the bottom-left corner of a display, display
    /// (1 is the main display) and action (copy, save, annotate, pin or upload), as far as each capture uses them.
    static func automation(for route: String, value: (String) -> String?, activate: Bool) -> Automation {
        /// The link's file after the checks in AutomationFile; nil when the link names none.
        func file(_ kind: AutomationFile.Kind) -> Result<URL, AutomationFile.Failure>? {
            value("file").map { AutomationFile.validate($0, kind: kind, fileSystem: fileSystem) }
        }
        let kind: AutomatedCapture.Kind
        switch route {
        case "capture-area": kind = .area
        case "all-in-one": kind = .allInOne
        case "self-timer": kind = .selfTimer(seconds: value("seconds").flatMap(Int.init).map { min(max($0, 1), 99) })
        case "capture-window": kind = .window
        case "capture-fullscreen": kind = .fullscreen
        case "capture-previous", "capture-previous-area": kind = .previousArea
        case "capture-scrolling", "scrolling-capture":
            kind = .scrolling(start: AutomationFlag.parse(value("start")) ?? false, autoScroll: AutomationFlag.parse(value("autoscroll")) ?? false)
        case "capture-text":
            // linebreaks=join (or false) runs wrapped lines together; keep (or true) leaves them as shown.
            let raw = value("linebreaks")?.lowercased()
            let lineBreaks: ReadingOrder.LineBreaks = raw == "join" || AutomationFlag.parse(raw) == false ? .join : .keep
            switch file(.image) {
            case .success(let url): return textFromFile(url, lineBreaks: lineBreaks)
            case .failure(let failure): return .invalid(describe(failure))
            case nil: kind = .text(lineBreaks: lineBreaks)
            }
        case "record-screen": kind = .recording(gif: false)
        case "record-gif": kind = .recording(gif: true)
        case "stop-recording": return .action(.stopRecording)
        case "annotate", "open-annotate":
            switch file(.image) {
            case .success(let url): return .action(.openFile(url))
            case .failure(let failure): return .invalid(describe(failure))
            case nil: return .action(.openFile(nil))
            }
        case "pin":
            switch file(.image) {
            case .success(let url): return pin(url, activate: activate)
            case .failure(let failure): return .invalid(describe(failure))
            case nil: return pin(nil, activate: activate)
            }
        case "quick-access", "add-quick-access-overlay":
            switch file(.imageOrMovie) {
            case .success(let url): return quickAccess(url)
            case .failure(let failure): return .invalid(describe(failure))
            case nil: return .invalid("it needs a file")
            }
        case "restore-recently-closed": return .action(.restoreQuickAccess)
        case "upload":
            // Uploads to the person's own storage, from the same image and movie files the other links open, once
            // they've confirmed it on the toast.
            switch file(.imageOrMovie) {
            case .success(let url):
                let name = url.deletingPathExtension().lastPathComponent
                return .run {
                    UploadController.shared.confirm(name: url.lastPathComponent) {
                        UploadController.shared.upload(file: url, historyID: nil, name: name)
                    }
                }
            case .failure(let failure): return .invalid(describe(failure))
            case nil: return .invalid("it needs a file")
            }
        default: return .invalid("unknown link")
        }
        do {
            var request = AutomatedCapture(kind: kind)
            request.cursor = AutomationFlag.parse(value("cursor"))
            if let raw = value("action") {
                guard let action = AfterCaptureAction(rawValue: raw.lowercased()) else { return .invalid("unknown action \u{201C}\(raw)\u{201D}") }
                request.then = action
            }
            let screens = NSScreen.screens
            let displayNumber = try value("display").map { text -> Int in
                guard let number = Int(text) else { throw AutomationArea.Failure.notANumber("display") }
                return number
            }
            request.screen = try AutomationArea.displayIndex(displayNumber, count: screens.count).map { screens[$0] }
            if let area = try AutomationArea.parse(value) {
                let screen = request.screen ?? Displays.screenUnderMouse()
                guard let placed = area.appKitRect(onDisplayAt: screen.frame) else { return .invalid("the area is off the display") }
                request.area = Displays.globalRect(fromAppKit: placed)
                request.screen = screen
            }
            return .action(.automated(request))
        } catch let failure as AutomationArea.Failure {
            return .invalid(describe(failure))
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    /// How file-taking links reach the disk; the self-test swaps in one that records each access.
    static var fileSystem = AutomationFile.FileSystem.live

    private static func describe(_ failure: AutomationFile.Failure) -> String {
        switch failure {
        case .notLocal: "the file has to be on this Mac"
        case .missing: "the file isn\u{2019}t there"
        case .notAFile: "that isn\u{2019}t a file"
        case .wrongType: "Pellicle can\u{2019}t open that kind of file"
        case .tooLarge: "the file is too large"
        }
    }

    private static func describe(_ failure: AutomationArea.Failure) -> String {
        switch failure {
        case .incomplete: "an area needs x, y, width and height"
        case .notANumber(let name): "\(name) isn\u{2019}t a number"
        case .empty: "the area is empty"
        case .noSuchDisplay(let number): "there\u{2019}s no display \(number)"
        }
    }

    private static func textFromFile(_ file: URL, lineBreaks: ReadingOrder.LineBreaks) -> Automation {
        guard let image = Capture(contentsOf: file)?.image else { return .invalid("\(file.lastPathComponent) isn\u{2019}t an image") }
        return .run { Task { await TextCaptureController.shared.recognize(image: image, lineBreaks: lineBreaks) } }
    }

    /// Pins the file, or asks for one when the link names none and a person opened it.
    private static func pin(_ file: URL?, activate: Bool) -> Automation {
        guard let file else {
            return .run {
                NSApp.activate()
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                panel.prompt = "Pin"
                guard panel.runModal() == .OK, let url = panel.url, let capture = Capture(contentsOf: url) else { return }
                AppCoordinator.shared.perform(.pin(capture), userInitiated: true)
            }
        }
        guard let capture = Capture(contentsOf: file) else { return .invalid("\(file.lastPathComponent) isn\u{2019}t an image") }
        return .action(.pin(capture))
    }

    /// Puts an image or a video into the Quick Access Overlay as if it had just been taken.
    private static func quickAccess(_ file: URL) -> Automation {
        let type = (try? file.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if type?.conforms(to: .movie) == true {
            return .run { QuickAccessController.shared.show(Capture(kind: .video(file, gifURL: nil), fileURL: file)) }
        }
        guard let capture = Capture(contentsOf: file) else { return .invalid("\(file.lastPathComponent) isn\u{2019}t an image or a video") }
        return .run { QuickAccessController.shared.show(capture) }
    }

    #if DEBUG
    /// Keeps a debug alert alive while it's on screen for a screenshot.
    private static var debugAlert: NSAlert?

    private static func handleDebug(_ route: String, value: (String) -> String?, fileURL: (String) -> URL?, activate: Bool) {
        let coordinator = AppCoordinator.shared
        if value("key") == "1" {
            // What hovering a card or clicking a pin does to give it the keyboard, for runs with no pointer.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if route == "debug/pin" {
                    PinController.shared.debugWindows.last?.makeKey()
                } else if route == "debug/open-editor" {
                    NSApp.windows.first { $0.windowController is EditorWindowController }?.makeKey()
                } else {
                    QuickAccessController.shared.debugPanels.last?.takeKeyboard()
                }
            }
        }
        switch route {
        case "capture-rect":
            captureRect(
                x: value("x"), y: value("y"), w: value("w"), h: value("h"),
                action: value("action") ?? "qao", out: fileURL("out"), activate: activate
            )
        case "debug/open-editor":
            guard var capture = loadCapture(fileURL("file")) else { return }
            capture = debugFreshCapture(capture, value: value)
            if activate { NSApp.activate() }
            guard let editor = EditorWindowController.open(capture: capture, focus: activate) else { return }
            configureEditor(editor, value: value)
        case "debug/history-annotated":
            applyAppearance(value("appearance"))
            DocumentsDebug.seedAnnotated(
                files: (value("file") ?? "").split(separator: ",").map { URL(fileURLWithPath: (String($0) as NSString).expandingTildeInPath) },
                show: value("show") ?? "history", size: size(value), out: fileURL("out")
            )
        case "debug/upload-prompt":
            applyAppearance(value("appearance"))
            UploadConfirmation.shared.ask(name: value("name") ?? "Pellicle 2026-12-21 at 15.40.png", host: value("host") ?? "shots.example.com") {}
        case "debug/open-history":
            applyAppearance(value("appearance"))
            DocumentsDebug.openRecord(index: value("index").flatMap(Int.init) ?? 0, size: size(value))
        case "debug/save-document":
            applyAppearance(value("appearance"))
            DocumentsDebug.saveDocument(file: fileURL("file"), out: fileURL("out"), size: size(value))
        case "debug/render-editor":
            renderEditorDocument(file: fileURL("file"), document: fileURL("doc"), demo: value("demo") == "1", out: fileURL("out"))
        case "debug/settings":
            if value("clicks") == "1" { SettingsStore.shared.recordingHighlightClicks = true }
            if let parts = value("clickStyle")?.split(separator: ","), parts.count == 4 {
                SettingsStore.shared.recordingClickStyle = ClickHighlightStyle(
                    tint: ClickHighlightStyle.Tint(rawValue: String(parts[0])) ?? .accent,
                    size: ClickHighlightStyle.Size(rawValue: String(parts[1])) ?? .medium,
                    shape: ClickHighlightStyle.Shape(rawValue: String(parts[2])) ?? .ring,
                    animated: parts[3] == "1"
                )
            }
            ClickHighlightPreviewView.debugHold = value("clickHold") == "1"
            if value("camera") == "1" { SettingsStore.shared.recordingCamera = true }
            if value("keys") == "1" { SettingsStore.shared.recordingKeystrokes = true }
            if let template = value("template") { SettingsStore.shared.filenameTemplate = template }
            if let count = value("warnings").flatMap(Int.init) {
                SettingsStore.shared.suppressedWarnings = Warning.allCases.prefix(count).map(\.rawValue)
            }
            if value("pin") == "1" { SettingsStore.shared.afterCapturePin = true }
            if let days = value("retention").flatMap(Int.init) { SettingsStore.shared.historyRetention = HistoryRetention(days: days) }
            if value("uploadDemo") == "1", QuietMode.isOn {
                let settings = SettingsStore.shared
                settings.uploadEndpoint = "https://0a1b2c3d4e5f.r2.cloudflarestorage.com"
                settings.uploadRegion = "auto"
                settings.uploadBucket = "screenshots"
                settings.uploadAccessKeyID = "pellicle-demo-key"
                settings.uploadPrefix = "pellicle"
                settings.uploadPublicURL = value("public") == "0" ? "" : "https://shots.example.com"
                UploadSecret.shared.save("demo-secret-for-screenshots")
            }
            SettingsWindowController.show(tab: value("tab").flatMap(SettingsTab.init(name:)), behindOthers: true)
            if let raw = value("scroll"), let fraction = raw == "end" ? 1 : Double(raw) {
                // Long panes run past the window; this shows their lower rows for screenshots ("end" or 0 to 1).
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    for window in NSApp.windows where window.isVisible {
                        var pending = window.contentView.map { [$0] } ?? []
                        var scrolls: [NSScrollView] = []
                        while let view = pending.popLast() {
                            if let scroll = view as? NSScrollView { scrolls.append(scroll) } else { pending += view.subviews }
                        }
                        for scroll in scrolls {
                            guard let document = scroll.documentView else { continue }
                            let range = max(0, document.bounds.height - scroll.contentView.bounds.height)
                            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? range * fraction : range * (1 - fraction)))
                            scroll.reflectScrolledClipView(scroll.contentView)
                        }
                    }
                }
            }
        case "debug/warning":
            applyAppearance(value("appearance"))
            let alert = Warnings.makeAlert(
                message: "Discard this recording?", detail: "What you\u{2019}ve recorded so far is deleted.", action: "Discard"
            )
            alert.layout()
            alert.window.orderBack(nil)
            debugAlert = alert
        case "debug/menu":
            let seed = fileURL("seed")
            seedHistory(directory: seed, show: false)
            if let capture = loadCapture(fileURL("pin")) {
                PinController.shared.pin(capture: capture, sendToBack: true)
                PinController.shared.applyDebug(scale: 0.3, opacity: nil, locked: value("locked") == "1", hover: false, label: false)
            }
            let out = fileURL("out")
            Task {
                try? await Task.sleep(for: .seconds(seed == nil ? 0.5 : 3))
                let text = StatusMenu().describe()
                if let out { try? text.write(to: out, atomically: true, encoding: .utf8) }
            }
        case "debug/recent-menu":
            applyAppearance(value("appearance"))
            seedHistory(directory: fileURL("seed"), show: false)
            RecentMenuDebug.show(highlight: value("highlight").flatMap(Int.init))
        case "debug/onboarding":
            ScreenAccess.shared.debugState = value("access").flatMap(ScreenAccess.State.init(rawValue:))
            OnboardingWindowController.show(step: value("step").flatMap(OnboardingStep.init(rawValue:)) ?? .welcome, behindOthers: true)
        case "debug/permission":
            ScreenAccess.shared.debugState = value("access").flatMap(ScreenAccess.State.init(rawValue:))
            PermissionWindowController.show(behindOthers: true)
        case "debug/selection":
            showSelection(value: value, fileURL: fileURL)
        case "debug/status-icon":
            if let out = fileURL("out") { StatusIcon.debugRender(to: out) }
        case "debug/about":
            AboutWindowController.show(behindOthers: true)
        case "debug/show-qao":
            if value("fresh") == "1" || value("window") == "1", let capture = loadCapture(fileURL("file")) {
                QuickAccessController.shared.show(debugFreshCapture(capture, value: value), forceHover: value("hover") == "1", previewProgress: nil)
                return
            }
            showQuickAccess(
                files: (value("file") ?? "").split(separator: ",").map { URL(fileURLWithPath: (String($0) as NSString).expandingTildeInPath) },
                hover: value("hover") == "1", progress: value("progress").flatMap(Double.init),
                size: value("size").flatMap(QuickAccessSize.init), corner: value("corner").flatMap(QuickAccessCorner.init),
                swipe: value("swipe").flatMap(Double.init)
            )
        case "debug/ocr":
            runOCR(file: fileURL("file"), out: fileURL("out"))
        case "debug/pin":
            guard let capture = loadCapture(fileURL("file")) else { return }
            if value("border") == "0" { SettingsStore.shared.pinShowsBorder = false }
            PinController.shared.pin(capture: capture, sendToBack: true)
            PinController.shared.applyDebug(
                scale: value("scale").flatMap(Double.init), opacity: value("opacity").flatMap(Double.init),
                locked: value("locked") == "1", hover: value("hover") == "1", label: value("label") == "1" || value("label") == "hold",
                holdLabel: value("label") == "hold"
            )
        case "debug/history-seed":
            switch value("appearance") {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
            seedHistory(directory: fileURL("dir"), show: value("show") == "1", size: size(value))
        case "debug/record-rect":
            guard let x = value("x").flatMap(Double.init), let y = value("y").flatMap(Double.init),
                  let w = value("w").flatMap(Double.init), let h = value("h").flatMap(Double.init), w > 0, h > 0 else {
                Logger.pellicle.error("record-rect needs numeric x, y, w and h")
                return
            }
            guard coordinator.ensurePermission(userInitiated: activate) else {
                Logger.pellicle.error("record-rect: Screen Recording permission missing")
                return
            }
            let settings = SettingsStore.shared
            if let name = value("mic"), let microphone = Microphones.all.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                settings.recordingMicrophone = true
                settings.recordingMicrophoneID = microphone.id
            }
            if let audio = value("audio") { settings.recordingSystemAudio = audio == "1" }
            if let mono = value("mono") { settings.recordingMonoAudio = mono == "1" }
            if let camera = value("camera") { settings.recordingCamera = camera == "1" }
            if let keys = value("keys") { settings.recordingKeystrokes = keys == "1" }
            if let mode = value("keyMode").flatMap(KeystrokeFeed.Mode.init) { settings.recordingKeystrokeMode = mode }
            if let countdown = value("countdown").flatMap(Int.init) { settings.recordingCountdown = countdown }
            RecordingController.shared.debugRecord(
                rect: CGRect(x: x, y: y, width: w, height: h), seconds: value("seconds").flatMap(Double.init) ?? 3,
                gif: value("gif") == "1", out: fileURL("out")
            )
        case "debug/desktop-cover":
            DesktopCover.shared.set(true)
        case "debug/click-highlight":
            guard let x = value("x").flatMap(Double.init), let y = value("y").flatMap(Double.init),
                  let w = value("w").flatMap(Double.init), let h = value("h").flatMap(Double.init) else { return }
            DebugRecording.showClickHighlight(rect: CGRect(x: x, y: y, width: w, height: h))
        case "debug/fake-recording":
            applyAppearance(value("appearance"))
            RecordingController.shared.debugFakeRecording(
                seconds: value("seconds").flatMap(Int.init) ?? 75, rect: rect(value), paused: value("paused") == "1",
                armed: value("armed"), microphone: value("mic"), systemAudio: value("audio") == "1"
            )
            if value("micSilent") == "1" { RecordingController.shared.debugWatchSilence(startedSecondsAgo: 10) }
            if let rect = rect(value) {
                if value("camera") == "test" { DebugRecording.showBubble(rect: rect, hover: false, frame: false, fullFrame: value("full") == "1") }
                if let keys = value("keys") {
                    DebugRecording.showKeystrokes(
                        rect: rect, spec: keys, mode: .allKeys, position: value("position").flatMap(KeystrokePosition.init) ?? .bottom,
                        size: value("size").flatMap(KeystrokeSize.init) ?? .medium, style: value("style").flatMap(KeystrokeStyle.init) ?? .dark
                    )
                }
            }
        case "debug/countdown":
            guard let rect = rect(value) else { return }
            applyAppearance(value("appearance"))
            DebugRecording.showCountdown(
                rect: rect, number: value("n").flatMap(Int.init) ?? 3, total: value("of").flatMap(Int.init) ?? 3,
                kind: value("kind") == "screenshot" ? .screenshot : .recording
            )
        case "debug/hud":
            applyAppearance(value("appearance"))
            HUD.show(
                value("text") ?? "Copied to clipboard", symbol: value("symbol"), duration: value("seconds").flatMap(Double.init) ?? 1.6,
                action: value("action").map { HUD.Action(title: $0) {} }
            )
        case "debug/name-prompt":
            applyAppearance(value("appearance"))
            let image = loadCapture(fileURL("file"))?.image
            let out = fileURL("out")
            let defaultName = value("name") ?? SettingsStore.shared.expandedFilename()
            let fileExtension = value("ext") ?? "png"
            Task {
                let name = await NamePromptPanel.ask(defaultName: defaultName, fileExtension: fileExtension, thumbnail: image, on: NSScreen.screens[0])
                if let out { try? (name ?? "(skipped)").write(to: out, atomically: true, encoding: .utf8) }
            }
        case "debug/record-setup":
            guard let rect = rect(value) else { return }
            applyAppearance(value("appearance"))
            let settings = SettingsStore.shared
            if let mic = value("mic") { settings.recordingMicrophone = mic == "1" }
            if let audio = value("audio") { settings.recordingSystemAudio = audio == "1" }
            if let clicks = value("clicks") { settings.recordingHighlightClicks = clicks == "1" }
            if let cursor = value("cursor") { settings.recordingShowCursor = cursor == "1" }
            if let countdown = value("countdown").flatMap(Int.init) { settings.recordingCountdown = countdown }
            if let keys = value("keys") { settings.recordingKeystrokes = keys == "1" }
            let camera = value("camera") == "test"
            if camera { settings.recordingCamera = true }
            let notice: RecordingSetupPanel.Notice? = switch value("notice") {
            case "keys": .keystrokes
            case "camera": .camera
            default: nil
            }
            DebugRecording.showSetup(rect: rect, gif: value("gif") == "1", camera: camera, notice: notice)
        case "debug/camera-bubble":
            guard let rect = rect(value) else { return }
            applyAppearance(value("appearance"))
            let settings = SettingsStore.shared
            if let shape = value("shape").flatMap(CameraShape.init) { settings.recordingCameraShape = shape }
            if let size = value("size").flatMap(CameraSize.init) { settings.recordingCameraSize = size }
            if let mirror = value("mirror") { settings.recordingCameraMirror = mirror == "1" }
            DebugRecording.showBubble(rect: rect, hover: value("hover") == "1", fullFrame: value("full") == "1")
        case "debug/keystrokes":
            guard let rect = rect(value) else { return }
            applyAppearance(value("appearance"))
            DebugRecording.showKeystrokes(
                rect: rect, spec: value("keys") ?? "cmd+shift+4", mode: value("mode").flatMap(KeystrokeFeed.Mode.init) ?? .allKeys,
                position: value("position").flatMap(KeystrokePosition.init) ?? .bottom,
                size: value("size").flatMap(KeystrokeSize.init) ?? .medium, style: value("style").flatMap(KeystrokeStyle.init) ?? .dark
            )
        case "debug/record-frame":
            guard let rect = rect(value) else { return }
            let style: RecordingFrameWindow.Style = switch value("style") {
            case "recording": .recording
            case "paused": .paused
            default: .setup
            }
            if let dim = value("dim") { SettingsStore.shared.recordingDimWhilePaused = dim == "1" }
            DebugRecording.showFrame(rect: rect, style: style)
        case "debug/synthetic-video":
            let area = value("area")?.split(separator: ",").compactMap { Double($0) }
            syntheticVideo(
                seconds: value("seconds").flatMap(Double.init) ?? 2, gif: value("gif") == "1", hover: value("hover") == "1",
                progress: value("progress").flatMap(Double.init), area: area.flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil },
                out: fileURL("out")
            )
        case "debug/video-editor":
            let parameters = VideoEditorDebug.parameters.reduce(into: [String: String]()) { $0[$1] = value($1) }
            VideoEditorDebug.run(parameters: parameters, file: fileURL("file"), export: fileURL("export"))
        case "debug/selftest":
            let options = ["gif", "seconds", "cancelAt", "quit", "audio", "frames", "dir", "fixture", "mic", "pauses", "stereo"].reduce(into: [String: String]()) { $0[$1] = value($1) }
            DebugSelfTest.run(suite: value("suite") ?? "", options: options, out: fileURL("out"))
        case "debug/stitch":
            ScrollCaptureDebug.stitch(directory: fileURL("dir"), output: fileURL("out"))
        case "debug/scroll-hud":
            ScrollCaptureDebug.showHUD(
                x: value("x"), y: value("y"), w: value("w"), h: value("h"),
                state: value("state") ?? "capturing", directory: fileURL("dir"), appearance: value("appearance"),
                limit: value("limit")
            )
        default:
            Logger.pellicle.error("Unknown URL route \(route, privacy: .public)")
        }
    }

    /// Shows one card per file, oldest first; swipe holds the newest card part way through a swipe.
    private static func showQuickAccess(files: [URL], hover: Bool, progress: Double?, size: QuickAccessSize?, corner: QuickAccessCorner?, swipe: Double?) {
        let settings = SettingsStore.shared
        if let size { settings.quickAccessSize = size }
        if let corner { settings.quickAccessCorner = corner }
        Task {
            for url in files {
                guard let capture = loadCapture(url) else { continue }
                QuickAccessController.shared.show(capture, forceHover: hover, previewProgress: progress)
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard let swipe, let panel = QuickAccessController.shared.debugPanels.last else { return }
            try? await Task.sleep(for: .milliseconds(700))
            panel.applySwipe(offset: swipe)
        }
    }

    /// pellicle://debug/selection?bg=<png>&state=idle|drawing|adjust|edit|moving|resizing&sel=x,y,w,h&mouse=x,y
    ///   &win=x,y,w,h&app=<bundle id>&aspect=16:9&purpose=screenshot&copied=1&appearance=dark
    ///   &mode=area|window|fullscreen|scrolling|text|video|gif (All-In-One)&timer=5&control=1&shift=1
    ///   &snap=x,y,w,h (a window the drawn corner snaps to)&kind=menu&autoApply=never|windows|all
    private static func showSelection(value: (String) -> String?, fileURL: (String) -> URL?) {
        guard let image = loadCapture(fileURL("bg"))?.image else { return }
        func rect(_ name: String) -> CGRect? {
            guard let parts = value(name)?.split(separator: ",").compactMap({ Double($0) }), parts.count == 4 else { return nil }
            return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        }
        switch value("appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        var scene = AreaSelectionOverlay.DebugScene(background: image)
        scene.purpose = switch value("purpose") {
        case "window": .window
        case "text": .text
        case "recording": .recording
        case "scrolling": .scrolling
        case "fullscreen": .fullscreen
        case "self-timer": .selfTimer
        default: .screenshot
        }
        scene.phase = value("state") ?? "idle"
        scene.selection = rect("sel")
        scene.window = rect("win")
        scene.windowApp = value("app").flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        if let mouse = value("mouse")?.split(separator: ",").compactMap({ Double($0) }), mouse.count == 2 {
            scene.mouse = CGPoint(x: mouse[0], y: mouse[1])
        }
        if let ratio = value("aspect")?.split(separator: ":").compactMap({ Double($0) }), ratio.count == 2 {
            scene.aspect = AspectRatio(width: ratio[0], height: ratio[1])
        }
        scene.copied = value("copied") == "1"
        scene.releaseAfter = value("release").flatMap(Double.init)
        scene.mode = value("mode").flatMap(CaptureMode.init(rawValue:))
        scene.timer = value("timer").flatMap(Int.init) ?? 0
        scene.control = value("control") == "1"
        scene.shift = value("shift") == "1"
        scene.snapTo = rect("snap")
        if value("kind") == "menu" { scene.windowKind = .menu }
        if let autoApply = value("autoApply").flatMap(BeautifyAutoApply.init) { SettingsStore.shared.beautifyAutoApply = autoApply }
        AreaSelectionOverlay.present(scene)
    }

    private static func rect(_ value: (String) -> String?) -> CGRect? {
        guard let x = value("x").flatMap(Double.init), let y = value("y").flatMap(Double.init),
              let w = value("w").flatMap(Double.init), let h = value("h").flatMap(Double.init), w > 0, h > 0 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func size(_ value: (String) -> String?) -> CGSize? {
        guard let parts = value("size")?.split(separator: "x").compactMap({ Double($0) }), parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    private static func applyAppearance(_ name: String?) {
        switch name {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
    }

    private static func loadCapture(_ url: URL?) -> Capture? {
        guard let url, let capture = Capture(contentsOf: url) else {
            Logger.pellicle.error("Couldn't load image \(url?.path ?? "(none)", privacy: .public)")
            return nil
        }
        return capture
    }

    private static func runOCR(file: URL?, out: URL?) {
        guard let capture = loadCapture(file), let image = capture.image else { return }
        Task {
            let outcome = try? await Task.detached { try TextRecognizer.run(on: image) }.value
            let text: String
            switch outcome {
            case .text(let value): text = "TEXT\n" + value
            case .code(let value): text = "CODE\n" + value
            default: text = "NONE\n"
            }
            if let out { try? text.write(to: out, atomically: true, encoding: .utf8) }
            Logger.pellicle.info("ocr \(text.prefix(80), privacy: .public)")
        }
    }

    private static func seedHistory(directory: URL?, show: Bool, size: CGSize? = nil) {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let media = files.filter { ["png", "jpg", "jpeg", "mp4", "mov", "gif"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for (index, url) in media.enumerated() {
            let createdAt = Date().addingTimeInterval(-Double(index) * 3_700)
            if url.pathExtension.lowercased() == "gif" {
                HistoryStore.shared.add(Capture(kind: .video(url, gifURL: url), fileURL: url, createdAt: createdAt))
            } else if ["mp4", "mov"].contains(url.pathExtension.lowercased()) {
                HistoryStore.shared.add(Capture(kind: .video(url, gifURL: nil), fileURL: url, createdAt: createdAt))
            } else if let loaded = Capture(contentsOf: url) {
                HistoryStore.shared.add(Capture(kind: loaded.kind, fileURL: url, createdAt: createdAt))
            }
        }
        if show {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                HistoryWindowController.show(sendToBack: true, contentSize: size)
            }
        }
    }

    /// area is the screen area in points the clip stands in for, as a recording's card measures it.
    private static func syntheticVideo(seconds: Double, gif: Bool, hover: Bool, progress: Double?, area: CGSize?, out: URL?) {
        Task {
            let url = RecordingController.recordingsDirectory.appendingPathComponent("Synthetic \(Int(Date().timeIntervalSince1970)).mp4")
            do {
                try await DebugRecording.makeSyntheticVideo(seconds: seconds, to: url)
                if let out {
                    try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: DebugRecording.unusedURL(like: out))
                }
                let sourceRect = area.map { CGRect(origin: .zero, size: $0) }
                let capture = Capture(kind: .video(url, gifURL: nil), sourceRect: sourceRect)
                if gif && hover {
                    let target = url.deletingPathExtension().appendingPathExtension("gif")
                    try await GIFConverter.convert(video: url, to: target, fps: 10, maxWidth: 480) { _ in }
                    QuickAccessController.shared.show(Capture(kind: .video(url, gifURL: target), sourceRect: sourceRect), forceHover: true)
                } else if gif {
                    QuickAccessController.shared.deliverRecordedGIF(capture, userInitiated: false)
                } else {
                    QuickAccessController.shared.show(capture, forceHover: hover, previewProgress: progress)
                }
            } catch {
                Logger.pellicle.error("synthetic video failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func configureEditor(_ editor: EditorWindowController, value: (String) -> String?) {
        let model = editor.model
        if value("demo") == "1" { model.document = EditorDemo.document(from: model.document) }
        if value("demo") == "styles" { model.document = EditorDemo.styles(from: model.document) }
        if value("demo") == "text" { model.document = EditorDemo.textStyles(from: model.document) }
        if value("filter") == "secure" {
            model.filterMode = .secure
            var document = model.document
            for index in document.items.indices where document.items[index].kind == .pixelate || document.items[index].kind == .blur {
                document.items[index].filterMode = .secure
                document.items[index].noiseSeed = AnnotationItem.makeNoiseSeed()
            }
            model.document = document
        }
        if let percent = value("resize").flatMap(Int.init) { model.setOutputScale(ImageResize.scale(percent: percent)) }
        if value("resizePanel") == "1" {
            Task {
                try? await Task.sleep(for: .seconds(0.6))
                model.showsResize = true
            }
        }
        if value("fit") == "1" {
            // Fitted highlights over two wide lines of text the image has.
            let skip = value("fitSkip").flatMap(Int.init) ?? 0
            Task {
                await model.debugFinishAnalysis()
                let lines = (model.textLines ?? []).filter { $0.width > 90 }.sorted { $0.minY < $1.minY }.dropFirst(skip).prefix(2)
                var document = model.document
                for line in lines {
                    let stroke = [CGPoint(x: line.minX + 4, y: line.midY + 3), CGPoint(x: line.maxX - 4, y: line.midY + 3)]
                    guard let fit = TextLineFit.fit(stroke, width: 18, lines: model.textLines ?? []) else { continue }
                    document.items.append(AnnotationItem(kind: .highlighter, points: fit.points, color: PaletteColor.presets[2].color, lineWidth: 4, bandHeight: fit.height))
                }
                model.document = document
            }
        }
        if let guide = value("cropGuide")?.split(separator: ",").compactMap({ Double($0) }), guide.count == 2 {
            editor.canvas.debugShowCropGuide(x: guide[0] >= 0 ? guide[0] : nil, y: guide[1] >= 0 ? guide[1] : nil)
        }
        if let recent = value("recent") {
            model.recentColors = recent.split(separator: ",").compactMap { UInt32($0, radix: 16).map { RGBAColor(hex: $0) } }
        }
        if let appearance = value("appearance") {
            editor.window?.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if value("beautify") == "1" { model.showsBeautify = true }
        configureBeautify(model, value: value)
        if value("sidebar") == "inspector" { model.sidebar = .inspector }
        if let tool = value("tool").flatMap(EditorTool.init(rawValue:)) { model.tool = tool }
        if let kind = value("select").flatMap(AnnotationItem.Kind.init(rawValue:)) {
            model.selectedID = model.document.items.last { $0.kind == kind }?.id
        }
        if let crop = value("crop")?.split(separator: ",").compactMap({ Double($0) }), crop.count == 4 {
            editor.canvas.setCropDraft(CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3]))
        }
        if let name = value("cropAspect"), let aspect = CropAspect.all.first(where: { $0.title.lowercased() == name.lowercased() }) {
            editor.canvas.setCropAspect(aspect)
        }
        if value("edit") == "1", let text = model.document.items.last(where: { $0.kind == .text }) {
            editor.canvas.beginTextEditing(text.id, isNew: false)
            if value("caret") == "end", let textView = editor.canvas.debugTextView {
                textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            }
        }
        if let size = value("size")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2, let window = editor.window {
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: size[0], height: size[1])), display: true)
        }
        if value("selectAll") == "1" { model.selectAll() }
        if let rect = value("marquee")?.split(separator: ",").compactMap({ Double($0) }), rect.count == 4 {
            model.tool = .select
            editor.canvas.debugMarquee(from: CGPoint(x: rect[0], y: rect[1]), to: CGPoint(x: rect[0] + rect[2], y: rect[1] + rect[3]))
        }
        if let kind = value("hover").flatMap(AnnotationItem.Kind.init(rawValue:)) {
            model.tool = .select
            editor.canvas.debugHover(model.document.items.last { $0.kind == kind }?.id)
        }
        if let zoom = value("zoom").flatMap(Double.init) {
            let pan = value("pan")?.split(separator: ",").compactMap { Double($0) } ?? []
            editor.canvas.debugSetViewport(zoom: zoom, offset: pan.count == 2 ? CGPoint(x: pan[0], y: pan[1]) : .zero)
        }
        configureCanvas(editor, value: value)
    }

    /// layer=<png>,<png>&layerAt=x,y adds image layers, pad=<pt>&padSides=top,left&fill=<hex>|clear expands the canvas,
    /// turn=rotateRight,flipHorizontal turns it, saved=<hex>,<hex> sets the saved colours, popover=canvas|color opens one.
    private static func configureCanvas(_ editor: EditorWindowController, value: (String) -> String?) {
        let model = editor.model
        if let saved = value("saved") {
            model.savedColors = saved.split(separator: ",").compactMap { UInt32($0, radix: 16).map { RGBAColor(hex: $0) } }
        }
        if let files = value("layer") {
            let at = value("layerAt")?.split(separator: ",").compactMap { Double($0) } ?? []
            let pictures = files.split(separator: ",").compactMap { LayerPictures.importImage(from: URL(fileURLWithPath: (String($0) as NSString).expandingTildeInPath)) }
            model.insertImageLayers(pictures, at: at.count == 2 ? CGPoint(x: at[0], y: at[1]) : nil)
            if value("deselect") == "1" { model.selectedIDs = [] }
        }
        for turn in (value("turn") ?? "").split(separator: ",").compactMap({ CanvasTurn(rawValue: String($0)) }) {
            editor.canvas.turn(turn)
        }
        if let pad = value("pad").flatMap(Double.init) {
            let sides = Set((value("padSides") ?? "top,left,bottom,right").split(separator: ",").map(String.init))
            func side(_ name: String) -> CGFloat { sides.contains(name) ? pad : 0 }
            model.setCanvasPadding(CanvasPadding(top: side("top"), left: side("left"), bottom: side("bottom"), right: side("right")))
        }
        if let fill = value("fill") {
            model.setCanvasFill(fill == "clear" ? nil : UInt32(fill, radix: 16).map { RGBAColor(hex: $0) })
        }
        switch value("popover") {
        case "canvas": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.showsCanvasPopover = true }
        case "color": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.showsColorPopover = true }
        default: break
        }
    }

    /// Renders a document straight to a PNG without opening a window; writes the document JSON next to it.
    /// Beautify state for screenshots: bg=balanced|none|wallpaper:<id>|image:<path>|solid:<hex>|gradient:<n>, padding, inset,
    /// radius, border, tone=light|dark, shadow=0|1, aspect=<case>, ratio=w:h, align=<case>, preset=<name>, rename=1.
    private static func configureBeautify(_ model: EditorModel, value: (String) -> String?) {
        func number(_ name: String) -> CGFloat? { value(name).flatMap(Double.init).map { CGFloat($0) } }
        let settings = SettingsStore.shared
        if let name = value("preset"), let preset = settings.beautifyPresets.presets.first(where: { $0.name == name }) {
            model.applyPreset(preset)
        }
        if let raw = value("bg") {
            let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
            let background: BeautifyStyle.Background? = switch parts.first ?? "" {
            case "none": BeautifyStyle.Background.none
            case "balanced": .balanced
            case "wallpaper" where parts.count == 2: .wallpaper(parts[1])
            case "image" where parts.count == 2: .image(URL(fileURLWithPath: (parts[1] as NSString).expandingTildeInPath))
            case "solid" where parts.count == 2: UInt32(parts[1], radix: 16).map { .solid(RGBAColor(hex: $0)) }
            case "gradient" where parts.count == 2: Int(parts[1]).flatMap { BeautifyStyle.gradients.indices.contains($0) ? BeautifyStyle.gradients[$0] : nil }
            default: nil
            }
            if let background { model.updateStyle { $0.background = background } }
        }
        if let padding = number("padding") { model.updateStyle { $0.padding = padding } }
        if let inset = number("inset") { model.updateStyle { $0.inset = inset } }
        if let radius = number("radius") { model.updateStyle { $0.cornerRadius = radius } }
        if let border = number("border") { model.updateStyle { $0.border = border } }
        if let tone = value("tone").flatMap(BeautifyStyle.BorderTone.init) { model.updateStyle { $0.borderTone = tone } }
        if let shadow = value("shadow") { model.updateStyle { $0.shadow = shadow == "1" } }
        if let aspect = value("aspect").flatMap(BeautifyStyle.Aspect.init) { model.updateStyle { $0.aspect = aspect } }
        if let ratio = value("ratio")?.split(separator: ":").compactMap({ Double($0) }), ratio.count == 2 {
            model.updateStyle { $0.customRatio = CGSize(width: ratio[0], height: ratio[1]) }
        }
        if let alignment = value("align").flatMap(BeautifyStyle.Alignment.init) { model.updateStyle { $0.alignment = alignment } }
        if value("rename") == "1" { model.renamingPresetID = settings.beautifyPresets.presets.first?.id }
        if let name = value("delete"), let preset = settings.beautifyPresets.presets.first(where: { $0.name == name }) {
            let before = settings.beautifyPresets
            settings.beautifyPresets.delete(preset.id)
            model.presetUndo = EditorModel.PresetUndo(name: preset.name, before: before, after: settings.beautifyPresets)
        }
        if value("scroll") == "end" { model.debugScrollsBeautifyToEnd = true }
    }

    /// Treats a loaded file as a fresh capture: window=1 marks it a window capture, autoApply=never|windows|all and
    /// outside=1 set the default-preset settings first, and picture=<path> imports a background picture.
    private static func debugFreshCapture(_ capture: Capture, value: (String) -> String?) -> Capture {
        let settings = SettingsStore.shared
        if let path = value("picture") { _ = BeautifyImages.importImage(from: URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) }
        if let mode = value("autoApply").flatMap(BeautifyAutoApply.init) { settings.beautifyAutoApply = mode }
        if let outside = value("outside") { settings.beautifyAutoApplyOutside = outside == "1" }
        guard value("fresh") == "1" || value("window") == "1" else { return capture }
        var capture = capture
        capture.isWindow = value("window") == "1"
        return AppCoordinator.shared.fresh(capture)
    }

    private static func renderEditorDocument(file: URL?, document documentURL: URL?, demo: Bool, out: URL?) {
        guard let capture = loadCapture(file), let image = capture.image, let out else {
            Logger.pellicle.error("render-editor needs file and out")
            return
        }
        var document = AnnotationDocument(image: image, scale: capture.scale, baseImageURL: file)
        if let documentURL {
            do {
                document = try JSONDecoder().decode(AnnotationDocument.self, from: Data(contentsOf: documentURL))
            } catch {
                Logger.pellicle.error("render-editor: bad document \(error.localizedDescription, privacy: .public)")
                return
            }
        } else if demo {
            document = EditorDemo.document(from: document)
        }
        guard let rendered = AnnotationRenderer.render(document, baseImage: image) else {
            Logger.pellicle.error("render-editor: render failed")
            return
        }
        do {
            try ImageEncoder.encode(rendered, as: .png, scale: document.scale).write(to: out, options: .atomic)
            try document.json().write(to: out.appendingPathExtension("json"), options: .atomic)
            Logger.pellicle.info("render-editor wrote \(out.path, privacy: .public)")
        } catch {
            Logger.pellicle.error("render-editor: write failed \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func captureRect(x: String?, y: String?, w: String?, h: String?, action: String, out: URL?, activate: Bool) {
        guard let x = x.flatMap(Double.init), let y = y.flatMap(Double.init),
              let w = w.flatMap(Double.init), let h = h.flatMap(Double.init), w > 0, h > 0 else {
            Logger.pellicle.error("capture-rect needs numeric x, y, w and h")
            return
        }
        guard AppCoordinator.shared.ensurePermission(userInitiated: activate) else {
            Logger.pellicle.error("capture-rect: Screen Recording permission missing")
            return
        }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        Task {
            do {
                var capture = try await CaptureService.shared.captureRect(rect)
                switch action {
                case "save":
                    capture.fileURL = try OutputService.shared.save(capture, to: out)
                    Logger.pellicle.info("capture-rect saved \(capture.fileURL?.path ?? "", privacy: .public)")
                case "copy":
                    OutputService.shared.copy(capture)
                case "qao":
                    QuickAccessController.shared.show(capture)
                default:
                    break
                }
            } catch {
                Logger.pellicle.error("capture-rect failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    #endif
}
