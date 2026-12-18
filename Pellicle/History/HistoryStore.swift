import AVFoundation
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

    func add(_ capture: Capture) {
        guard SettingsStore.shared.historyLimit > 0 else { return }
        load()
        let source: Source
        switch capture.kind {
        case .image(let image, let scale): source = .image(image, scale: scale, savedFile: capture.fileURL)
        case .video(let video, let gif): source = .video(gif ?? video)
        }
        let directory = directory
        let id = capture.id
        let createdAt = capture.createdAt
        Task {
            do {
                let record = try await Task.detached { try await Self.write(source, id: id, createdAt: createdAt, to: directory) }.value
                await loading().value
                guard !records.contains(where: { $0.id == record.id }) else { return }
                records.insert(record, at: records.firstIndex { $0.createdAt < record.createdAt } ?? records.endIndex)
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
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: deletedDirectory, withIntermediateDirectories: true)
        for record in records {
            for name in fileNames(of: record) {
                try? fileManager.moveItem(at: directory.appendingPathComponent(name), to: deletedDirectory.appendingPathComponent(name))
            }
        }
    }

    func restore(_ restored: [HistoryRecord]) {
        let fileManager = FileManager.default
        let known = Set(records.map(\.id))
        for record in restored where !known.contains(record.id) {
            for name in fileNames(of: record) {
                try? fileManager.moveItem(at: deletedDirectory.appendingPathComponent(name), to: directory.appendingPathComponent(name))
            }
            records.append(record)
        }
        records.sort { $0.createdAt > $1.createdAt }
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
    func thumbnailURL(for record: HistoryRecord) -> URL { directory.appendingPathComponent(record.thumbnailName) }

    func capture(for record: HistoryRecord) -> Capture? {
        let url = fileURL(for: record)
        switch record.kind {
        case .image:
            guard let loaded = ImageEncoder.load(contentsOf: url) else { return nil }
            return Capture(kind: .image(loaded.image, scale: loaded.scale))
        case .video:
            let gif = url.pathExtension.lowercased() == "gif" ? url : nil
            return Capture(kind: .video(url, gifURL: gif), fileURL: url)
        }
    }

    /// Reads the text in screenshots one at a time in the background, so search can find them by their words.
    private func indexText() {
        guard !isIndexing, let next = records.first(where: { $0.kind == .image && $0.text == nil }) else { return }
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
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].text = text
        let record = records[index]
        let directory = directory
        Task.detached(priority: .utility) { try? Self.writeRecord(record, to: directory) }
    }

    private var deletedDirectory: URL { directory.appendingPathComponent("Deleted", isDirectory: true) }

    private func fileNames(of record: HistoryRecord) -> [String] {
        [record.fileName, record.thumbnailName, "\(record.id.uuidString).json"]
    }

    private func prune() {
        let limit = SettingsStore.shared.historyLimit
        let doomed = Set(HistoryPolicy.idsToPrune(records, limit: limit))
        guard !doomed.isEmpty else { return }
        records.filter { doomed.contains($0.id) }.forEach(removeFiles(of:))
        records.removeAll { doomed.contains($0.id) }
    }

    private func removeFiles(of record: HistoryRecord) {
        let fileManager = FileManager.default
        for name in fileNames(of: record) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private nonisolated static func readRecords(in directory: URL) -> [HistoryRecord] {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("Deleted", isDirectory: true))
        let decoder = decoder
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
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
        case image(CGImage, scale: CGFloat, savedFile: URL?)
        case video(URL)
    }

    private nonisolated static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private nonisolated static func write(_ source: Source, id: UUID, createdAt: Date, to directory: URL) async throws -> HistoryRecord {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let thumbnailName = "\(id.uuidString)-thumb.png"
        var record: HistoryRecord

        switch source {
        case .image(let image, let scale, let savedFile):
            let ext = savedFile.flatMap { ImageFormat(fileExtension: $0.pathExtension)?.fileExtension } ?? "png"
            let fileName = "\(id.uuidString).\(ext)"
            let destination = directory.appendingPathComponent(fileName)
            let copied = savedFile.map { (try? fileManager.copyItem(at: $0, to: destination)) != nil } ?? false
            if !copied {
                try ImageEncoder.encode(image, as: .png, scale: scale).write(to: destination, options: .atomic)
            }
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
                scale: 1, duration: seconds, fileName: fileName, thumbnailName: thumbnailName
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
}
