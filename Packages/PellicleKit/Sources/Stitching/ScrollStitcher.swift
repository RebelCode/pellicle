import CoreGraphics

/// Builds one long image from frames of a scrolled area, one frame at a time. The content may
/// scroll down or to the right; the direction is found from the first frames that move.
/// Each accepted frame keeps only the pixels it adds plus its trailing band, so memory grows with
/// the stitched length rather than with the number of frames.
public struct ScrollStitcher: Sendable {
    public enum Axis: Sendable, Equatable {
        case vertical
        case horizontal
    }

    public enum Outcome: Sendable, Equatable {
        case started
        case appended(offset: Int)
        case duplicate
        case noMatch
        case ambiguous
        case sizeMismatch
        case unreadable

        public var isAccepted: Bool {
            switch self {
            case .started, .appended: true
            default: false
            }
        }
    }

    public struct Options: Sendable {
        public var signatureColumns = 32
        public var ignoredTrailingFraction = 0.03
        public var matcher = FrameMatcher.Options()

        public init() {}
    }

    /// Horizontal frames are stored transposed, so the leading edge is on top and the content
    /// that scrolls in arrives at the bottom, exactly like a vertical capture.
    private struct Piece: Sendable {
        let image: CGImage
        let firstRow: Int
        let offset: Int
    }

    public let options: Options
    /// Size of each frame as captured.
    public private(set) var frameWidth = 0
    public private(set) var frameHeight = 0
    /// Unknown until a frame has moved; frames of another direction are then left out.
    public private(set) var axis: Axis?
    private var pieces: [Piece] = []
    private var first: CGImage?
    private var bottomBand: Int?
    private var topBand: Int?
    private var signatures: [Axis: FrameSignature] = [:]

    public init(options: Options = Options()) {
        self.options = options
    }

    public var frameCount: Int { first == nil ? 0 : max(1, pieces.count) }

    public var offsets: [Int] { pieces.map(\.offset) }

    /// Pixels along the scrolling direction (down when it isn't known yet).
    public var length: Int {
        guard first != nil else { return 0 }
        return frameLength + pieces.reduce(0) { $0 + $1.offset }
    }

    /// Size in pixels of the image `compose()` would return.
    public var width: Int { axis == .horizontal ? length : (first == nil ? 0 : frameWidth) }
    public var height: Int { axis == .horizontal ? frameHeight : length }

    private var frameLength: Int { axis == .horizontal ? frameWidth : frameHeight }
    private var frameBreadth: Int { axis == .horizontal ? frameHeight : frameWidth }

    /// `scrollHint` is the scroll distance in pixels along `hintAxis` since the last accepted frame,
    /// used when the images alone can't tell where the new frame belongs. Before the direction is
    /// known, the hinted one is tried first.
    public mutating func add(_ image: CGImage, scrollHint: Int? = nil, hintAxis: Axis = .vertical) -> Outcome {
        guard let first else {
            guard let vertical = signature(of: image), let transposed = Self.transpose(image), let horizontal = signature(of: transposed) else {
                return .unreadable
            }
            frameWidth = image.width
            frameHeight = image.height
            self.first = image
            signatures = [.vertical: vertical, .horizontal: horizontal]
            return .started
        }
        guard image.width == frameWidth, image.height == frameHeight else { return .sizeMismatch }

        let candidates: [Axis] = axis.map { [$0] } ?? (hintAxis == .horizontal ? [.horizontal, .vertical] : [.vertical, .horizontal])
        var results: [FrameMatcher.Result] = []
        for candidate in candidates {
            guard let oriented = candidate == .vertical ? image : Self.transpose(image),
                  let signature = signature(of: oriented), let previous = signatures[candidate] else { return .unreadable }
            let known = axis == nil ? nil : topBand.flatMap { top in bottomBand.map { (top: top, bottom: $0) } }
            let match = FrameMatcher.match(
                previous, signature, knownBands: known, scrollHint: candidate == hintAxis ? scrollHint : nil, options: options.matcher
            )
            guard case .offset(let offset) = match.result else {
                results.append(match.result)
                continue
            }
            if axis == nil {
                guard lock(candidate, first: first) else { return .unreadable }
            }
            let length = oriented.height
            let firstRow = length - match.bottomBand - offset
            guard let rows = Self.copyRows(of: oriented, from: firstRow, to: length) else { return .unreadable }
            pieces.append(Piece(image: rows, firstRow: firstRow, offset: offset))
            bottomBand = min(bottomBand ?? match.bottomBand, match.bottomBand)
            topBand = min(topBand ?? match.topBand, match.topBand)
            signatures = [candidate: signature]
            return .appended(offset: offset)
        }
        if results.contains(.duplicate) { return .duplicate }
        switch results.first {
        case .ambiguous: return .ambiguous
        default: return .noMatch
        }
    }

