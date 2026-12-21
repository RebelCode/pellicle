#if DEBUG
import Annotation
import AppKit
import Naming
import OSLog

/// Opens the video editor on a file or a generated clip, posed in a given state for screenshots, or runs an export headless.
enum VideoEditorDebug {
    static let parameters = [
        "seconds", "w", "h", "audio", "appearance", "format", "codec", "quality", "short", "gifFPS", "gifWidth",
        "muted", "volume", "in", "out", "at", "size", "rate", "drag", "exporting", "options", "export", "cancelAfter",
        "backdrop", "bg", "padding", "radius", "shadow", "aspect", "panel",
    ]

    /// export names the file to write; out is the window-free counterpart of the trim end, so it can't double as the path.
    static func run(parameters: [String: String], file: URL?, export exportURL: URL?) {
        let value: (String) -> String? = { parameters[$0] }
        Task {
            let url: URL
            if let file {
                url = file
            } else {
                let name = FilenameTemplate(SettingsStore.shared.filenameTemplate).expand(date: fixtureDate)
                url = RecordingController.recordingsDirectory.appendingPathComponent(name).appendingPathExtension("mp4")
                do {
                    try await DebugRecording.makeSyntheticVideo(
                        seconds: value("seconds").flatMap(Double.init) ?? 8, to: url,
                        size: CGSize(width: value("w").flatMap(Double.init) ?? 1440, height: value("h").flatMap(Double.init) ?? 900),
                        audio: value("audio") == "1", scene: true
                    )
                } catch {
                    Logger.pellicle.error("video-editor: synthetic video failed \(error.localizedDescription, privacy: .public)")
                    return
                }
            }
            switch value("appearance") {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
            if let exportURL {
                await export(url: url, value: value, out: exportURL)
            } else {
                await show(url: url, value: value)
            }
        }
    }

    /// The fixture is named as a recording taken at this moment would be.
    private static var fixtureDate: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 10, minute: 24, second: 3)) ?? Date()
    }

    private static func configure(_ model: VideoEditorModel, value: (String) -> String?) {
        if let format = value("format").flatMap(VideoExportFormat.init(rawValue:)) { model.format = format }
        if let codec = value("codec").flatMap(RecordingCodec.init(rawValue:)) { model.codec = codec }
        if let quality = value("quality").flatMap(VideoQuality.init(rawValue:)) { model.quality = quality }
        if let side = value("short").flatMap(Int.init) { model.shortSide = side }
        if let fps = value("gifFPS").flatMap(Int.init) { model.gifFPS = fps }
        if let width = value("gifWidth").flatMap(Int.init) { model.gifWidth = width }
        if value("muted") == "1" { model.isMuted = true }
        if let volume = value("volume").flatMap(Float.init) { model.volume = volume }
        configureBackdrop(model, value: value)
        if let start = value("in").flatMap(Double.init) { model.setTrimStart(start * model.duration) }
        if let end = value("out").flatMap(Double.init) { model.setTrimEnd(end * model.duration) }
        model.seek(to: model.trim.clamp((value("at").flatMap(Double.init) ?? 0) * model.duration))
    }

    /// backdrop=1 or any backdrop field turns it on; bg is gradient:N, solid:N, wallpaper:id or balanced.
    private static func configureBackdrop(_ model: VideoEditorModel, value: (String) -> String?) {
        var style = model.backdrop
        if let spec = value("bg") {
            let parts = spec.split(separator: ":").map(String.init)
            let index = parts.count == 2 ? Int(parts[1]) : nil
            switch parts.first ?? "" {
            case "balanced": style.background = .balanced
            case "wallpaper" where parts.count == 2: style.background = .wallpaper(parts[1])
            case "gradient": if let index, BeautifyStyle.gradients.indices.contains(index) { style.background = BeautifyStyle.gradients[index] }
            case "solid": if let index, BeautifyStyle.solids.indices.contains(index) { style.background = BeautifyStyle.solids[index] }
            default: break
            }
        }
        if let padding = value("padding").flatMap(Double.init) { style.padding = padding }
        if let radius = value("radius").flatMap(Double.init) { style.cornerRadius = radius }
        if let shadow = value("shadow") { style.shadow = shadow == "1" }
        if let aspect = value("aspect").flatMap(BeautifyStyle.Aspect.init) { style.aspect = aspect }
        let touched = ["backdrop", "bg", "padding", "radius", "shadow", "aspect"].contains { value($0) != nil }
        if touched { style.enabled = value("backdrop") != "0" }
        model.backdrop = style
        if value("panel") == "1" { model.showsBackdropPanel = true }
    }

    private static func show(url: URL, value: (String) -> String?) async {
        guard let editor = await VideoEditorWindowController.open(url: url, createdAt: fixtureDate, focus: false) else { return }
        let model = editor.model
        configure(model, value: value)
        if let size = value("size")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2, let window = editor.window {
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: size[0], height: size[1])), display: true)
        }
        try? await Task.sleep(for: .milliseconds(400))
        if let rate = value("rate").flatMap(Float.init) { model.play(rate: rate) }
        if let drag = value("drag") { editor.timeline.debugShowDrag(drag) }
        if let progress = value("exporting").flatMap(Double.init) { model.debugShowExportProgress(progress) }
        if value("options") == "1" { model.showsExportOptions = true }
        Logger.pellicle.info("video-editor window \(editor.window?.windowNumber ?? 0)")
    }

    private static func export(url: URL, value: (String) -> String?, out: URL) async {
        guard let editor = await VideoEditorWindowController.open(url: url, focus: false) else { return }
        configure(editor.model, value: value)
        let started = Date()
        let model = editor.model
        let task = Task { await model.debugExport(to: out) }
        if let cancelAfter = value("cancelAfter").flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(cancelAfter))
            task.cancel()
        }
        let ok = await task.value
        let leftovers = (try? FileManager.default.subpathsOfDirectory(atPath: OutputService.shared.cacheDirectory.appendingPathComponent("Exports").path))?
            .filter { $0.hasSuffix(".mp4") || $0.hasSuffix(".gif") } ?? []
        let line = (ok ? "OK \(String(format: "%.2f", Date().timeIntervalSince(started)))s" : "FAILED") + " cache=\(leftovers.count)"
        try? line.write(to: out.appendingPathExtension("result"), atomically: true, encoding: .utf8)
        Logger.pellicle.info("video-editor export \(line, privacy: .public)")
    }
}
#endif
