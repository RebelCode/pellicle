#if DEBUG
import Annotation
import AppKit
import OSLog
import Utilities

/// Debug routes that put annotated captures in History and reopen them through the same calls History makes.
enum DocumentsDebug {
    /// The first file goes into History with the demo annotations saved for it, the rest go in plain. show is
    /// history, editor or menu; the editor opens from what was saved to disk, not from this session's copy.
    static func seedAnnotated(files: [URL], show: String, size: CGSize?, out: URL?) {
        let store = HistoryStore.shared
        let captures = files.enumerated().compactMap { index, url in
            Capture(contentsOf: url).map { Capture(kind: $0.kind, createdAt: Date().addingTimeInterval(-Double(index) * 1_800)) }
        }
        guard let annotated = captures.first, let image = annotated.image else {
            Logger.pellicle.error("history-annotated needs at least one image file")
            return
        }
        captures.reversed().forEach(store.add)
        Task {
            guard await wait({ store.record(for: annotated.id) }) != nil else {
                Logger.pellicle.error("history-annotated: record never appeared")
                return
            }
            let document = EditorDemo.document(from: AnnotationDocument(image: image, scale: annotated.scale))
            guard let rendered = AnnotationRenderer.render(document, baseImage: image) else { return }
            EditableDocuments.shared.save(document, rendered: rendered, baseImage: image, for: annotated)
            guard let record = await wait({ store.record(for: annotated.id).flatMap { $0.editedAt == nil ? nil : $0 } }) else {
                Logger.pellicle.error("history-annotated: annotations were never saved")
                return
            }
            EditableDocuments.shared.debugForgetSession()
            switch show {
            case "editor":
                open(record, size: size)
            case "menu":
                let text = StatusMenu().describe()
                if let out { try? text.write(to: out, atomically: true, encoding: .utf8) }
            default:
                HistoryWindowController.show(sendToBack: true)
            }
        }
    }

    /// Opens the History record at index in the editor, as a double-click in History does.
    static func openRecord(index: Int, size: CGSize?) {
        let store = HistoryStore.shared
        store.load()
        Task {
            guard await wait({ store.isLoaded ? true : nil }) != nil, store.records.indices.contains(index) else {
                Logger.pellicle.error("open-history: no record at \(index)")
                return
            }
            open(store.records[index], size: size)
        }
    }

    /// Opens the image in an editor with the demo annotations and saves it as a .pellicle document at out.
    static func saveDocument(file: URL?, out: URL?, size: CGSize?) {
        guard let capture = file.flatMap(Capture.init(contentsOf:)), let out,
              let editor = EditorWindowController.open(capture: capture, focus: false) else {
            Logger.pellicle.error("save-document needs file and out")
            return
        }
        editor.model.document = EditorDemo.document(from: editor.model.document)
        resize(editor, to: size)
        Logger.pellicle.info("save-document \(editor.saveDocument(to: out) ? "wrote" : "failed", privacy: .public) \(out.path, privacy: .public)")
    }

    private static func open(_ record: HistoryRecord, size: CGSize?) {
        guard let capture = HistoryStore.shared.capture(for: record),
              let editor = EditorWindowController.open(capture: capture, focus: false) else { return }
        resize(editor, to: size)
        Logger.pellicle.info("open-history items \(editor.model.document.items.count, privacy: .public)")
    }

    private static func resize(_ editor: EditorWindowController, to size: CGSize?) {
        guard let size, let window = editor.window else { return }
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
    }

    private static func wait<T>(_ body: () -> T?) async -> T? {
        for _ in 0..<60 {
            if let value = body() { return value }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return body()
    }
}
#endif
