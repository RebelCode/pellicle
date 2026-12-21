import AppKit
import ImageIO
import Utilities

/// Pictures for the Recent Captures menu. Each is cut to its tile's shape and scaled to its pixel size off the main
/// thread once, then kept while the capture stays recent, so the menu opens with its pictures already in place.
final class RecentPreviews {
    nonisolated static let tile = CGSize(width: 72, height: 48)
    nonisolated static let aspects: ClosedRange<CGFloat> = 0.75...3

    private struct Key: Hashable {
        let id: UUID
        let editedAt: Date?
    }

    private var pictures: [Key: CGImage] = [:]
    private var loading: Set<Key> = []
    private var waiting: [Key: [(NSImage) -> Void]] = [:]

    /// Loads the pictures the records don't have yet and forgets those of captures that left the list.
    func prefetch(_ records: [HistoryRecord]) {
        let keys = Set(records.map(Self.key))
        pictures = pictures.filter { keys.contains($0.key) }
        for record in records { load(record) }
    }

    /// The record's tile: its picture when loaded, a placeholder of the same shape until then. loaded runs once
    /// the picture is in, and only when it wasn't ready yet.
    func image(for record: HistoryRecord, loaded: @escaping (NSImage) -> Void) -> NSImage {
        let key = Self.key(record)
        if let picture = pictures[key] { return Self.tile(picture, for: record) }
        waiting[key, default: []].append(loaded)
        load(record)
        return Self.tile(nil, for: record)
    }

    #if DEBUG
    func debugPicture(for record: HistoryRecord) -> CGImage? {
        pictures[Self.key(record)]
    }
    #endif

    private func load(_ record: HistoryRecord) {
        let key = Self.key(record)
        guard pictures[key] == nil, !loading.contains(key) else { return }
        loading.insert(key)
        let store = HistoryStore.shared
        let thumbnail = store.thumbnailURL(for: record)
        // The stored thumbnail of an annotated screenshot is the only picture with its annotations.
        let original = record.kind == .image && record.editedAt == nil ? store.fileURL(for: record) : nil
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        Task {
            let picture = await Task.detached(priority: .userInitiated) {
                Self.render(record, thumbnail: thumbnail, original: original, scale: scale)
            }.value
            loading.remove(key)
            let callbacks = waiting.removeValue(forKey: key) ?? []
            guard let picture else { return }
            pictures[key] = picture
            let image = Self.tile(picture, for: record)
            callbacks.forEach { $0(image) }
        }
    }

    private static func key(_ record: HistoryRecord) -> Key {
        Key(id: record.id, editedAt: record.editedAt)
    }

    private static func shownSize(of record: HistoryRecord) -> CGSize {
        PreviewTile.shownSize(pixelWidth: record.pixelWidth, pixelHeight: record.pixelHeight, tile: tile, aspects: aspects)
    }

    /// The picture cut to the tile's shape at the screen's pixel size. The thumbnail serves unless the cut leaves it
    /// too few pixels, as at the top of a long scrolling capture; then the original is read at just the size needed.
    private nonisolated static func render(_ record: HistoryRecord, thumbnail: URL, original: URL?, scale: CGFloat) -> CGImage? {
        let shown = PreviewTile.shownSize(pixelWidth: record.pixelWidth, pixelHeight: record.pixelHeight, tile: tile, aspects: aspects)
        let pixels = CGSize(width: (shown.width * scale).rounded(), height: (shown.height * scale).rounded())
        let aspect = shown.width / shown.height
        let fullCrop = PreviewTile.crop(pixelWidth: record.pixelWidth, pixelHeight: record.pixelHeight, to: aspect)
        let longSide = CGFloat(max(record.pixelWidth, record.pixelHeight))
        let needed = fullCrop.width > 0 ? min(longSide, (longSide * max(pixels.width / fullCrop.width, pixels.height / fullCrop.height)).rounded(.up)) : 0

        var source = HistoryStore.loadThumbnail(at: thumbnail)
        if let found = source, CGFloat(max(found.width, found.height)) < needed * 0.9, let original,
           let file = CGImageSourceCreateWithURL(original as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: needed,
            ]
            source = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary) ?? found
        }
        guard let source,
              let cut = source.cropping(to: PreviewTile.crop(pixelWidth: source.width, pixelHeight: source.height, to: aspect)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cut, in: CGRect(origin: .zero, size: pixels))
        return context.makeImage()
    }

    /// A fixed-size tile so every title lines up, with the picture centred in it at its own shape, rounded, edged
    /// with a hairline and, for recordings and GIFs, carrying their length.
    private static func tile(_ picture: CGImage?, for record: HistoryRecord) -> NSImage {
        let shown = shownSize(of: record)
        let rect = NSRect(
            x: ((tile.width - shown.width) / 2).rounded(), y: ((tile.height - shown.height) / 2).rounded(),
            width: shown.width, height: shown.height
        )
        let badge = record.kind == .video ? HistoryCaption.duration(record.duration ?? 0) : nil
        let image = NSImage(size: tile, flipped: false) { _ in
            let shape = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            if let picture, let context = NSGraphicsContext.current?.cgContext {
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                context.interpolationQuality = .high
                context.draw(picture, in: rect)
                NSGraphicsContext.restoreGraphicsState()
            } else {
                NSColor.quaternaryLabelColor.setFill()
                shape.fill()
            }
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 3.75, yRadius: 3.75)
            edge.lineWidth = 0.5
            NSColor.labelColor.withAlphaComponent(0.14).setStroke()
            edge.stroke()
            if let badge { drawBadge(badge, in: rect) }
            return true
        }
        image.accessibilityDescription = HistoryCaption.kind(of: record)
        return image
    }

    private static func drawBadge(_ text: String, in rect: NSRect) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = label.size()
        let capsule = NSRect(
            x: rect.maxX - 3 - (size.width + 8).rounded(.up), y: rect.minY + 3,
            width: (size.width + 8).rounded(.up), height: 13
        )
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: capsule, xRadius: 6.5, yRadius: 6.5).fill()
        label.draw(at: NSPoint(x: capsule.midX - size.width / 2, y: capsule.midY - size.height / 2))
    }
}
