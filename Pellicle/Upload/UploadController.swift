import AppKit
import OSLog
import Synchronization
import Upload
import Utilities

/// Uploads from wherever they're asked for (a Quick Access card, History, the editor, after a capture or a
/// link), shows the progress, copies the link and remembers it in History. A failure says why and offers Retry.
final class UploadController {
    static let shared = UploadController()

    private let service = UploadService.shared
    private var running: [UUID: Task<Void, Never>] = [:]

    /// Where links go: the clipboard, or a private pasteboard in quiet mode so self-tests leave the clipboard alone.
    static let pasteboard: NSPasteboard = QuietMode.isOn ? NSPasteboard(name: NSPasteboard.Name("com.rebelcode.pellicle.quiet.\(getpid())")) : .general

    #if DEBUG
    private(set) var debugLastLink: URL?
    private(set) var debugLastFailure: UploadFailure?
    private(set) var debugProgress: [Double] = []
    #endif

    func isUploading(_ id: UUID) -> Bool { running[id] != nil }

    func cancel(_ id: UUID) {
        running[id]?.cancel()
    }

    /// A capture as it stands: from its Quick Access card when it has one, so the card shows the progress.
    func upload(_ capture: Capture, dismissCard: Bool = false) {
        if let card = QuickAccessController.shared.cardView(for: capture.id) {
            upload(card: card, dismissWhenDone: dismissCard)
            return
        }
        start(id: capture.id, historyID: capture.id, name: Self.name(for: capture), file: { try OutputService.shared.fileForDragging(capture) }) { _ in }
    }

    func upload(card: QuickAccessView, dismissWhenDone: Bool) {
        let capture = card.capture
        guard running[capture.id] == nil else { return }
        card.beginUpload()
        start(
            id: capture.id, historyID: capture.id, name: Self.name(for: capture),
            file: { try OutputService.shared.fileForDragging(capture) },
            progress: { [weak card] in card?.showUploadProgress($0) }
        ) { [weak card] succeeded in
            card?.endUpload()
            if succeeded, dismissWhenDone { card?.panel?.dismiss(animated: true) }
        }
    }

    func upload(record: HistoryRecord, store: HistoryStore) {
        let name = store.flattenedCapture(for: record).map(Self.name(for:))
        start(id: record.id, historyID: record.id, name: name, file: { store.fileForDragging(record) }) { _ in }
    }

    /// A file that's already on disk, such as the editor's export or one a link names.
    func upload(file: URL, historyID: UUID?, name: String?) {
        start(id: historyID ?? UUID(), historyID: historyID, name: name, file: { file }) { _ in }
    }

    /// For an upload a link or another app started: the toast names the file and the storage, and nothing goes
    /// out unless its Upload button is clicked.
    func confirm(name: String, then run: @escaping () -> Void) {
        guard let destination = try? SettingsStore.shared.uploadDestination.resolve().get() else {
            run()
            return
        }
        HUD.show(
            "Upload \u{201C}\(name)\u{201D} to \(destination.host)?", symbol: Design.Symbol.upload, duration: 10,
            action: HUD.Action(title: "Upload", perform: run)
        )
    }

    func copyLink(_ link: URL) {
        let pasteboard = Self.pasteboard
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, .URL], owner: nil)
        pasteboard.setString(link.absoluteString, forType: .string)
        (link as NSURL).write(to: pasteboard)
    }

    private static func name(for capture: Capture) -> String {
        capture.fileURL?.deletingPathExtension().lastPathComponent ?? OutputService.shared.baseName(for: capture)
    }

    private func start(
        id: UUID, historyID: UUID?, name: String?, file: @escaping () throws -> URL, progress: (@MainActor (Double) -> Void)? = nil,
        finished: @escaping (Bool) -> Void
    ) {
        guard running[id] == nil else { return }
        if case .failure(let failure) = service.credentials() {
            report(failure) { self.start(id: id, historyID: historyID, name: name, file: file, progress: progress, finished: finished) }
            finished(false)
            return
        }
        let source: URL
        do {
            source = try file()
        } catch {
            report(.unreadable, retry: nil)
            finished(false)
            return
        }
        #if DEBUG
        debugProgress = []
        #endif
        if progress == nil { HUD.show("Uploading\u{2026}", symbol: Design.Symbol.upload, duration: 30) }
        let step = Throttle()
        let onProgress: @Sendable (Double) -> Void = { value in
            guard step.passes(value) else { return }
            Task { @MainActor in
                #if DEBUG
                UploadController.shared.debugProgress.append(value)
                #endif
                progress?(value)
            }
        }
        running[id] = Task {
            let result = await service.upload(file: source, name: name, progress: onProgress)
            running[id] = nil
            switch result {
            case .success(let uploaded):
                progress?(1)
                #if DEBUG
                debugLastLink = uploaded.link
                debugLastFailure = nil
                #endif
                copyLink(uploaded.link)
                if let historyID {
                    HistoryStore.shared.setUpload(HistoryUpload(link: uploaded.link.absoluteString, uploadedAt: Date(), expiresAt: uploaded.expiresAt), for: historyID)
                }
                let note = uploaded.expiresAt.map { " (works until \($0.formatted(date: .abbreviated, time: .shortened)))" } ?? ""
                HUD.show("Link copied\(note)", symbol: Design.Symbol.link, action: HUD.Action(title: "Open") { NSWorkspace.shared.open(uploaded.link) })
                finished(true)
            case .failure(.cancelled):
                HUD.show("Upload cancelled", symbol: Design.Symbol.upload)
                finished(false)
            case .failure(let failure):
                self.report(failure) { self.start(id: id, historyID: historyID, name: name, file: file, progress: progress, finished: finished) }
                finished(false)
            }
        }
    }

    private func report(_ failure: UploadFailure, retry: (() -> Void)?) {
        #if DEBUG
        debugLastFailure = failure
        #endif
        Logger.pellicle.error("Upload failed: \(failure.message, privacy: .public)")
        let action: HUD.Action?
        if failure.needsSettings {
            action = HUD.Action(title: "Settings") { SettingsWindowController.show(tab: .upload) }
        } else {
            action = retry.map { HUD.Action(title: "Retry", perform: $0) }
        }
        HUD.show("Couldn\u{2019}t upload: \(failure.message)", symbol: "exclamationmark.triangle", duration: 6, action: action)
    }

    /// Lets progress through in steps of 2%, and always the end, so a fast upload doesn't flood the main thread.
    private nonisolated final class Throttle: Sendable {
        private let last = Mutex(-1.0)

        func passes(_ value: Double) -> Bool {
            last.withLock { last in
                guard value >= 1 || value - last >= 0.02 else { return false }
                last = value
                return true
            }
        }
    }
}
