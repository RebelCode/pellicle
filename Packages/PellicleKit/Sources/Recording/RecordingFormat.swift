import CoreGraphics

/// Frame rates a recording can run at. 120 only helps on a display that refreshes that fast, so it's offered there alone.
public enum RecordingFrameRate {
    public static let standard = [15, 24, 30, 60]
    public static let high = 120

    public static func choices(maximumDisplayRate: Int) -> [Int] {
        maximumDisplayRate >= high ? standard + [high] : standard
    }
}

/// The largest size a recording is written at, chosen before it starts. A cap only ever scales down.
public enum RecordingResolution: String, CaseIterable, Sendable {
    /// Every pixel the display has, so Retina screens record at twice their point size.
    case native
    /// One pixel per point.
    case oneX
    case p2160
    case p1440
    case p1080
    case p720

    /// The shorter side a fixed cap allows; nil for the native and point sizes.
    public var shortSide: Int? {
        switch self {
        case .native, .oneX: nil
        case .p2160: 2160
        case .p1440: 1440
        case .p1080: 1080
        case .p720: 720
        }
    }

    /// The pixel size to record an area at, from its size in points and the display's pixels per point.
    /// Both sides come out even, which the encoders need, and the aspect ratio holds.
    public func outputSize(points: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let native = CGSize(width: points.width * max(scale, 1), height: points.height * max(scale, 1))
        var target = native
        switch self {
        case .native:
            break
        case .oneX:
            target = points
        case .p2160, .p1440, .p1080, .p720:
            let short = min(native.width, native.height)
            if let cap = shortSide, short > CGFloat(cap) {
                let factor = CGFloat(cap) / short
                target = CGSize(width: native.width * factor, height: native.height * factor)
            }
        }
        return (Self.even(target.width), Self.even(target.height))
    }

    private static func even(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded()) / 2 * 2)
    }
}
