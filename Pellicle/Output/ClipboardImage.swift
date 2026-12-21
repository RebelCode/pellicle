import AppKit
import Imaging
import UniformTypeIdentifiers

/// An image on the clipboard: copied pixels, or a copied image file.
enum ClipboardImage {
    /// Cheap enough to run each time the menu opens: it looks at types, not data.
    static func isAvailable(on pasteboard: NSPasteboard = .general) -> Bool {
        if pasteboard.availableType(from: imageTypes) != nil { return true }
        return imageFileURL(on: pasteboard) != nil
    }

    enum Content {
        /// An image file copied in Finder, opened like Open Image to Annotate.
        case file(URL)
        case image(Capture)
    }

    /// A copied file comes first: Finder puts the file's icon on the clipboard beside it as image data.
    /// Copied pixels open at the scale their DPI says, so a copied 2x screenshot opens at its point size.
    static func read(from pasteboard: NSPasteboard = .general) -> Content? {
        if let url = imageFileURL(on: pasteboard) { return .file(url) }
        if let type = pasteboard.availableType(from: imageTypes), let data = pasteboard.data(forType: type),
           let loaded = ImageEncoder.load(data: data) {
            return .image(Capture(kind: .image(loaded.image, scale: loaded.scale)))
        }
        if let image = NSImage(pasteboard: pasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return .image(Capture(kind: .image(image, scale: 1)))
        }
        return nil
    }

    /// Lossless first, so a copied screenshot keeps every pixel.
    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff,
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.webP.identifier),
        NSPasteboard.PasteboardType(UTType.gif.identifier),
    ]

    private static func imageFileURL(on pasteboard: NSPasteboard) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        return (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first
    }
}
