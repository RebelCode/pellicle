import CoreGraphics
import Foundation

/// How a picture is turned from its pixels as stored: mirrored left to right first, then turned clockwise a quarter
/// at a time. The base image and every image layer keep their pixels as they came and carry one of these instead.
public struct ImageOrientation: Codable, Sendable, Hashable {
    public private(set) var quarterTurns: Int
    public private(set) var mirrored: Bool

    public init(quarterTurns: Int = 0, mirrored: Bool = false) {
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4
        self.mirrored = mirrored
    }

    public static let up = ImageOrientation()

    private enum CodingKeys: String, CodingKey {
        case quarterTurns, mirrored
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let turns = try container.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0
        self.init(quarterTurns: turns % 4, mirrored: try container.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false)
    }

    public var swapsAxes: Bool { quarterTurns % 2 == 1 }

    /// The size a picture of the stored size shows at.
    public func size(for stored: CGSize) -> CGSize {
        swapsAxes ? CGSize(width: stored.height, height: stored.width) : stored
    }

    /// This orientation followed by turn.
    public func applying(_ turn: CanvasTurn) -> ImageOrientation {
        switch turn {
        case .rotateRight: ImageOrientation(quarterTurns: quarterTurns + 1, mirrored: mirrored)
        case .rotateLeft: ImageOrientation(quarterTurns: quarterTurns + 3, mirrored: mirrored)
        // A mirror after a turn is the opposite turn after a mirror.
        case .flipHorizontal: ImageOrientation(quarterTurns: 4 - quarterTurns, mirrored: !mirrored)
        case .flipVertical: ImageOrientation(quarterTurns: 6 - quarterTurns, mirrored: !mirrored)
        }
    }

    /// Maps the stored picture's space (top-left origin, y down) onto the turned picture's.
    public func transform(for stored: CGSize) -> CGAffineTransform {
        var transform = CGAffineTransform.identity
        var size = stored
        if mirrored { transform = CanvasTurn.flipHorizontal.transform(for: size) }
        for _ in 0..<quarterTurns {
            transform = transform.concatenating(CanvasTurn.rotateRight.transform(for: size))
            size = CGSize(width: size.height, height: size.width)
        }
        return transform
    }
}

/// A quarter turn or a mirror of the whole picture.
public enum CanvasTurn: String, Sendable, CaseIterable {
    case rotateLeft, rotateRight, flipHorizontal, flipVertical

    /// Maps a picture of the given size, y down, onto the same picture turned.
    public func transform(for size: CGSize) -> CGAffineTransform {
        switch self {
        case .rotateRight: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        case .rotateLeft: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.width)
        case .flipHorizontal: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0)
        case .flipVertical: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        }
    }
}

/// Room added around the image, in points, so the canvas reaches past its edges.
public struct CanvasPadding: Codable, Sendable, Hashable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public init(all value: CGFloat) {
        self.init(top: value, left: value, bottom: value, right: value)
    }

    public static let zero = CanvasPadding()
    /// The most any side may add.
    public static let maxSide: CGFloat = 4096

    public var isZero: Bool { top == 0 && left == 0 && bottom == 0 && right == 0 }

    /// Every side in whole points between zero and maxSide; NaN and infinities become zero.
    public func sanitized() -> CanvasPadding {
        func side(_ value: CGFloat) -> CGFloat { value.clamped(to: 0...Self.maxSide, orElse: 0).rounded() }
        return CanvasPadding(top: side(top), left: side(left), bottom: side(bottom), right: side(right))
    }
}

extension AnnotationItem {
    /// The item where it lands once the whole picture is turned by map. Text and counters move without turning, so
    /// they stay readable; image layers turn with the picture.
    func turned(_ turn: CanvasTurn, by map: CGAffineTransform) -> AnnotationItem {
        var item = self
        if kind == .text {
            let box = AnnotationRenderer.textBounds(of: self)
            let center = CGPoint(x: box.midX, y: box.midY).applying(map)
            item.offset(by: CGVector(dx: center.x - box.midX, dy: center.y - box.midY))
            return item
        }
        item.start = start.applying(map)
        item.end = end.applying(map)
        item.points = points.map { $0.applying(map) }
        item.control = control.map { $0.applying(map) }
        if kind == .image { item.imageOrientation = imageOrientation.applying(turn) }
        return item
    }
}

extension AnnotationDocument {
    /// The document with the image, every item, the crop and the added canvas turned together.
    public func turned(_ turn: CanvasTurn) -> AnnotationDocument {
        let map = turn.transform(for: bounds.size)
        var document = self
        document.orientation = orientation.applying(turn)
        document.items = items.map { $0.turned(turn, by: map) }
        document.crop = crop.map { $0.standardized.applying(map).standardized }
        let canvas = canvasRect.applying(map).standardized
        let image = document.bounds
        document.canvasPadding = CanvasPadding(
            top: max(0, -canvas.minY), left: max(0, -canvas.minX),
            bottom: max(0, canvas.maxY - image.maxY), right: max(0, canvas.maxX - image.maxX)
        )
        return document
    }
}
