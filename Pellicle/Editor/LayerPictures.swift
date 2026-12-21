import Annotation
import AppKit
import CryptoKit
import Imaging
import UniformTypeIdentifiers

/// Pictures laid on the canvas as image layers, kept as PNGs in Pellicle's own folder and named by their contents.
/// A file never changes once written, so undo, History and every open editor can point at it safely.
enum LayerPictures {
    struct Imported {
        let url: URL
        let pixelSize: CGSize
        let scale: CGFloat
    }

    static var directory: URL {
        QuietMode.directory("Layers") ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pellicle/Layers", isDirectory: true)
    }

    /// Reads a picture file of any type macOS opens and keeps it as a PNG.
    static func importImage(from file: URL) -> Imported? {
        guard let loaded = ImageEncoder.load(contentsOf: file.resolvingSymlinksInPath()) else { return nil }
        return importImage(loaded.image, scale: loaded.scale)
    }

    static func importImage(_ image: CGImage, scale: CGFloat) -> Imported? {
        guard image.width * image.height <= LayerImages.maxPixels,
              let data = try? ImageEncoder.encode(image, as: .png, scale: scale) else { return nil }
        return store(data).map { Imported(url: $0, pixelSize: CGSize(width: image.width, height: image.height), scale: scale) }
    }

    /// Keeps a layer picture that came inside a document; nil when the bytes aren't a picture this build can show.
    static func importImage(data: Data) -> URL? {
        guard data.count <= PellicleDocumentPackage.maxLayerBytes, let loaded = ImageEncoder.load(data: data),
              loaded.image.width * loaded.image.height <= LayerImages.maxPixels else { return nil }
        return store(data)
    }

    /// A kept picture's bytes and the name it travels under inside a package.
    static func packaged(_ url: URL) -> (name: String, data: Data)? {
        guard BeautifyBackdrop.isPicture(url, inside: directory),
              let name = PellicleDocumentPackage.layerName(digest: url.deletingPathExtension().lastPathComponent),
              let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: PellicleDocumentPackage.maxLayerBytes + 1),
              !data.isEmpty, data.count <= PellicleDocumentPackage.maxLayerBytes else { return nil }
        return (name, data)
    }

    private static func store(_ data: Data) -> URL? {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent(digest).appendingPathExtension("png")
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }

    // MARK: Pasteboard

    /// Picture files and image data on a pasteboard, as History, Finder and browsers put them there.
    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        if !fileURLs(on: pasteboard).isEmpty { return true }
        if pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) { return true }
        return pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    /// Every picture the pasteboard holds, imported. Promised files are fetched first, so this calls back later.
    static func importImages(from pasteboard: NSPasteboard, completion: @escaping @MainActor ([Imported]) -> Void) {
        let files = fileURLs(on: pasteboard)
        if !files.isEmpty {
            completion(files.prefix(PellicleDocumentPackage.maxLayers).compactMap(importImage(from:)))
            return
        }
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver], !promises.isEmpty {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Pellicle-drop-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let group = DispatchGroup()
            let received = ReceivedFiles()
            for promise in promises.prefix(PellicleDocumentPackage.maxLayers) {
                group.enter()
                promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                    if error == nil { received.append(url) }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                MainActor.assumeIsolated {
                    let imported = received.urls.compactMap(importImage(from:))
                    try? FileManager.default.removeItem(at: folder)
                    completion(imported)
                }
            }
            return
        }
        let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] ?? []
        completion(images.prefix(PellicleDocumentPackage.maxLayers).compactMap { image in
            var rect = CGRect(origin: .zero, size: image.size)
            guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
            let scale = image.size.width > 0 ? (CGFloat(cgImage.width) / image.size.width).rounded() : 1
            return importImage(cgImage, scale: max(1, scale))
        })
    }

    private nonisolated final class ReceivedFiles: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [URL] = []
        var urls: [URL] { lock.withLock { list } }
        func append(_ url: URL) { lock.withLock { list.append(url) } }
    }
}

extension AnnotationDocument {
    /// The document with only pictures from Pellicle's own folders: background pictures and image layers.
    func keepingOwnPictures() -> AnnotationDocument {
        keepingBackgroundPictures(inside: BeautifyImages.directory).keepingLayerImages(inside: LayerPictures.directory)
    }
}
