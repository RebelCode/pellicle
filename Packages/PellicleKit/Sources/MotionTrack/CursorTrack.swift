import Foundation

/// What a recording logged about the pointer, so the editor can draw its own cursor and zoom to clicks.
/// Positions are fractions of the recorded area from its top-left corner, so 0...1 is inside it; times are
/// seconds on the recording's own timeline, with pauses already cut out.
public struct CursorTrack: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// The recorded area in points, which sizes the cursor against the video.
    public var areaWidth: Double
    public var areaHeight: Double
    public var times: [Double]
    public var xs: [Double]
    public var ys: [Double]
    /// For each sample, its index in `shapes`, or -1 when the shape wasn't read.
    public var shapeIndices: [Int]
    public var clicks: [CursorClick]
    public var shapes: [CursorShape]
    /// The recording asked for a cursor, so the editor starts with one.
    public var cursorShown: Bool

    public init(
        areaWidth: Double, areaHeight: Double, times: [Double] = [], xs: [Double] = [], ys: [Double] = [],
        shapeIndices: [Int] = [], clicks: [CursorClick] = [], shapes: [CursorShape] = [], cursorShown: Bool = true
    ) {
        version = Self.currentVersion
        self.areaWidth = areaWidth
        self.areaHeight = areaHeight
        self.times = times
        self.xs = xs
        self.ys = ys
        self.shapeIndices = shapeIndices.count == times.count ? shapeIndices : Array(repeating: -1, count: times.count)
        self.clicks = clicks
        self.shapes = shapes
        self.cursorShown = cursorShown
    }

    public var isEmpty: Bool { times.isEmpty }

    /// The most a track can hold. The file sits on disk where anything can edit it, and the editor sizes buffers
    /// and loops from these values, so a track past any of them is treated as damaged.
    public struct Limits: Sendable {
        public var maxDuration: Double
        public var maxSamples: Int
        public var maxClicks: Int
        public var maxShapes: Int
        /// Positions are fractions of the area; the pointer can leave it, but never by more than a few screens.
        public var maxCoordinate: Double
        public var maxArea: Double
        public var maxShapeSide: Double
        public var maxShapeBytes: Int

        public static let standard = Limits(
            maxDuration: 86_400, maxSamples: 86_400 * 120, maxClicks: 500_000, maxShapes: 256,
            maxCoordinate: 16, maxArea: 100_000, maxShapeSide: 1_024, maxShapeBytes: 1 << 20
        )
    }

    /// Bigger than a day of samples at 120 a second, which is the most `Limits.standard` lets through.
    public static let maxFileBytes = 400_000_000

    /// A track that's damaged, edited, or past the limits is treated as missing.
    public var isConsistent: Bool { isValid(within: .standard) }

    public func isValid(within limits: Limits) -> Bool {
        guard times.count <= limits.maxSamples, clicks.count <= limits.maxClicks, shapes.count <= limits.maxShapes,
              xs.count == times.count, ys.count == times.count, shapeIndices.count == times.count,
              areaWidth.isFinite, areaHeight.isFinite, areaWidth > 0, areaHeight > 0,
              areaWidth <= limits.maxArea, areaHeight <= limits.maxArea else { return false }
        let time = 0...limits.maxDuration
        let coordinate = -limits.maxCoordinate...limits.maxCoordinate
        var previous = -Double.infinity
        for index in times.indices {
            let t = times[index]
            guard time.contains(t), t >= previous, coordinate.contains(xs[index]), coordinate.contains(ys[index]),
                  (-1..<shapes.count).contains(shapeIndices[index]) else { return false }
            previous = t
        }
        let side = 0...limits.maxShapeSide
        return clicks.allSatisfy { time.contains($0.time) && coordinate.contains($0.x) && coordinate.contains($0.y) }
            && shapes.allSatisfy { shape in
                shape.png.count <= limits.maxShapeBytes && shape.width > 0 && shape.height > 0
                    && side.contains(shape.width) && side.contains(shape.height)
                    && (0...shape.width).contains(shape.hotX) && (0...shape.height).contains(shape.hotY)
            }
    }

    /// Whether the track belongs to a recording this long: nothing in it may come after the end, give or take
    /// the last frame's worth of time.
    public func fits(duration: Double) -> Bool {
        guard duration.isFinite, duration > 0 else { return false }
        let end = duration + 1
        return (times.last ?? 0) <= end && clicks.allSatisfy { $0.time <= end }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// Nil for a file from a newer version or one that doesn't hold together.
    public static func decode(_ data: Data) -> CursorTrack? {
        guard data.count <= maxFileBytes, let track = try? JSONDecoder().decode(CursorTrack.self, from: data),
              track.version <= currentVersion, track.isConsistent else { return nil }
        return track
    }
}

