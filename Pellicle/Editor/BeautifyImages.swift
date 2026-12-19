import Annotation
import AppKit
import CryptoKit
import ImageIO
import Imaging
import UniformTypeIdentifiers

/// Pictures chosen as beautify backgrounds, copied into Pellicle's own folder so presets keep them after the original moves.
enum BeautifyImages {
    static var directory: URL {
        QuietMode.directory("Backgrounds") ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pellicle/Backgrounds", isDirectory: true)
    }

    /// Newest first.
    static func recent(limit: Int = 3) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        func created(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return Array(files.sorted { created($0) > created($1) }.prefix(limit))
    }

    static func importImage(from picked: URL) -> URL? {
        let url = picked.resolvingSymlinksInPath()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension.lowercased())
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// Keeps a picture that came inside a document, named by its contents so opening the document again reuses it.
    static func importImage(data: Data) -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= ImageEncoder.maxPixels / height,
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), type.conforms(to: .image),
              let fileExtension = type.preferredFilenameExtension else { return nil }
        let name = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent(name).appendingPathExtension(fileExtension)
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }

    /// A kept picture's bytes, for packing into a shared document; nil when it's gone or too large to travel.
    static func data(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: PellicleDocumentPackage.maxBackgroundBytes + 1),
              data.count <= PellicleDocumentPackage.maxBackgroundBytes else { return nil }
        return data
    }

    static func remove(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Asks for a picture and imports it; nil when cancelled or unreadable.
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Use as Background"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let imported = importImage(from: url) else {
            HUD.show("Couldn't use that picture", symbol: "exclamationmark.triangle")
            return nil
        }
        return imported
    }
}

/// Small renderings of wallpapers and pictures for swatches, made once.
enum BeautifyThumbnails {
    private static var wallpapers: [String: NSImage] = [:]
    private static var pictures: [URL: NSImage] = [:]

    static func wallpaper(_ id: String) -> NSImage? {
        if let cached = wallpapers[id] { return cached }
        guard let image = BeautifyWallpaper.named(id)?.image(width: 132, height: 96) else { return nil }
        let thumbnail = NSImage(cgImage: image, size: NSSize(width: 66, height: 48))
        wallpapers[id] = thumbnail
        return thumbnail
    }

    static func picture(_ url: URL) -> NSImage? {
        if let cached = pictures[url] { return cached }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 192,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let thumbnail = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2))
        pictures[url] = thumbnail
        return thumbnail
    }
}
