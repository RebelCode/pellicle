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
    @ObservationIgnored private var loaded = false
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

    func load() {
        guard !loaded else { return }
        loaded = true
        let decoder = Self.decoder
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        records = urls.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(HistoryRecord.self, from: Data(contentsOf: $0)) }
            .filter(\.hasExpectedFileNames)
            .sorted { $0.createdAt > $1.createdAt }
        prune()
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
                records.insert(record, at: records.firstIndex { $0.createdAt < record.createdAt } ?? records.endIndex)
                prune()
            } catch {
                Logger.pellicle.error("History save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func delete(_ record: HistoryRecord) {
        records.removeAll { $0.id == record.id }
        removeFiles(of: record)
    }

    func clear() {
        let all = records
        records = []
        all.forEach(removeFiles(of:))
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

    private func prune() {
        let limit = SettingsStore.shared.historyLimit
        let doomed = Set(HistoryPolicy.idsToPrune(records, limit: limit))
        guard !doomed.isEmpty else { return }
        records.filter { doomed.contains($0.id) }.forEach(removeFiles(of:))
        records.removeAll { doomed.contains($0.id) }
    }

    private func removeFiles(of record: HistoryRecord) {
        let fileManager = FileManager.default
        for name in [record.fileName, record.thumbnailName, "\(record.id.uuidString).json"] {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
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

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: directory.appendingPathComponent("\(id.uuidString).json"), options: .atomic)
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
