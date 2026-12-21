import Annotation
import AppKit
import Imaging
import OSLog
import SwiftUI
import UniformTypeIdentifiers
import Utilities

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private static var openControllers: [EditorWindowController] = []
    private static let toolsItem = NSToolbarItem.Identifier("tools")
    private static let trailingItem = NSToolbarItem.Identifier("trailing")

    let model: EditorModel
    let canvas: EditorCanvasView
    private var pinRefresh: Task<Void, Never>?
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

    /// Opens an editor for an image capture with its saved annotations, or brings forward the editor it's already in.
    /// Without focus the window goes behind other windows and the app stays inactive.
    @discardableResult
    static func open(capture: Capture, focus: Bool = true) -> EditorWindowController? {
        if let open = openControllers.first(where: { $0.model.capture.id == capture.id }) {
            open.bringForward(focus: focus)
            return open
        }
        let name = capture.fileURL?.deletingPathExtension().lastPathComponent ?? OutputService.shared.baseName(for: capture)
        let restoration = EditableDocuments.shared.restoration(for: capture)
        guard let model = EditorModel(capture: capture, name: name, restoring: restoration) else {
            HUD.show("Only images can be annotated", symbol: "exclamationmark.triangle")
            return nil
        }
        return open(model, focus: focus)
    }

    /// Opens a .pellicle document with every annotation editable.
    @discardableResult
    static func open(documentAt url: URL, focus: Bool = true) -> EditorWindowController? {
        let url = url.standardizedFileURL
        if let open = openControllers.first(where: { $0.model.documentURL?.standardizedFileURL == url }) {
            open.bringForward(focus: focus)
            return open
        }
        let name = url.deletingPathExtension().lastPathComponent
        switch EditableDocuments.shared.readPackage(at: url) {
        case .success(let restoration):
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            let capture = Capture(kind: .image(restoration.baseImage, scale: restoration.document.scale), createdAt: modified)
            guard let model = EditorModel(capture: capture, name: name, restoring: restoration, documentURL: url) else { return nil }
            return open(model, focus: focus)
        case .failure(.newerVersion):
            HUD.show("\u{201C}\(name)\u{201D} needs a newer Pellicle", symbol: "exclamationmark.triangle")
        case .failure(.missingImage):
            HUD.show("The image in \u{201C}\(name)\u{201D} is missing", symbol: "exclamationmark.triangle")
        case .failure(.damaged):
            HUD.show("\u{201C}\(name)\u{201D} is damaged", symbol: "exclamationmark.triangle")
        }
        return nil
    }

    private static func open(_ model: EditorModel, focus: Bool) -> EditorWindowController {
        let controller = EditorWindowController(model: model)
        openControllers.append(controller)
        controller.present(focus: focus)
        return controller
    }

    private func bringForward(focus: Bool) {
        guard let window else { return }
        if focus {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderBack(nil)
        }
    }

    private init(model: EditorModel) {
        self.model = model
        canvas = EditorCanvasView(model: model)
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = model.name
        window.representedURL = model.documentURL
        window.subtitle = Self.subtitle(for: model)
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
            saveDocument: { [weak self] in self?.saveAsDocument() },
            done: { [weak self] in self?.done() },
            pin: { [weak self] in self?.pinImage() },
            fileForDragging: { [weak self] in self?.fileForDragging() },
            print: { [weak self] in self?.printImage() },
            zoom: { [weak self] command in self?.canvas.perform(command) },
            crop: { [weak self] command in
                switch command {
                case .apply: self?.canvas.applyCrop()
                case .cancel: self?.canvas.cancelCrop()
                case .aspect(let aspect): self?.canvas.setCropAspect(aspect)
                }
            }
        )
        window.contentView = NSHostingView(rootView: EditorContentView(model: model, canvas: canvas, actions: actions))
        observeDocument()
    }

    private static func subtitle(for model: EditorModel) -> String {
        let size = model.pixelSize
        return Dimensions.pixels(Int(size.width), Int(size.height)) + " px"
    }

    /// Keeps the subtitle's pixel size and the close button's unsaved dot in step with the document.
    private func observeDocument() {
        withObservationTracking {
            _ = model.document
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.window?.subtitle = Self.subtitle(for: self.model)
                self.window?.isDocumentEdited = self.model.hasUnexportedChanges
                self.schedulePinRefresh()
                self.observeDocument()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func present(focus: Bool) {
        guard let window else { return }
        let visible = Displays.screenUnderMouse().visibleFrame
        let size = AnnotationRenderer.layout(for: model.document).canvasSize
        let width = min(max(size.width + 48, window.minSize.width), visible.width * 0.85)
        let height = min(max(size.height + 200, window.minSize.height), visible.height * 0.85)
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
            item.view = NSHostingView(rootView: EditorTrailingBar(
                model: model,
                turn: { [weak self] turn in self?.canvas.turn(turn) },
                share: { [weak self] view in self?.share(from: view) }
            ))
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

        if window?.firstResponder is NSText, ["d", "[", "]", "{", "}"].contains(key) { return false }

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
        case ([.command, .option], "s"):
            saveAsDocument()
        case ([.command], "p"):
            printImage()
        case ([.command], "c"):
            if model.selectedIDs.isEmpty { copyImage() } else { model.copySelection() }
        case ([.command, .shift], "c"):
            copyImage()
        case ([.command], "x"):
            model.cutSelection()
        case ([.command], "v"):
            model.paste()
        case ([.command], "d"):
            model.duplicateSelection()
        case ([.command], "a"):
            model.selectAll()
        case ([.command], "]"):
            model.arrangeSelection(.forward)
        case ([.command], "["):
            model.arrangeSelection(.backward)
        case ([.command, .shift], "]"), ([.command, .shift], "}"):
            model.arrangeSelection(.front)
        case ([.command, .shift], "["), ([.command, .shift], "{"):
            model.arrangeSelection(.back)
        case ([.command], "="), ([.command], "+"), ([.command, .shift], "="), ([.command, .shift], "+"):
            canvas.perform(.zoomIn)
        case ([.command], "-"):
            canvas.perform(.zoomOut)
        case ([.command], "l"):
            canvas.turn(.rotateLeft)
        case ([.command], "r"):
            canvas.turn(.rotateRight)
        case ([.command], "0"):
            canvas.perform(.fit)
        case ([.command], "1"):
            canvas.perform(.actualSize)
        case ([.command, .option], "r"):
            model.showsResize.toggle()
        case ([.command, .option], "i"):
            withAnimation(.snappy(duration: 0.22)) { model.sidebar = model.sidebar == .inspector ? nil : .inspector }
        case ([.command, .option], "p"):
            pinImage()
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

    /// Every way the image leaves the editor goes through here, and keeps the annotations for reopening.
    private func exportCapture() -> Capture? {
        canvas.endTextEditing()
        if model.tool == .crop { canvas.applyCrop() }
        guard let capture = model.exportCapture(), let rendered = capture.image else {
            HUD.show("Couldn't render the image", symbol: "exclamationmark.triangle")
            return nil
        }
        EditableDocuments.shared.save(model.document, rendered: rendered, baseImage: model.baseImage, for: model.capture)
        window?.isDocumentEdited = false
        return capture
    }

    /// Pins the image as it stands. The pin keeps following this editor: every edit shows on it as you make it.
    func pinImage() {
        guard let exported = exportCapture(), let image = exported.image else { return }
        var capture = Capture(id: model.capture.id, kind: .image(image, scale: exported.scale), sourceRect: model.document.isPlain ? model.capture.sourceRect : nil, createdAt: model.capture.createdAt)
        capture.isWindow = model.capture.isWindow
        PinController.shared.pinOrUpdate(capture: capture)
    }

    /// Renders the document onto this capture's pins a moment after the last change, so they follow along.
    private func schedulePinRefresh() {
        pinRefresh?.cancel()
        guard PinController.shared.hasPin(for: model.capture.id) else { return }
        pinRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self, let image = model.exportImage() else { return }
            PinController.shared.updatePins(for: model.capture.id, image: image, scale: model.document.scale)
        }
    }

    func copyImage() {
        guard let capture = exportCapture() else { return }
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
    }

    /// False when nothing was written, which leaves the changes counted as unsaved.
    @discardableResult
    func save() -> Bool {
        if let documentURL = model.documentURL {
            return saveDocument(to: documentURL)
        }
        let lastExported = model.exportedDocument
        guard let capture = exportCapture() else { return false }
        do {
            let url = try OutputService.shared.save(capture)
            HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
            return true
        } catch {
            model.exportedDocument = lastExported
            window?.isDocumentEdited = model.hasUnexportedChanges
            Logger.pellicle.error("Editor save failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn't save the image", symbol: "exclamationmark.triangle")
            return false
        }
    }

    func saveAs() {
        guard let window, let capture = exportCapture() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = ImageFormat.allCases.map(\.utType)
        panel.canCreateDirectories = true
        panel.directoryURL = SettingsStore.shared.saveFolder
        panel.nameFieldStringValue = OutputService.shared.baseName(for: capture) + "." + SettingsStore.shared.imageFormat.fileExtension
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

    func saveAsDocument() {
        guard let window else { return }
        canvas.endTextEditing()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pellicleDocument]
        panel.canCreateDirectories = true
        panel.directoryURL = model.documentURL?.deletingLastPathComponent() ?? SettingsStore.shared.saveFolder
        panel.nameFieldStringValue = model.name + "." + PellicleDocumentPackage.fileExtension
        panel.message = "A Pellicle document keeps every annotation editable."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.saveDocument(to: url)
        }
    }

    @discardableResult
    func saveDocument(to url: URL) -> Bool {
        let lastExported = model.exportedDocument
        guard exportCapture() != nil else { return false }
        do {
            try EditableDocuments.shared.writePackage(model.document, baseImage: model.baseImage, to: url)
        } catch {
            model.exportedDocument = lastExported
            window?.isDocumentEdited = model.hasUnexportedChanges
            Logger.pellicle.error("Saving the document failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn't save the document", symbol: "exclamationmark.triangle")
            return false
        }
        model.documentURL = url
        model.name = url.deletingPathExtension().lastPathComponent
        window?.title = model.name
        window?.representedURL = url
        HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
        return true
    }

    func done() {
        copyImage()
        window?.close()
    }

    func share(from view: NSView) {
        guard let url = fileForDragging() else { return }
        Sharing.show([url], from: view, upload: { [weak self] in self?.upload(url) })
    }

    /// Uploads the image as it stands in the editor, annotations and all, and copies the link.
    func upload(_ file: URL) {
        UploadController.shared.upload(file: file, historyID: model.capture.id, name: model.name)
    }

    func printImage() {
        guard let capture = exportCapture() else { return }
        ImagePrinter.print(capture, title: model.name, from: window)
    }

    func fileForDragging() -> URL? {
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

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.endTextEditing()
        guard model.hasUnexportedChanges else { return true }
        let alert = NSAlert()
        if model.documentURL != nil {
            alert.messageText = "Save the changes to \u{201C}\(model.name)\u{201D}?"
            alert.informativeText = "Your changes will be lost if you don't save them."
        } else {
            alert.messageText = "Save the annotated image?"
            alert.informativeText = "Your changes haven't been copied, saved or dragged out yet."
        }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let discard = alert.addButton(withTitle: "Don't Save")
        discard.hasDestructiveAction = true
        alert.beginSheetModal(for: sender) { [weak self] response in self?.closeSheetEnded(response) }
        return false
    }

    func closeSheetEnded(_ response: NSApplication.ModalResponse) {
        switch response {
        case .alertFirstButtonReturn:
            if save() { window?.close() }
        case .alertThirdButtonReturn:
            window?.close()
        default:
            break
        }
    }

    func windowWillClose(_ notification: Notification) {
        canvas.endTextEditing()
        pinRefresh?.cancel()
        // Closing without saving takes the live edits back off the pins, to what was last handed out.
        if model.hasUnexportedChanges, PinController.shared.hasPin(for: model.capture.id) {
            let kept = model.exportedDocument
            if let image = AnnotationRenderer.render(kept, baseImage: model.baseImage) {
                PinController.shared.updatePins(for: model.capture.id, image: image, scale: kept.scale)
            }
        }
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
        if event.type == .keyDown || (event.type == .keyUp && event.keyCode == 49), let canvas, firstResponder !== canvas,
           !(firstResponder is NSTextView), event.modifierFlags.intersection([.command, .control]).isEmpty {
            if event.type == .keyDown { canvas.keyDown(with: event) } else { canvas.keyUp(with: event) }
            return
        }
        super.sendEvent(event)
    }
}
