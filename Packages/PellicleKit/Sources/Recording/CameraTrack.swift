import CoreGraphics
import Foundation

/// The camera as a recording kept it: its picture is a movie of its own beside the recording, and this says where the
/// bubble sat while recording, so the editor can put it back there or anywhere else. Times are seconds on the
/// recording's own timeline; frames are fractions of the recorded area from its top-left corner.
public struct CameraTrack: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxPlacements = 100_000
    public static let maxFileBytes = 20_000_000

    public struct Placement: Codable, Equatable, Sendable {
        public var time: Double
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        /// The camera filled the whole area.
        public var fullFrame: Bool
        /// The bubble stood aside, as it does while Presenter Overlay shows the person.
        public var hidden: Bool

        public init(time: Double, frame: CGRect, fullFrame: Bool = false, hidden: Bool = false) {
            self.time = time
            x = frame.minX
            y = frame.minY
            width = frame.width
            height = frame.height
            self.fullFrame = fullFrame
            self.hidden = hidden
        }

        public var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }

        /// The bubble in pixels from the top-left corner of a picture cut from a recording of source pixels, at the
        /// recording's density. A crop to another shape keeps the bubble's shape and its gap to the nearest edges.
        public func rect(in picture: CGSize, source: CGSize) -> CGRect {
            guard picture.width > 0, picture.height > 0, source.width > 0, source.height > 0 else { return .zero }
            let density = max(picture.width / source.width, picture.height / source.height)
            let size = CGSize(width: min(width * source.width * density, picture.width), height: min(height * source.height * density, picture.height))
            func place(_ start: Double, _ length: Double, extent: CGFloat, sourceExtent: CGFloat, size: CGFloat) -> CGFloat {
                let middle = start + length / 2
                let origin: CGFloat
                if abs(middle - 0.5) < 0.1 {
                    origin = CGFloat(middle) * extent - size / 2
                } else if middle < 0.5 {
                    origin = CGFloat(start) * sourceExtent * density
                } else {
                    origin = extent - CGFloat(1 - start - length) * sourceExtent * density - size
                }
                return min(max(origin, 0), extent - size)
            }
            return CGRect(
                x: place(x, width, extent: picture.width, sourceExtent: source.width, size: size.width),
                y: place(y, height, extent: picture.height, sourceExtent: source.height, size: size.height),
                width: size.width, height: size.height
            )
        }
    }

    public var version: Int
    public var shape: CameraLayout.Shape
    public var mirrored: Bool
    /// The recorded area in points.
    public var areaWidth: Double
    public var areaHeight: Double
    /// Where on the recording's timeline the camera movie's first frame belongs.
    public var start: Double
    public var placements: [Placement]

    public init(shape: CameraLayout.Shape, mirrored: Bool, areaWidth: Double, areaHeight: Double, start: Double = 0, placements: [Placement] = []) {
        version = Self.currentVersion
        self.shape = shape
        self.mirrored = mirrored
        self.areaWidth = areaWidth
        self.areaHeight = areaHeight
        self.start = start
        self.placements = placements
    }

    public var isConsistent: Bool {
        guard version <= Self.currentVersion, placements.count <= Self.maxPlacements, start.isFinite, abs(start) <= 86_400,
              areaWidth.isFinite, areaHeight.isFinite, areaWidth > 0, areaHeight > 0, areaWidth <= 100_000, areaHeight <= 100_000 else { return false }
        var previous = -Double.infinity
        for placement in placements {
            let values = [placement.time, placement.x, placement.y, placement.width, placement.height]
            guard values.allSatisfy(\.isFinite), placement.time >= previous, (0...86_400).contains(placement.time),
                  (-4...4).contains(placement.x), (-4...4).contains(placement.y),
                  (0...4).contains(placement.width), (0...4).contains(placement.height) else { return false }
            previous = placement.time
        }
        return true
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) -> CameraTrack? {
        guard data.count <= maxFileBytes, let track = try? JSONDecoder().decode(CameraTrack.self, from: data), track.isConsistent else { return nil }
        return track
    }

    /// The placement in force at time; the first one before it starts.
    public func placement(at time: Double) -> Placement? {
        guard !placements.isEmpty else { return nil }
        var low = 0, high = placements.count
        while low < high {
            let mid = (low + high) / 2
            if placements[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        return placements[max(0, low - 1)]
    }

    /// How the bubble first sat, as the editor's starting layout: the first placement that wasn't filling the area.
    public var initialLayout: CameraLayout {
        let bubble = placements.first { !$0.fullFrame && !$0.hidden && $0.width > 0 && $0.height > 0 }
        guard let bubble else { return CameraLayout(shape: shape, mirrored: mirrored) }
        let pointsHigh = bubble.height * areaHeight
        let shortSide = min(areaWidth, areaHeight)
        return CameraLayout(
            shape: shape, size: min(max(pointsHigh / shortSide, CameraLayout.sizeRange.lowerBound), CameraLayout.sizeRange.upperBound),
            centerX: bubble.x + bubble.width / 2, centerY: bubble.y + bubble.height / 2, mirrored: mirrored
        )
    }
}

/// Where the editor draws the camera: shown or not, its shape, its height as a share of the picture's shorter side,
/// and its centre as a fraction of the picture from the top-left corner.
public struct CameraLayout: Codable, Equatable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case circle, roundedRect, square

        /// Width over height.
        public var aspect: CGFloat { self == .roundedRect ? 4.0 / 3.0 : 1 }

        public var title: String {
            switch self {
            case .circle: "Circle"
            case .roundedRect: "Rounded"
            case .square: "Square"
            }
        }
    }

    public static let sizeRange = 0.12...0.7

    public var isVisible: Bool
    public var shape: Shape
    public var size: Double
    public var centerX: Double
    public var centerY: Double
    public var mirrored: Bool

    public init(isVisible: Bool = true, shape: Shape = .circle, size: Double = 0.3, centerX: Double = 0.82, centerY: Double = 0.75, mirrored: Bool = true) {
        self.isVisible = isVisible
        self.shape = shape
        self.size = size
        self.centerX = centerX
        self.centerY = centerY
        self.mirrored = mirrored
    }

    public var isValid: Bool {
        [size, centerX, centerY].allSatisfy(\.isFinite) && (0.05...1).contains(size) && (-1...2).contains(centerX) && (-1...2).contains(centerY)
    }

    /// The bubble in a picture of this size, in pixels from the top-left corner, kept inside the picture.
    public func frame(in picture: CGSize) -> CGRect {
        let height = (min(picture.width, picture.height) * CGFloat(min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound))).rounded()
        let width = min((height * shape.aspect).rounded(), picture.width)
        let x = min(max(CGFloat(centerX) * picture.width - width / 2, 0), max(picture.width - width, 0))
        let y = min(max(CGFloat(centerY) * picture.height - height / 2, 0), max(picture.height - height, 0))
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    /// Corner radius for a bubble of this height.
    public func cornerRadius(height: CGFloat) -> CGFloat {
        switch shape {
        case .circle: height / 2
        case .roundedRect: (height * 0.16).rounded()
        case .square: (height * 0.06).rounded()
        }
    }

    /// The same layout with its centre moved by a drag of offset pixels over a picture of that size, kept inside it.
    public func moved(by offset: CGSize, in picture: CGSize) -> CameraLayout {
        guard picture.width > 0, picture.height > 0 else { return self }
        var layout = self
        let frame = frame(in: picture)
        let halfX = frame.width / 2 / picture.width, halfY = frame.height / 2 / picture.height
        // From where the bubble shows, which a centre near an edge can differ from.
        let shownX = Double(frame.midX / picture.width), shownY = Double(frame.midY / picture.height)
        layout.centerX = min(max(shownX + Double(offset.width / picture.width), Double(halfX)), Double(1 - halfX))
        layout.centerY = min(max(shownY + Double(offset.height / picture.height), Double(halfY)), Double(1 - halfY))
        return layout
    }
}

