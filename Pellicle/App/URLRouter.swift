import AppKit
#if DEBUG
import Annotation
import Recording
#endif
import Imaging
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
        case "open-settings": coordinator.perform(.openSettings, userInitiated: activate)
        default:
            if let action = automationAction(for: route, file: fileURL("file")) {
                guard automationAllowed else {
                    Logger.pellicle.error("Ignored \(route, privacy: .public): URL automation is off in Settings")
                    return
                }
                coordinator.perform(action, userInitiated: activate)
                return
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

    /// Routes that capture, record or open a file. Links from other apps only reach these with URL automation on.
    private static func automationAction(for route: String, file: URL?) -> AppAction? {
        switch route {
        case "capture-area": .captureArea
        case "capture-window": .captureWindow
        case "capture-fullscreen": .captureFullscreen
        case "capture-previous": .capturePreviousArea
        case "capture-scrolling": .captureScrolling
        case "capture-text": .captureText
        case "record-screen": .recordScreen
        case "record-gif": .recordGIF
        case "stop-recording": .stopRecording
        case "annotate": .openFile(file)
        default: nil
        }
    }

    #if DEBUG
    private static func handleDebug(_ route: String, value: (String) -> String?, fileURL: (String) -> URL?, activate: Bool) {
        let coordinator = AppCoordinator.shared
        switch route {
        case "capture-rect":
            captureRect(
                x: value("x"), y: value("y"), w: value("w"), h: value("h"),
                action: value("action") ?? "qao", out: fileURL("out"), activate: activate
            )
        case "debug/open-editor":
            guard let capture = loadCapture(fileURL("file")) else { return }
            if activate { NSApp.activate() }
            guard let editor = EditorWindowController.open(capture: capture, focus: activate) else { return }
            configureEditor(editor, value: value)
        case "debug/render-editor":
            renderEditorDocument(file: fileURL("file"), document: fileURL("doc"), demo: value("demo") == "1", out: fileURL("out"))
        case "debug/settings":
            if value("camera") == "1" { SettingsStore.shared.recordingCamera = true }
            if value("keys") == "1" { SettingsStore.shared.recordingKeystrokes = true }
            SettingsWindowController.show(tab: value("tab").flatMap(SettingsTab.init(name:)), behindOthers: true)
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
        case "debug/onboarding":
            ScreenAccess.shared.debugState = value("access").flatMap(ScreenAccess.State.init(rawValue:))
            OnboardingWindowController.show(step: value("step").flatMap(OnboardingStep.init(rawValue:)) ?? .welcome, behindOthers: true)
        case "debug/permission":
            ScreenAccess.shared.debugState = value("access").flatMap(ScreenAccess.State.init(rawValue:))
            PermissionWindowController.show(behindOthers: true)
        case "debug/selection":
            showSelection(value: value, fileURL: fileURL)
        case "debug/about":
            AboutWindowController.show(behindOthers: true)
        case "debug/show-qao":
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
            PinController.shared.pin(capture: capture, sendToBack: true)
            PinController.shared.applyDebug(
                scale: value("scale").flatMap(Double.init), opacity: value("opacity").flatMap(Double.init),
                locked: value("locked") == "1", hover: value("hover") == "1", label: value("label") == "1"
            )
        case "debug/history-seed":
            switch value("appearance") {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
            seedHistory(directory: fileURL("dir"), show: value("show") == "1")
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
            RecordingController.shared.debugRecord(
                rect: CGRect(x: x, y: y, width: w, height: h), seconds: value("seconds").flatMap(Double.init) ?? 3,
                gif: value("gif") == "1", out: fileURL("out")
            )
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
            if let rect = rect(value) {
                if value("camera") == "test" { DebugRecording.showBubble(rect: rect, hover: false, frame: false) }
                if let keys = value("keys") { DebugRecording.showKeystrokes(rect: rect, spec: keys, mode: .allKeys) }
            }
        case "debug/countdown":
            guard let rect = rect(value) else { return }
            applyAppearance(value("appearance"))
            DebugRecording.showCountdown(rect: rect, number: value("n").flatMap(Int.init) ?? 3, total: value("of").flatMap(Int.init) ?? 3)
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
            DebugRecording.showBubble(rect: rect, hover: value("hover") == "1")
        case "debug/keystrokes":
            guard let rect = rect(value) else { return }
            applyAppearance(value("appearance"))
            DebugRecording.showKeystrokes(rect: rect, spec: value("keys") ?? "cmd+shift+4", mode: value("mode").flatMap(KeystrokeFeed.Mode.init) ?? .allKeys)
        case "debug/record-frame":
            guard let rect = rect(value) else { return }
            let style: RecordingFrameWindow.Style = switch value("style") {
            case "recording": .recording
            case "paused": .paused
            default: .setup
            }
            DebugRecording.showFrame(rect: rect, style: style)
        case "debug/synthetic-video":
            syntheticVideo(seconds: value("seconds").flatMap(Double.init) ?? 2, gif: value("gif") == "1", hover: value("hover") == "1", progress: value("progress").flatMap(Double.init), out: fileURL("out"))
        case "debug/video-editor":
            let parameters = VideoEditorDebug.parameters.reduce(into: [String: String]()) { $0[$1] = value($1) }
            VideoEditorDebug.run(parameters: parameters, file: fileURL("file"), export: fileURL("export"))
        case "debug/selftest":
            let options = ["gif", "seconds", "cancelAt", "quit", "audio", "frames"].reduce(into: [String: String]()) { $0[$1] = value($1) }
            DebugSelfTest.run(suite: value("suite") ?? "", options: options, out: fileURL("out"))
        case "debug/stitch":
            ScrollCaptureDebug.stitch(directory: fileURL("dir"), output: fileURL("out"))
        case "debug/scroll-hud":
            ScrollCaptureDebug.showHUD(
                x: value("x"), y: value("y"), w: value("w"), h: value("h"),
                state: value("state") ?? "capturing", directory: fileURL("dir"), appearance: value("appearance")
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
        AreaSelectionOverlay.present(scene)
    }

    private static func rect(_ value: (String) -> String?) -> CGRect? {
        guard let x = value("x").flatMap(Double.init), let y = value("y").flatMap(Double.init),
              let w = value("w").flatMap(Double.init), let h = value("h").flatMap(Double.init), w > 0, h > 0 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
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

    private static func seedHistory(directory: URL?, show: Bool) {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let media = files.filter { ["png", "jpg", "jpeg", "mp4", "mov"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for (index, url) in media.enumerated() {
            let createdAt = Date().addingTimeInterval(-Double(index) * 3_700)
            if ["mp4", "mov"].contains(url.pathExtension.lowercased()) {
                HistoryStore.shared.add(Capture(kind: .video(url, gifURL: nil), fileURL: url, createdAt: createdAt))
            } else if let loaded = Capture(contentsOf: url) {
                HistoryStore.shared.add(Capture(kind: loaded.kind, fileURL: url, createdAt: createdAt))
            }
        }
        if show {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                HistoryWindowController.show(sendToBack: true)
            }
        }
    }

    private static func syntheticVideo(seconds: Double, gif: Bool, hover: Bool, progress: Double?, out: URL?) {
        Task {
            let url = RecordingController.recordingsDirectory.appendingPathComponent("Synthetic \(Int(Date().timeIntervalSince1970)).mp4")
            do {
                try await DebugRecording.makeSyntheticVideo(seconds: seconds, to: url)
                if let out {
                    try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: DebugRecording.unusedURL(like: out))
                }
                let capture = Capture(kind: .video(url, gifURL: nil))
                if gif {
                    QuickAccessController.shared.deliverRecordedGIF(capture)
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
        if let appearance = value("appearance") {
            editor.window?.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if value("beautify") == "1" { model.showsBeautify = true }
        if value("sidebar") == "inspector" { model.sidebar = .inspector }
        if let tool = value("tool").flatMap(EditorTool.init(rawValue:)) { model.tool = tool }
        if let kind = value("select").flatMap(AnnotationItem.Kind.init(rawValue:)) {
            model.selectedID = model.document.items.last { $0.kind == kind }?.id
        }
        if let crop = value("crop")?.split(separator: ",").compactMap({ Double($0) }), crop.count == 4 {
            editor.canvas.setCropDraft(CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3]))
        }
        if value("edit") == "1", let text = model.document.items.last(where: { $0.kind == .text }) {
            editor.canvas.beginTextEditing(text.id, isNew: false)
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
    }

    /// Renders a document straight to a PNG without opening a window; writes the document JSON next to it.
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
