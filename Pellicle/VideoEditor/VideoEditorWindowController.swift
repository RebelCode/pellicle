import AppKit
import OSLog
import SwiftUI
import Trimming
import UniformTypeIdentifiers

final class VideoEditorWindowController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [VideoEditorWindowController] = []
    /// Recordings still loading, so a second open while the first is loading joins it instead of making a second window.
    private static var opening: [URL: Task<VideoEditorWindowController?, Never>] = [:]

    let model: VideoEditorModel
    let timeline: VideoTimelineView
    let zoomLane: ZoomLaneView

    /// Opens the editor for a recording, or brings back the one already editing it. Without focus the window goes behind other windows.
    @discardableResult
    static func open(url: URL, createdAt: Date = Date(), focus: Bool = true) async -> VideoEditorWindowController? {
        if let existing = openControllers.first(where: { $0.model.url == url }) {
            existing.present(focus: focus)
            return existing
        }
        let loading = opening[url] ?? Task {
            defer { opening[url] = nil }
            do {
                let controller = VideoEditorWindowController(model: try await VideoEditorModel.load(url: url, createdAt: createdAt))
                openControllers.append(controller)
                return controller
            } catch {
                Logger.pellicle.error("Video editor couldn't open \(url.path, privacy: .private): \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't open the recording", symbol: "exclamationmark.triangle")
                return nil
            }
        }
        opening[url] = loading
        let controller = await loading.value
        controller?.present(focus: focus)
        return controller
    }

    /// An open editor plays or exports from something inside folder, such as the original in a motion folder.
    static func isPlaying(from folder: URL) -> Bool {
        let prefix = folder.standardizedFileURL.path + "/"
        return openControllers.contains { $0.model.sourceURL.standardizedFileURL.path.hasPrefix(prefix) }
    }

    private init(model: VideoEditorModel) {
        self.model = model
        timeline = VideoTimelineView(model: model)
        zoomLane = ZoomLaneView(model: model)
        let window = VideoEditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = model.url.deletingPathExtension().lastPathComponent
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 760, height: 480)
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self
        window.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }

        let actions = VideoEditorActions(
            copy: { [weak self] in self?.model.export(.copy) },
            save: { [weak self] in self?.model.export(.save) },
            saveAs: { [weak self] in self?.saveAs() },
            done: { [weak self] in self?.done() }
        )
        window.contentView = NSHostingView(rootView: VideoEditorView(model: model, timeline: timeline, zoomLane: zoomLane, actions: actions))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func present(focus: Bool) {
        guard let window else { return }
        if !window.isVisible {
            window.setFrame(initialFrame(), display: false)
        }
        if focus {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderBack(nil)
        }
    }

    /// Big enough to show the video at its own size when the screen allows, never narrower than the controls need.
    private func initialFrame() -> NSRect {
        let screen = Displays.screenUnderMouse()
        let visible = screen.visibleFrame
        let chrome = NSSize(width: 48, height: 222 + VideoEditorView.zoomLaneSpace)
        let aspect = model.pixelSize.width / max(model.pixelSize.height, 1)
        let maxStage = NSSize(width: visible.width * 0.85 - chrome.width, height: visible.height * 0.85 - chrome.height)
        var stage = NSSize(width: model.pixelSize.width / screen.backingScaleFactor, height: model.pixelSize.height / screen.backingScaleFactor)
        let fit = min(1, maxStage.width / stage.width, maxStage.height / stage.height)
        stage = NSSize(width: stage.width * fit, height: stage.height * fit)
        let minStageWidth = 900 - chrome.width
        if stage.width < minStageWidth {
            stage = NSSize(width: minStageWidth, height: min(minStageWidth / aspect, maxStage.height))
        }
        let size = NSSize(width: stage.width + chrome.width, height: max(stage.height + chrome.height, window?.minSize.height ?? 0))
        return NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height).integral
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (flags, key) {
        case ([.command], "z") where !model.isExporting: model.undo()
        case ([.command, .shift], "z") where !model.isExporting: model.redo()
        case ([.command], "s"): model.export(.save)
        case ([.command, .shift], "s"): saveAs()
        case ([.command], "c"): model.export(.copy)
        case ([.command], "."): model.cancelExport()
        case ([.command], "w"): window?.performClose(nil)
        case ([.command], "\r"): done()
        default:
            if event.keyCode == 53 && model.isExporting {
                model.cancelExport()
                return true
            }
            guard flags.subtracting(.shift).isEmpty, !model.isExporting else { return false }
            return handlePlainKey(event, shift: flags.contains(.shift), key: key)
        }
        return true
    }

    private func handlePlainKey(_ event: NSEvent, shift: Bool, key: String) -> Bool {
        switch event.keyCode {
        case 49: model.togglePlayback()
        case 123: shift ? model.jump(seconds: -1) : model.step(frames: -1)
        case 124: shift ? model.jump(seconds: 1) : model.step(frames: 1)
        case 51, 117:
            guard let id = model.selectedZoomID else { return false }
            model.removeZoom(id)
        case 53:
            guard model.selectedZoomID != nil else { return false }
            model.selectedZoomID = nil
        case 126, 115: model.seek(to: model.trim.start)
        case 125, 119: model.seek(to: model.trim.end)
        default:
            switch key {
            case "k": model.pause()
            case "j": model.shuttle(forward: false)
            case "l": model.shuttle(forward: true)
            case "i": model.markIn()
            case "o": model.markOut()
            case "m" where model.hasAudio: model.isMuted.toggle()
            case "z":
                model.pause()
                if model.addZoom(at: model.currentTime) == nil { NSSound.beep() }
            default: return false
            }
        }
        return true
    }

    // MARK: Actions

    /// Copies what the editor would export, then closes once it's on the clipboard.
    private func done() {
        model.export(.copy) { [weak self] in self?.window?.close() }
    }

    private func saveAs() {
        guard let window, !model.isExporting else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [model.format == .gif ? .gif : .mpeg4Movie]
        panel.canCreateDirectories = true
        panel.directoryURL = SettingsStore.shared.saveFolder
        let base = OutputService.shared.baseName(for: Capture(kind: .video(model.url, gifURL: nil), createdAt: model.createdAt))
        panel.nameFieldStringValue = base + "." + model.format.fileExtension
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.model.export(.saveAs(url))
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.tearDown()
        Self.openControllers.removeAll { $0 === self }
    }
}

final class VideoEditorWindow: NSWindow {
    var keyHandler: ((NSEvent) -> Bool)?

    /// Playback and trim keys work whichever control holds focus, except in a text field.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !(firstResponder is NSTextView), keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}