public struct CursorClick: Codable, Equatable, Sendable {
    public var time: Double
    public var x: Double
    public var y: Double

    public init(time: Double, x: Double, y: Double) {
        self.time = time
        self.x = x
        self.y = y
    }
}

/// A cursor image as the system drew it, sized in points with its hot spot from the top-left corner.
public struct CursorShape: Codable, Equatable, Sendable {
    public var png: Data
    public var width: Double
    public var height: Double
    public var hotX: Double
    public var hotY: Double

    public init(png: Data, width: Double, height: Double, hotX: Double, hotY: Double) {
        self.png = png
        self.width = width
        self.height = height
        self.hotX = hotX
        self.hotY = hotY
    }
}

/// Collects pointer samples on the host clock while a recording runs, then places them on the recording's timeline.
public struct CursorLog: Sendable {
    private var times: [Double] = []
    private var xs: [Double] = []
    private var ys: [Double] = []
    private var shapeIndices: [Int] = []
    private var clicks: [CursorClick] = []
    public private(set) var shapes: [CursorShape] = []

    public init() {}

    public var sampleCount: Int { times.count }
    public var clickCount: Int { clicks.count }

    /// x and y are fractions of the area from its top-left corner; points outside it are kept, since the pointer can leave and come back.
    public mutating func add(hostTime: Double, x: Double, y: Double, shape: Int = -1) {
        guard x.isFinite, y.isFinite, hostTime.isFinite else { return }
        if let last = times.last, hostTime <= last { return }
        times.append(hostTime)
        xs.append(Self.rounded(x))
        ys.append(Self.rounded(y))
        shapeIndices.append(shape)
    }

    public mutating func click(hostTime: Double, x: Double, y: Double) {
        guard x.isFinite, y.isFinite, hostTime.isFinite else { return }
        clicks.append(CursorClick(time: hostTime, x: Self.rounded(x), y: Self.rounded(y)))
    }

    /// The index of this shape, adding it the first time it's seen.
    public mutating func index(of shape: CursorShape) -> Int {
        if let index = shapes.firstIndex(of: shape) { return index }
        shapes.append(shape)
        return shapes.count - 1
    }

    /// Forgets the samples and clicks, as when a recording restarts; the shapes stay, since they're the same cursors.
    public mutating func reset() {
        times = []
        xs = []
        ys = []
        shapeIndices = []
        clicks = []
    }

    /// Maps every host time through `timeline`, which returns the recording time or nil for a moment that wasn't recorded.
    public func track(areaWidth: Double, areaHeight: Double, cursorShown: Bool, timeline: (Double) -> Double?) -> CursorTrack {
        var track = CursorTrack(areaWidth: areaWidth, areaHeight: areaHeight, cursorShown: cursorShown)
        for index in times.indices {
            guard let time = timeline(times[index]), time >= 0 else { continue }
            if let last = track.times.last, time <= last { continue }
            track.times.append(Self.rounded(time))
            track.xs.append(xs[index])
            track.ys.append(ys[index])
            track.shapeIndices.append(shapeIndices[index])
        }
        track.clicks = clicks.compactMap { click in
            timeline(click.time).map { CursorClick(time: Self.rounded($0), x: click.x, y: click.y) }
        }.sorted { $0.time < $1.time }
        track.shapes = shapes
        return track
    }

    /// Four decimals keep a 4K frame's pixel and a tenth of a millisecond, and halve the file.
    private static func rounded(_ value: Double) -> Double {
        (value * 10_000).rounded() / 10_000
    }
}