    private mutating func lock(_ axis: Axis, first: CGImage) -> Bool {
        guard let oriented = axis == .vertical ? first : Self.transpose(first) else { return false }
        self.axis = axis
        pieces = [Piece(image: oriented, firstRow: 0, offset: 0)]
        return true
    }

    private func signature(of image: CGImage) -> FrameSignature? {
        FrameSignature(image: image, columns: options.signatureColumns, ignoredTrailingFraction: options.ignoredTrailingFraction)
    }

    /// The first frame's leading band once, the moving content in order, the last frame's trailing band once.
    /// A scale below 1 gives a cheap preview.
    public func compose(scale: CGFloat = 1, maxPixels: Int = 1 << 28) -> CGImage? {
        guard let firstImage = first else { return nil }
        guard let firstPiece = pieces.first else {
            return scale == 1 ? firstImage : Self.scaled(firstImage, by: scale)
        }
        let band = bottomBand ?? 0
        let total = length
        let frameLength = frameLength
        let breadth = frameBreadth
        let outputBreadth = max(1, Int((CGFloat(breadth) * scale).rounded()))
        let outputLength = max(1, Int((CGFloat(total) * scale).rounded()))
        guard outputBreadth * outputLength <= maxPixels,
              let context = Self.context(width: outputBreadth, height: outputLength, like: firstPiece.image) else { return nil }
        context.interpolationQuality = scale == 1 ? .none : .medium

        func draw(_ piece: Piece, rows: Range<Int>, at top: Int) {
            guard !rows.isEmpty,
                  let slice = piece.image.cropping(to: CGRect(x: 0, y: rows.lowerBound - piece.firstRow, width: breadth, height: rows.count))
            else { return }
            // Whole output pixels on both edges, so scaled slices meet without a seam.
            let upper = (CGFloat(total - top) * scale).rounded()
            let lower = (CGFloat(total - top - rows.count) * scale).rounded()
            let destination = CGRect(x: 0, y: lower, width: CGFloat(outputBreadth), height: upper - lower)
            context.draw(slice, in: destination)
        }

        draw(firstPiece, rows: 0..<(frameLength - band), at: 0)
        var top = frameLength - band
        for piece in pieces.dropFirst() {
            draw(piece, rows: (frameLength - band - piece.offset)..<(frameLength - band), at: top)
            top += piece.offset
        }
        if let last = pieces.last {
            draw(last, rows: (frameLength - band)..<frameLength, at: top)
        }
        guard let image = context.makeImage() else { return nil }
        return axis == .horizontal ? Self.transpose(image) : image
    }

    public struct Result: Sendable {
        public let image: CGImage
        public let outcomes: [Outcome]
        public let axis: Axis?
    }

    public static func stitch(_ frames: [CGImage], scrollHints: [Int?] = [], hintAxis: Axis = .vertical, options: Options = Options()) -> Result? {
        var stitcher = ScrollStitcher(options: options)
        let outcomes = frames.enumerated().map {
            stitcher.add($1, scrollHint: scrollHints.indices.contains($0) ? scrollHints[$0] : nil, hintAxis: hintAxis)
        }
        guard let image = stitcher.compose() else { return nil }
        return Result(image: image, outcomes: outcomes, axis: stitcher.axis)
    }

    /// Swaps rows and columns: pixel (x, y) moves to (y, x), so a right edge becomes a bottom edge.
    static func transpose(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = context(width: height, height: width, like: image) else { return nil }
        context.interpolationQuality = .none
        context.concatenate(CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: CGFloat(height), ty: CGFloat(width)))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func scaled(_ image: CGImage, by scale: CGFloat) -> CGImage? {
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = context(width: width, height: height, like: image) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func copyRows(of image: CGImage, from: Int, to: Int) -> CGImage? {
        guard to > from,
              let slice = image.cropping(to: CGRect(x: 0, y: from, width: image.width, height: to - from)),
              let context = context(width: image.width, height: to - from, like: image) else { return nil }
        context.interpolationQuality = .none
        context.draw(slice, in: CGRect(x: 0, y: 0, width: image.width, height: to - from))
        return context.makeImage()
    }

    private static func context(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        var spaces = [srgb]
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput {
            spaces.insert(space, at: 0)
        }
        for space in spaces {
            if let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                return context
            }
        }
        return nil
    }
}
