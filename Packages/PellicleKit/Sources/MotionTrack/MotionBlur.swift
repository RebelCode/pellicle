import CoreGraphics
import Foundation

/// Blur on fast zooms, pans and cursor moves, as a camera shutter left open for part of each frame would make.
public struct MotionBlur: Codable, Equatable, Sendable {
    /// Sub-frames averaged into each blurred frame.
    public static let samples = 8
    /// A zoom edge or cursor that travels less than this many output pixels in the shutter time stays sharp.
    public static let threshold: CGFloat = 1.5

    public var isOn: Bool
    /// 0...1; 1 keeps the shutter open for a whole frame.
    public var strength: Double

    public init(isOn: Bool = false, strength: Double = 0.5) {
        self.isOn = isOn
        self.strength = strength
    }

    public var isValid: Bool { strength.isFinite && (0...1).contains(strength) }

    /// Seconds the shutter stays open at this frame rate; 0 when blur is off.
    public func shutter(frameRate: Double) -> Double {
        guard isOn, frameRate.isFinite, frameRate > 0 else { return 0 }
        return min(max(strength, 0), 1) / frameRate
    }

    /// The moments a blurred frame at time averages, spread evenly across the shutter and centred on time.
    public static func sampleTimes(at time: Double, shutter: Double, count: Int = samples) -> [Double] {
        guard shutter > 0, count > 1 else { return [time] }
        return (0..<count).map { time - shutter / 2 + shutter * Double($0) / Double(count - 1) }
    }

    /// How far, in output pixels, the edges of a zoom's crop move between two moments: the most any corner travels.
    public static func cropTravel(from a: CGRect, to b: CGRect, outputSize: CGSize) -> CGFloat {
        guard a.width > 0, b.width > 0 else { return 0 }
        // Each crop fills the output, so a corner of the output maps to a corner of the crop; how far that point of
        // the source moves on screen is its move in crop units times the output size.
        let corners = [(a.minX, a.minY, b.minX, b.minY), (a.maxX, a.maxY, b.maxX, b.maxY)]
        return corners.map { corner in
            let dx = (corner.2 - corner.0) / b.width * outputSize.width
            let dy = (corner.3 - corner.1) / b.height * outputSize.height
            return (dx * dx + dy * dy).squareRoot()
        }.max() ?? 0
    }

    /// The length of a path through points, in the points' own units.
    public static func travel(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { total, pair in
            let dx = pair.1.x - pair.0.x, dy = pair.1.y - pair.0.y
            return total + (dx * dx + dy * dy).squareRoot()
        }
    }
}
