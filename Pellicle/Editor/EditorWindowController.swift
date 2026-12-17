import Annotation
import AppKit
import Imaging
import OSLog
import SwiftUI
import UniformTypeIdentifiers

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private static var openControllers: [EditorWindowController] = []
    private static let toolsItem = NSToolbarItem.Identifier("tools")
    private static let trailingItem = NSToolbarItem.Identifier("trailing")

    let model: EditorModel
    let canvas: EditorCanvasView
    #if DEBUG
    /// Stands in for the key window in self-tests, which run with Pellicle inactive.
    static weak var debugFrontmost: EditorWindowController?
    #endif

    /// The model of the editor window in front, which colour panel changes go to.
    static var frontmostModel: EditorModel? {
        #if DEBUG
        if let debugFrontmost { return debugFrontmost.model }
        #endif
        return openControllers.first { $0.window?.isMainWindow == true || $0.window?.isKeyWindow == true }?.model
    }

    /// Opens an editor for an image capture. Without focus the window goes behind other windows and the app stays inactive.
    @discardableResult
    static func open(capture: Capture, focus: Bool = true) -> EditorWindowController? {
        guard let model = EditorModel(capture: capture) else {
            HUD.show("Only images can be annotated", symbol: "exclamationmark.triangle")
            return nil
        }
        let controller = EditorWindowController(model: model)
        openControllers.append(controller)
        controller.present(focus: focus)
        return controller
    }

    private init(model: EditorModel) {
        self.model = model
        canvas = EditorCanvasView(model: model)
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "Annotate"
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 820, height: 520)
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self
        window.canvas = canvas
        window.keyEquivalentHandler = { [weak self] event in self?.handleKeyEquivalent(event) ?? false }

        let toolbar = NSToolbar(identifier: "PellicleEditor")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [Self.toolsItem]
        window.toolbar = toolbar

        let actions = EditorActions(
            copy: { [weak self] in self?.copyImage() },
            save: { [weak self] in self?.save() },
            saveAs: { [weak self] in self?.saveAs() },
            done: { [weak self] in self?.done() },
            fileForDragging: { [weak self] in self?.fileForDragging() }
        )
        window.contentView = NSHostingView(rootView: EditorContentView(model: model, canvas: canvas, actions: actions))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func present(focus: Bool) {
        guard let window else { return }
        let visible = Displays.screenUnderMouse().visibleFrame
        let size = model.document.size
        let width = min(max(size.width + 80, window.minSize.width), visible.width * 0.85)
        let height = min(max(size.height + 220, window.minSize.height), visible.height * 0.85)
        window.setFrame(NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height).integral, display: false)
        if focus {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(canvas)
        } else {
            window.orderBack(nil)
        }
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.toolsItem, .flexibleSpace, Self.trailingItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case Self.toolsItem:
            item.view = NSHostingView(rootView: EditorToolsBar(model: model))
            item.label = "Tools"
        case Self.trailingItem:
            item.view = NSHostingView(rootView: EditorTrailingBar(model: model))
            item.label = "Edit"
        default:
            return nil
        }
        return item
    }

    // MARK: Keys

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }

        if let textView = window?.firstResponder as? NSTextView {
            switch (flags, key) {
            case ([.command], "c"): return NSApp.sendAction(#selector(NSText.copy(_:)), to: textView, from: self)
            case ([.command], "x"): return NSApp.sendAction(#selector(NSText.cut(_:)), to: textView, from: self)
            case ([.command], "v"): return NSApp.sendAction(#selector(NSText.paste(_:)), to: textView, from: self)
            case ([.command], "a"): return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: textView, from: self)
            case ([.command], "z"):
                textView.undoManager?.undo()
                return true
            case ([.command, .shift], "z"):
                textView.undoManager?.redo()
                return true
            case ([.command], "\r"):
                canvas.endTextEditing()
                return true
            default:
                break
            }
        }

        switch (flags, key) {
        case ([.command], "z"):
            canvas.endTextEditing()
            model.undo()
        case ([.command, .shift], "z"):
            canvas.endTextEditing()
            model.redo()
        case ([.command], "s"):
            save()
        case ([.command, .shift], "s"):
            saveAs()
        case ([.command, .shift], "c"), ([.command], "c"):
            copyImage()
        case ([.command], "w"):
            window?.performClose(nil)
        case ([.command], "\r"):
            done()
        default:
            return false
        }
        return true
    }

    // MARK: Actions

    private func exportCapture() -> Capture? {
        canvas.endTextEditing()
        if model.tool == .crop { canvas.applyCrop() }
        guard let capture = model.exportCapture() else {
            HUD.show("Couldn't render the image", symbol: "exclamationmark.triangle")
            return nil
        }
        return capture
    }

    func copyImage() {
        guard let capture = exportCapture() else { return }
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
    }

    func save() {
        guard let capture = exportCapture() else { return }
        do {
            let url = try OutputService.shared.save(capture)
            HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
        } catch {
            Logger.pellicle.error("Editor save failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn't save the image", symbol: "exclamationmark.triangle")
        }
    }

    func saveAs() {
        guard let window, let capture = exportCapture() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canCreateDirectories = true
        panel.directoryURL = SettingsStore.shared.saveFolder
        panel.nameFieldStringValue = OutputService.shared.baseName(for: capture) + ".png"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try OutputService.shared.save(capture, to: url)
                HUD.show("Saved", symbol: "checkmark.circle")
            } catch {
                Logger.pellicle.error("Editor save as failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't save the image", symbol: "exclamationmark.triangle")
            }
        }
    }

    func done() {
        copyImage()
        window?.close()
    }

    private func fileForDragging() -> URL? {
        guard let capture = exportCapture() else { return nil }
        let folder = OutputService.shared.cacheDirectory.appendingPathComponent("Editor-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(OutputService.shared.baseName(for: capture)).appendingPathExtension("png")
        do {
            return try OutputService.shared.save(capture, to: url)
        } catch {
            HUD.show("Couldn't prepare the file", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    func windowWillClose(_ notification: Notification) {
        canvas.endTextEditing()
        model.colorPanelTarget = nil
        Self.openControllers.removeAll { $0 === self }
        if Self.openControllers.isEmpty { ColorPanelBridge.shared.disconnect() }
    }
}

final class EditorWindow: NSWindow {
    weak var canvas: EditorCanvasView?
    var keyEquivalentHandler: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalentHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// Plain keys drive the canvas (tool letters, Delete, Return, Esc) even when a toolbar control holds focus.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let canvas, firstResponder !== canvas, !(firstResponder is NSTextView),
           event.modifierFlags.intersection([.command, .control]).isEmpty {
            canvas.keyDown(with: event)
            return
        }
        super.sendEvent(event)
    }
}
