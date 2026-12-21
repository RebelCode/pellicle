import AVFoundation
import Annotation
import AppKit
import ImageIO
import Imaging
import Observation
import OSLog
import UniformTypeIdentifiers
import Utilities

@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var records: [HistoryRecord] = []
    private(set) var isLoaded = false
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var isIndexing = false
    @ObservationIgnored private var fileWork: Task<Void, Never>?
    @ObservationIgnored private var pruneTimer: Timer?
    /// Upload links for captures whose History entry is still being written.
    @ObservationIgnored private var pendingUploads: [UUID: HistoryUpload] = [:]
    @ObservationIgnored let directory: URL

    init() {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["PELLICLE_HISTORY_DIR"], !override.isEmpty {
            directory = URL(fileURLWithPath: override, isDirectory: true)
            return
        }
        #endif
        if let quiet = QuietMode.directory("History") {
            directory = quiet
            return
        }
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pellicle/History", isDirectory: true)
    }

    /// Reads the records off the main thread; isLoaded turns true when they are in.
    func load() {
        _ = loading()
        guard pruneTimer == nil else { return }
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { HistoryStore.shared.prune() }
        }
    }

    private func loading() -> Task<Void, Never> {
        if let loadTask { return loadTask }
        let directory = directory
        let task = Task {
            let found = await Task.detached(priority: .userInitiated) { Self.readRecords(in: directory) }.value
            let known = Set(records.map(\.id))
            records = (records + found.filter { !known.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
            isLoaded = true
            prune()
            indexText()
        }
        loadTask = task
        return task
    }

    /// Adds a file opened in Pellicle, once: opening it again unchanged finds the entry made the first time.
    /// Returns the capture with that entry's id, so annotations made in the editor are stored with it.
    func addOpened(_ capture: Capture, from url: URL) async -> Capture {
        guard SettingsStore.shared.historyLimit > 0 else { return capture }
        await loading().value
        let path = url.standardizedFileURL.path
        // Read from the file system each time: a URL caches its resource values, which would hide a later edit.
        let modifiedAt = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if let existing = HistoryPolicy.record(openedFrom: path, modifiedAt: modifiedAt, in: records) {
            return Capture(id: existing.id, kind: capture.kind, fileURL: capture.fileURL, sourceRect: capture.sourceRect, createdAt: existing.createdAt)
        }
        add(capture, openedFrom: (path, modifiedAt))
        return capture
    }

    func add(_ capture: Capture) {
        add(capture, openedFrom: nil)
    }

    func add(_ capture: Capture, openedFrom opened: (path: String, modifiedAt: Date?)?) {
        guard SettingsStore.shared.historyLimit > 0 else { return }
        load()
        let source: Source
        switch capture.kind {
        case .image(let image, let scale):
            // A preset rendered into the capture is kept as its style, so History reopens the image as taken.
            source = .image(capture.unstyled?.image ?? image, scale: scale)
        case .video(let video, let gif): source = .video(gif ?? video)
        }
        let styledDocument = capture.unstyled.flatMap { unstyled -> (Data, CGImage)? in
            guard let styled = capture.image else { return nil }
            var document = AnnotationDocument(image: unstyled.image, scale: capture.scale)
            document.style = unstyled.style
            return (try? EditableDocument.encode(document)).map { ($0, styled) }
        }
        let directory = directory
        let id = capture.id
        let createdAt = capture.createdAt
        // A recording's edit data lives with History's copy only; the files it was delivered as find it from here.
        let copies: [String]?
        let deliveredSidecar: URL?
        if case .video(let video, nil) = capture.kind {
            copies = [video, capture.fileURL].compactMap { $0?.standardizedFileURL.path }
            let beside = MotionSidecar.folder(for: video)
            let delivered = video.standardizedFileURL.deletingLastPathComponent() == RecordingController.recordingsDirectory.standardizedFileURL
            deliveredSidecar = delivered && FileManager.default.fileExists(atPath: beside.path) ? beside : nil
        } else {
            copies = nil
            deliveredSidecar = nil
        }
        Task {
            do {
                var record = try await Task.detached { try await Self.write(source, id: id, createdAt: createdAt, copies: copies, to: directory) }.value
                if let opened {
                    record.sourcePath = opened.path
                    record.sourceModifiedAt = opened.modifiedAt
                    let written = record
                    try await Task.detached { try Self.writeRecord(written, to: directory) }.value
                }
                await loading().value
                guard !records.contains(where: { $0.id == record.id }) else { return }
                records.insert(record, at: records.firstIndex { $0.createdAt < record.createdAt } ?? records.endIndex)
                if let upload = pendingUploads.removeValue(forKey: record.id) { setUpload(upload, for: record.id) }
                if let deliveredSidecar { removeDeliveredSidecar(deliveredSidecar, keptAt: fileURL(for: record)) }
                if let (document, styled) = styledDocument { storeDocument(document, preview: styled, for: record.id) }
                prune()
                indexText()
            } catch {
                Logger.pellicle.error("History save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Moves the record's files aside so restore can bring them back; they are removed for good on the next launch.
    func delete(_ records: [HistoryRecord]) {
        let ids = Set(records.map(\.id))
        self.records.removeAll { ids.contains($0.id) }
        let names = records.flatMap(fileNames(of:))
        let directory = directory
        let deletedDirectory = deletedDirectory
        afterFileWork {
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: deletedDirectory, withIntermediateDirectories: true)
            for name in names {
                try? fileManager.moveItem(at: directory.appendingPathComponent(name), to: deletedDirectory.appendingPathComponent(name))
            }
        }
    }

    func restore(_ restored: [HistoryRecord]) {
        let known = Set(records.map(\.id))
        let returning = restored.filter { !known.contains($0.id) }
        records.append(contentsOf: returning)
        records.sort { $0.createdAt > $1.createdAt }
        let names = returning.flatMap(fileNames(of:))
        let directory = directory
        let deletedDirectory = deletedDirectory
        afterFileWork {
            for name in names {
                try? FileManager.default.moveItem(at: deletedDirectory.appendingPathComponent(name), to: directory.appendingPathComponent(name))
            }
        }
    }

    func clear() {
        let all = records
        records = []
        all.forEach(removeFiles(of:))
    }

    /// Text recognised in a screenshot, reading it now when History hasn't yet.
    func text(for record: HistoryRecord) async -> String {
        if let text = records.first(where: { $0.id == record.id })?.text { return text }
        let url = fileURL(for: record)
        let text = await Task.detached(priority: .userInitiated) { Self.recognizeText(at: url) }.value
        store(text, for: record.id)
        return text
    }

    func fileURL(for record: HistoryRecord) -> URL { directory.appendingPathComponent(record.fileName) }

    /// The motion folder History keeps for the recording delivered as this file, while the file is still that recording.
    func sidecarFolder(forCopy url: URL) -> URL? {
        let path = url.standardizedFileURL.path
        guard let record = HistoryPolicy.record(forCopy: path, fileSize: Self.fileSize(of: url), in: records, historySize: { Self.fileSize(of: self.fileURL(for: $0)) }) else {
            return nil
        }
        let folder = MotionSidecar.folder(for: fileURL(for: record))
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }

    /// Notes another file a recording was saved as unchanged, so the editor finds its edit data from that file too.
    /// Remembers where a capture was uploaded, on its entry or on the entry once it's written.
    func setUpload(_ upload: HistoryUpload, for id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            pendingUploads[id] = upload
            return
        }
        records[index].upload = upload
        let record = records[index]
        let directory = directory
        Task.detached {
            do {
                try Self.writeRecord(record, to: directory)
            } catch {
                Logger.pellicle.error("Noting an upload failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func registerCopy(_ copy: URL, of original: URL) {
        let path = original.standardizedFileURL.path
        guard let index = records.firstIndex(where: { $0.kind == .video && (($0.copies ?? []).contains(path) || fileURL(for: $0).standardizedFileURL.path == path) }) else { return }
        var record = records[index]
        record.copies = Array(((record.copies ?? []) + [copy.standardizedFileURL.path]).suffix(32))
        records[index] = record
        let directory = directory
        Task.detached {
            do {
                try Self.writeRecord(record, to: directory)
            } catch {
                Logger.pellicle.error("Noting a saved copy failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private nonisolated static func fileSize(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    /// Once History holds the recording's edit data, the copy beside the delivered recording goes, so the original
    /// isn't kept twice. An editor still playing from it keeps it until the cache is cleared.
    private func removeDeliveredSidecar(_ folder: URL, keptAt copy: URL) {
        guard FileManager.default.fileExists(atPath: MotionSidecar.folder(for: copy).path), !VideoEditorWindowController.isPlaying(from: folder) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Logger.pellicle.error("Removing the delivered motion folder failed: \(error.localizedDescription, privacy: .public)")
        }
    }
    func thumbnailURL(for record: HistoryRecord) -> URL { directory.appendingPathComponent(record.thumbnailName) }

    func documentURL(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString)-document.json") }

    func record(for id: UUID) -> HistoryRecord? { records.first { $0.id == id } }

    /// The capture as it was taken, keeping the record's id so its saved annotations can find it.
    func capture(for record: HistoryRecord) -> Capture? {
        let url = fileURL(for: record)
        switch record.kind {
        case .image:
            guard let loaded = ImageEncoder.load(contentsOf: url) else { return nil }
            let scale = record.scale > 0 ? CGFloat(record.scale) : loaded.scale
            return Capture(id: record.id, kind: .image(loaded.image, scale: scale), createdAt: record.createdAt)
        case .video:
            let gif = url.pathExtension.lowercased() == "gif" ? url : nil
            return Capture(id: record.id, kind: .video(url, gifURL: gif), fileURL: url, createdAt: record.createdAt)
        }
    }

    /// The screenshot as last annotated, which Copy, Pin and drag hand out; the original when it has no annotations.
    func flattenedCapture(for record: HistoryRecord) -> Capture? {
        guard let capture = capture(for: record) else { return nil }
        guard record.editedAt != nil, let image = capture.image,
              let data = try? Data(contentsOf: documentURL(for: record.id)),
              let document = try? EditableDocument.decode(data).keepingOwnPictures(),
              document.fits(pixelWidth: image.width, pixelHeight: image.height),
              let rendered = AnnotationRenderer.render(document, baseImage: image) else { return capture }
        return Capture(id: record.id, kind: .image(rendered, scale: document.scale), createdAt: record.createdAt)
    }

    /// A file to drag out of History: the stored file or a render of its annotations, under the capture's own
    /// filename in the cache folder, so Share, Mail and Finder see a name rather than the record's id.
    func fileForDragging(_ record: HistoryRecord) -> URL {
        guard let editedAt = record.editedAt, let capture = flattenedCapture(for: record) else { return namedCopy(of: record) }
        let folder = OutputService.shared.cacheDirectory
            .appendingPathComponent("History-\(record.id.uuidString)-\(Int(editedAt.timeIntervalSince1970))", isDirectory: true)
        let url = folder.appendingPathComponent(OutputService.shared.baseName(for: capture)).appendingPathExtension("png")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        return (try? OutputService.shared.save(capture, to: url)) ?? fileURL(for: record)
    }

    private func namedCopy(of record: HistoryRecord) -> URL {
        let stored = fileURL(for: record)
        let folder = OutputService.shared.cacheDirectory.appendingPathComponent("History-\(record.id.uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(OutputService.shared.baseName(createdAt: record.createdAt)).appendingPathExtension(stored.pathExtension)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) { return url }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? fileManager.linkItem(at: stored, to: url)) == nil { try fileManager.copyItem(at: stored, to: url) }
            return url
        } catch {
            return stored
        }
    }

    /// Keeps a screenshot's annotations next to it, or drops them when document is nil, and redraws its
    /// thumbnail from preview. The record changes once the files are written, so History reloads the new thumbnail.
    /// written runs once they are on disk; never when the record is gone or the write failed.
    func storeDocument(_ document: Data?, preview: CGImage, for id: UUID, written: (() -> Void)? = nil) {
        guard let record = record(for: id), record.kind == .image, document != nil || record.editedAt != nil,
              let thumbnail = Self.thumbnail(of: preview).flatMap({ try? ImageEncoder.encode($0, as: .png) }) else { return }
        let editedAt = document == nil ? nil : Date()
        let documentURL = documentURL(for: id)
        let thumbnailURL = thumbnailURL(for: record)
        let directory = directory
        afterFileWork {
            guard var snapshot = self.record(for: id) else { return }
            snapshot.editedAt = editedAt
            do {
                try await Task.detached(priority: .userInitiated) {
                    if let document {
                        try document.write(to: documentURL, options: .atomic)
                    } else {
                        try? FileManager.default.removeItem(at: documentURL)
                    }
                    try thumbnail.write(to: thumbnailURL, options: .atomic)
                    try Self.writeRecord(snapshot, to: directory)
                }.value
                guard let index = self.records.firstIndex(where: { $0.id == id }) else { return }
                self.records[index].editedAt = editedAt
                written?()
            } catch {
                Logger.pellicle.error("Saving annotations failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The image scaled down to fit maxPixelSize on its longer side.
    nonisolated static func thumbnail(of image: CGImage, maxPixelSize: CGFloat = 400) -> CGImage? {
        let ratio = min(1, maxPixelSize / CGFloat(max(image.width, image.height, 1)))
        let width = max(1, Int((CGFloat(image.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(image.height) * ratio).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Off forgets the text read from every screenshot; on reads it again in the background.
    func setTextSearch(_ on: Bool) {
        SettingsStore.shared.historyTextSearch = on
        guard !on else {
            indexText()
            return
        }
        Task {
            await loading().value
            let cleared = records.indices.filter { records[$0].text != nil }
            for index in cleared { records[index].text = nil }
            let ids = cleared.map { records[$0].id }
            let directory = directory
            afterFileWork {
                for id in ids {
                    guard let record = self.record(for: id) else { continue }
                    await Task.detached(priority: .utility) { try? Self.writeRecord(record, to: directory) }.value
                }
            }
        }
    }

    /// Reads the text in screenshots one at a time in the background, so search can find them by their words.
    private func indexText() {
        guard !isIndexing, let next = HistoryPolicy.nextToIndex(records, textSearch: SettingsStore.shared.historyTextSearch) else { return }
        isIndexing = true
        let url = fileURL(for: next)
        Task {
            let text = await Task.detached(priority: .utility) { Self.recognizeText(at: url) }.value
            isIndexing = false
            store(text, for: next.id)
            indexText()
        }
    }

    private func store(_ text: String, for id: UUID) {
        guard SettingsStore.shared.historyTextSearch, let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].text = text
        let directory = directory
        afterFileWork {
            guard let record = self.record(for: id) else { return }
            await Task.detached(priority: .utility) { try? Self.writeRecord(record, to: directory) }.value
        }
    }

    /// History's file changes run one at a time in the order asked for. Each reads the record when its turn
    /// comes, so an older copy never lands last and a deleted record is never written back.
    private func afterFileWork(_ work: @escaping @MainActor () async -> Void) {
        let previous = fileWork
        fileWork = Task {
            await previous?.value
            await work()
        }
    }

    private var deletedDirectory: URL { directory.appendingPathComponent("Deleted", isDirectory: true) }

    private func fileNames(of record: HistoryRecord) -> [String] {
        [record.fileName, record.thumbnailName, "\(record.id.uuidString).json", "\(record.id.uuidString)-document.json",
         MotionSidecar.folder(for: URL(fileURLWithPath: record.fileName)).lastPathComponent]
    }

    /// Drops what the count and age settings no longer keep; runs on load, on every new capture, when either
    /// setting changes and every hour, so an old capture goes even when nothing new comes in.
    func prune() {
        let settings = SettingsStore.shared
        let doomed = Set(HistoryPolicy.idsToPrune(records, limit: settings.historyLimit, maxAge: settings.historyRetention.maxAge))
        guard !doomed.isEmpty else { return }
        records.filter { doomed.contains($0.id) }.forEach(removeFiles(of:))
        records.removeAll { doomed.contains($0.id) }
    }

    private func removeFiles(of record: HistoryRecord) {
        let directory = directory
        let urls = fileNames(of: record).map { directory.appendingPathComponent($0) }
        afterFileWork {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private nonisolated static func readRecords(in directory: URL) -> [HistoryRecord] {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("Deleted", isDirectory: true))
        let decoder = decoder
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix("-document.json") }
            .compactMap { try? decoder.decode(HistoryRecord.self, from: Data(contentsOf: $0)) }
            .filter(\.hasExpectedFileNames)
    }

    private nonisolated static func recognizeText(at url: URL) -> String {
        guard let image = ImageEncoder.load(contentsOf: url)?.image else { return "" }
        switch try? TextRecognizer.run(on: image) {
        case .text(let text), .code(let text): return text
        default: return ""
        }
    }

    private nonisolated static func writeRecord(_ record: HistoryRecord, to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: directory.appendingPathComponent("\(record.id.uuidString).json"), options: .atomic)
    }

    private nonisolated enum Source: @unchecked Sendable {
        case image(CGImage, scale: CGFloat)
        case video(URL)
    }

    private nonisolated static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private nonisolated static func write(_ source: Source, id: UUID, createdAt: Date, copies: [String]? = nil, to directory: URL) async throws -> HistoryRecord {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let thumbnailName = "\(id.uuidString)-thumb.png"
        var record: HistoryRecord

        switch source {
        case .image(let image, let scale):
            // Always lossless, whatever format the capture was saved in, so re-editing never builds on compression.
            let fileName = "\(id.uuidString).png"
            let destination = directory.appendingPathComponent(fileName)
            try ImageEncoder.encode(image, as: .png, scale: scale).write(to: destination, options: .atomic)
            record = HistoryRecord(
                id: id, createdAt: createdAt, kind: .image, pixelWidth: image.width, pixelHeight: image.height,
                scale: Double(scale), fileName: fileName, thumbnailName: thumbnailName
            )
            guard let thumbnail = makeThumbnail(at: destination) else { throw CocoaError(.fileWriteUnknown) }
            try writePNG(thumbnail, to: directory.appendingPathComponent(thumbnailName))
        case .video(let url):
            let fileName = "\(id.uuidString).\(url.pathExtension)"
            let destination = directory.appendingPathComponent(fileName)
            try fileManager.copyItem(at: url, to: destination)
            MotionSidecar.copy(from: url, to: destination)
            let frame: CGImage
            let seconds: Double?
            if url.pathExtension.lowercased() == "gif" {
                guard let thumbnail = makeThumbnail(at: destination) else { throw CocoaError(.fileReadCorruptFile) }
                frame = thumbnail
                seconds = gifDuration(at: destination)
            } else {
                let asset = AVURLAsset(url: destination)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 400, height: 400)
                frame = try await generator.image(at: .zero).image
                let duration = try await asset.load(.duration).seconds
                seconds = duration.isFinite ? duration : nil
            }
            record = HistoryRecord(
                id: id, createdAt: createdAt, kind: .video, pixelWidth: frame.width, pixelHeight: frame.height,
                scale: 1, duration: seconds, fileName: fileName, thumbnailName: thumbnailName, copies: copies
            )
            try writePNG(frame, to: directory.appendingPathComponent(thumbnailName))
        }

        try writeRecord(record, to: directory)
        return record
    }

    private nonisolated static func makeThumbnail(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 400,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private nonisolated static func gifDuration(at url: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let total = (0..<CGImageSourceGetCount(source)).reduce(0.0) { sum, index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]) as? Double
            return sum + (delay ?? 0)
        }
        return total > 0 ? total : nil
    }

    private nonisolated static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    nonisolated static func loadThumbnail(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    #if DEBUG
    func debugStore(text: String, for id: UUID) {
        store(text, for: id)
    }
    #endif
}
