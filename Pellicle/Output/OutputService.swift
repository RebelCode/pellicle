import AppKit
import Imaging
import Naming
import Utilities

final class OutputService {
    static let shared = OutputService()

    private let settings = SettingsStore.shared
    private lazy var shutter: NSSound? = {
        let systemSound = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
        return NSSound(contentsOf: systemSound, byReference: true) ?? NSSound(named: "Pop")
    }()

    private lazy var textCaptureSound: NSSound? = TextCaptureSound.make()

    var cacheDirectory: URL {
        QuietMode.directory("Caches") ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Pellicle", isDirectory: true)
    }

    /// Recordings and drag or export copies older than a week, run once at launch.
    func deleteOldCacheFiles(olderThan age: TimeInterval = 7 * 24 * 3600) {
        let directory = cacheDirectory
        let cutoff = Date().addingTimeInterval(-age)
        DispatchQueue.global(qos: .utility).async {
            CacheCleanup.removeFiles(in: directory, modifiedBefore: cutoff)
        }
    }

    /// The extension a save to the folder gives this capture.
    func fileExtension(for capture: Capture) -> String {
        capture.mediaURL?.pathExtension ?? settings.imageFormat.fileExtension
    }

    /// The template filled in for this capture, with the counter as it stands; saving to the folder moves it on.
    func baseName(for capture: Capture) -> String {
        baseName(createdAt: capture.createdAt)
    }

    func baseName(createdAt: Date) -> String {
        settings.expandedFilename(date: createdAt)
    }

    /// Writes the capture to url, or to the save folder under `name` or the filename template when url is nil.
    @discardableResult
    func save(_ capture: Capture, to url: URL? = nil, name: String? = nil) throws -> URL {
        let fileManager = FileManager.default
        switch capture.kind {
        case .image(let image, let scale):
            let format = url.flatMap { ImageFormat(fileExtension: $0.pathExtension) } ?? settings.imageFormat
            let destination = url ?? uniqueURL(in: settings.saveFolder, base: name ?? baseName(for: capture), fileExtension: format.fileExtension)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try ImageEncoder.encode(image, as: format, quality: settings.imageQuality, scale: scale)
            try data.write(to: destination, options: .atomic)
            if url == nil { settings.advanceFilenameCounter() }
            return destination
        case .video:
            let video = capture.mediaURL!
            let destination = url ?? uniqueURL(in: settings.saveFolder, base: name ?? baseName(for: capture), fileExtension: video.pathExtension)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: video, to: destination)
            if url == nil { settings.advanceFilenameCounter() }
            return destination
        }
    }

    func copy(_ capture: Capture) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch capture.kind {
        case .image(let image, let scale):
            pasteboard.declareTypes([.png, .tiff], owner: nil)
            if let png = try? ImageEncoder.encode(image, as: .png, scale: scale) {
                pasteboard.setData(png, forType: .png)
            }
            if let tiff = image.nsImage(scale: scale).tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        case .video:
            pasteboard.writeObjects([(capture.fileURL ?? capture.mediaURL!) as NSURL])
        }
    }

    /// A file for drag and drop: the saved file if there is one, otherwise a copy in the cache folder.
    func fileForDragging(_ capture: Capture) throws -> URL {
        if let fileURL = capture.fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }
        if let media = capture.mediaURL {
            return media
        }
        let folder = cacheDirectory.appendingPathComponent(capture.id.uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(baseName(for: capture)).appendingPathExtension(settings.imageFormat.fileExtension)
        if !FileManager.default.fileExists(atPath: url.path) {
            try save(capture, to: url)
        }
        return url
    }

    func playShutter() {
        shutter?.stop()
        shutter?.play()
    }

    /// Text capture's own sound, when sounds are on.
    func playTextCapture() {
        guard settings.playSound else { return }
        #if DEBUG
        textCaptureSoundPlays += 1
        if QuietMode.isOn { return }
        #endif
        textCaptureSound?.stop()
        textCaptureSound?.play()
    }

    #if DEBUG
    private(set) var textCaptureSoundPlays = 0
    var debugTextCaptureSoundDuration: TimeInterval { textCaptureSound?.duration ?? 0 }
    #endif

    private func uniqueURL(in folder: URL, base: String, fileExtension: String) -> URL {
        let name = FilenameTemplate.uniqueFileName(base: base, fileExtension: fileExtension) {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        return folder.appendingPathComponent(name)
    }
}