/// Where the camera bubble sat over a recording, logged on the host clock each time it changed.
public struct CameraPlacementLog: Sendable {
    private var hosts: [Double] = []
    private var entries: [CameraTrack.Placement] = []

    public init() {}

    public var count: Int { entries.count }

    /// frame is a fraction of the recorded area from its top-left corner. Moves under a hundredth of a percent are
    /// left out, so a still bubble logs once.
    public mutating func record(frame: CGRect, fullFrame: Bool, hidden: Bool, hostTime: Double) {
        guard hostTime.isFinite, entries.count < CameraTrack.maxPlacements,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite), frame.width > 0, frame.height > 0 else { return }
        func round(_ value: CGFloat) -> CGFloat { (value * 10_000).rounded() / 10_000 }
        let placement = CameraTrack.Placement(
            time: 0, frame: CGRect(x: round(frame.minX), y: round(frame.minY), width: round(frame.width), height: round(frame.height)),
            fullFrame: fullFrame, hidden: hidden
        )
        if let last = entries.last, last == placement { return }
        hosts.append(max(hostTime, hosts.last ?? hostTime))
        entries.append(placement)
    }

    public mutating func reset() {
        hosts = []
        entries = []
    }

    /// Maps every change through position, which puts a host time on the recording; a change made while paused
    /// lands where the pause is, so it holds from the moment the recording goes on.
    public func placements(position: (Double) -> Double) -> [CameraTrack.Placement] {
        var placements: [CameraTrack.Placement] = []
        for index in entries.indices {
            var placement = entries[index]
            let time = position(hosts[index])
            guard time.isFinite else { continue }
            placement.time = max((max(time, 0) * 1000).rounded() / 1000, placements.last?.time ?? 0)
            if let last = placements.last, last.time == placement.time {
                placements[placements.count - 1] = placement
            } else {
                placements.append(placement)
            }
        }
        return placements
    }
}
