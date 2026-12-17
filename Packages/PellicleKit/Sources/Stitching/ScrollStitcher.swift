import CoreGraphics

/// Builds one tall image from frames of a vertically scrolled area, one frame at a time.
/// Each accepted frame keeps only the rows it adds plus its bottom band, so memory grows with
/// the stitched height rather than with the number of frames.
public struct ScrollStitcher: Sendable {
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

    private struct Piece: Sendable {
        let image: CGImage
        let firstRow: Int
        let offset: Int
    }

    public let options: Options
    public private(set) var frameWidth = 0
    public private(set) var frameHeight = 0
    private var pieces: [Piece] = []
    private var bottomBand: Int?
    private var topBand: Int?
    private var lastSignature: FrameSignature?

    public init(options: Options = Options()) {
        self.options = options
    }

    public var frameCount: Int { pieces.count }

    public var offsets: [Int] { pieces.map(\.offset) }

    /// Height in pixels of the image `compose()` would return.
    public var height: Int {
        pieces.isEmpty ? 0 : frameHeight + pieces.reduce(0) { $0 + $1.offset }
    }

    /// `scrollHint` is the scroll distance in pixels since the last accepted frame, used when the
    /// images alone can't tell where the new frame belongs.
    public mutating func add(_ image: CGImage, scrollHint: Int? = nil) -> Outcome {
        guard let signature = FrameSignature(
            image: image, columns: options.signatureColumns, ignoredTrailingFraction: options.ignoredTrailingFraction
        ) else { return .unreadable }

        guard let lastSignature else {
            frameWidth = image.width
            frameHeight = image.height
            pieces = [Piece(image: image, firstRow: 0, offset: 0)]
            self.lastSignature = signature
            return .started
        }
        guard image.width == frameWidth, image.height == frameHeight else { return .sizeMismatch }

        let known = topBand.flatMap { top in bottomBand.map { (top: top, bottom: $0) } }
        let match = FrameMatcher.match(lastSignature, signature, knownBands: known, scrollHint: scrollHint, options: options.matcher)
        switch match.result {
        case .offset(let offset):
            let firstRow = frameHeight - match.bottomBand - offset
            guard let rows = Self.copyRows(of: image, from: firstRow, to: frameHeight) else { return .unreadable }
            pieces.append(Piece(image: rows, firstRow: firstRow, offset: offset))
            bottomBand = min(bottomBand ?? match.bottomBand, match.bottomBand)
            topBand = min(topBand ?? match.topBand, match.topBand)
            self.lastSignature = signature
            return .appended(offset: offset)
        case .duplicate:
            return .duplicate
        case .noMatch:
            return .noMatch
        case .ambiguous:
            return .ambiguous
        }
    }

    /// The first frame's top band once, the moving content stacked, the last frame's bottom band once.
    /// A scale below 1 gives a cheap preview.
    public func compose(scale: CGFloat = 1, maxPixels: Int = 1 << 28) -> CGImage? {
        guard let first = pieces.first else { return nil }
        let band = bottomBand ?? 0
        let total = height
        let outputWidth = max(1, Int((CGFloat(frameWidth) * scale).rounded()))
        let outputHeight = max(1, Int((CGFloat(total) * scale).rounded()))
        guard outputWidth * outputHeight <= maxPixels,
              let context = Self.context(width: outputWidth, height: outputHeight, like: first.image) else { return nil }
        context.interpolationQuality = scale == 1 ? .none : .medium

        func draw(_ piece: Piece, rows: Range<Int>, at top: Int) {
            guard !rows.isEmpty,
                  let slice = piece.image.cropping(to: CGRect(x: 0, y: rows.lowerBound - piece.firstRow, width: frameWidth, height: rows.count))
            else { return }
            // Whole output pixels on both edges, so scaled slices meet without a seam.
            let upper = (CGFloat(total - top) * scale).rounded()
            let lower = (CGFloat(total - top - rows.count) * scale).rounded()
            let destination = CGRect(x: 0, y: lower, width: CGFloat(outputWidth), height: upper - lower)
            context.draw(slice, in: destination)
        }

        draw(first, rows: 0..<(frameHeight - band), at: 0)
        var top = frameHeight - band
        for piece in pieces.dropFirst() {
            draw(piece, rows: (frameHeight - band - piece.offset)..<(frameHeight - band), at: top)
            top += piece.offset
        }
        if let last = pieces.last {
            draw(last, rows: (frameHeight - band)..<frameHeight, at: top)
        }
        return context.makeImage()
    }

    public struct Result: Sendable {
        public let image: CGImage
        public let outcomes: [Outcome]
    }

    public static func stitch(_ frames: [CGImage], scrollHints: [Int?] = [], options: Options = Options()) -> Result? {
        var stitcher = ScrollStitcher(options: options)
        let outcomes = frames.enumerated().map { stitcher.add($1, scrollHint: scrollHints.indices.contains($0) ? scrollHints[$0] : nil) }
        guard let image = stitcher.compose() else { return nil }
        return Result(image: image, outcomes: outcomes)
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
