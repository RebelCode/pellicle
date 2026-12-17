import AppKit
import Imaging
import OSLog

enum URLRouter {
    static func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "pellicle" else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        func fileURL(_ name: String) -> URL? { value(name).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } }

        let activate = value("activate") == "1"
        let route = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }.joined(separator: "/")
        let coordinator = AppCoordinator.shared
        Logger.pellicle.info("URL route \(route, privacy: .public)")

        switch route {
        case "capture-area": coordinator.perform(.captureArea, userInitiated: activate)
        case "capture-window": coordinator.perform(.captureWindow, userInitiated: activate)
        case "capture-fullscreen":
            guard automationAllowed(route) else { return }
            coordinator.perform(.captureFullscreen, userInitiated: activate)
        case "capture-previous":
            guard automationAllowed(route) else { return }
            coordinator.perform(.capturePreviousArea, userInitiated: activate)
        case "capture-scrolling": coordinator.perform(.captureScrolling, userInitiated: activate)
        case "capture-text": coordinator.perform(.captureText, userInitiated: activate)
        case "record-screen": coordinator.perform(.recordScreen, userInitiated: activate)
        case "record-gif": coordinator.perform(.recordGIF, userInitiated: activate)
        case "stop-recording": coordinator.perform(.stopRecording, userInitiated: activate)
        case "open-history": coordinator.perform(.openHistory, userInitiated: activate)
        case "open-settings": coordinator.perform(.openSettings, userInitiated: activate)
        case "annotate": coordinator.perform(.openFile(fileURL("file")), userInitiated: activate)
        #if DEBUG
        case "capture-rect":
            captureRect(
                x: value("x"), y: value("y"), w: value("w"), h: value("h"),
                action: value("action") ?? "qao", out: fileURL("out"), activate: activate
            )
        case "debug/open-editor":
            guard let capture = loadCapture(fileURL("file")) else { return }
            coordinator.perform(.annotate(capture), userInitiated: activate)
        case "debug/show-qao":
            guard let capture = loadCapture(fileURL("file")) else { return }
            let hover = value("hover") == "1"
            QuickAccessController.shared.show(capture, forceHover: hover, previewProgress: value("progress").flatMap(Double.init))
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
        case "debug/fake-recording":
            RecordingController.shared.debugFakeRecording(seconds: value("seconds").flatMap(Int.init) ?? 75)
        case "debug/countdown":
            guard let x = value("x").flatMap(Double.init), let y = value("y").flatMap(Double.init),
                  let w = value("w").flatMap(Double.init), let h = value("h").flatMap(Double.init) else { return }
            DebugRecording.showCountdown(rect: CGRect(x: x, y: y, width: w, height: h), number: value("n").flatMap(Int.init) ?? 3)
        case "debug/synthetic-video":
            syntheticVideo(seconds: value("seconds").flatMap(Double.init) ?? 2, gif: value("gif") == "1", hover: value("hover") == "1", progress: value("progress").flatMap(Double.init), out: fileURL("out"))
        #endif
        default:
            Logger.pellicle.error("Unknown URL route \(route, privacy: .public)")
        }
    }

    private static func automationAllowed(_ route: String) -> Bool {
        if SettingsStore.shared.allowURLAutomation { return true }
        Logger.pellicle.error("Ignored \(route, privacy: .public): URL automation is off in Settings")
        return false
    }

    #if DEBUG
    private static func loadCapture(_ url: URL?) -> Capture? {
        guard let url, let capture = Capture(contentsOf: url) else {
            Logger.pellicle.error("Couldn't load image \(url?.path ?? "(none)", privacy: .public)")
            return nil
        }
        return capture
    }

    private static func syntheticVideo(seconds: Double, gif: Bool, hover: Bool, progress: Double?, out: URL?) {
        Task {
            let url = RecordingController.recordingsDirectory.appendingPathComponent("Synthetic \(Int(Date().timeIntervalSince1970)).mp4")
            do {
                try await DebugRecording.makeSyntheticVideo(seconds: seconds, to: url)
                if let out {
                    try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: out)
                    try FileManager.default.copyItem(at: url, to: out)
                }
                QuickAccessController.shared.show(Capture(kind: .video(url, gifURL: nil)), forceHover: hover, convertToGIF: gif, previewProgress: progress)
            } catch {
                Logger.pellicle.error("synthetic video failed: \(error.localizedDescription, privacy: .public)")
            }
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
