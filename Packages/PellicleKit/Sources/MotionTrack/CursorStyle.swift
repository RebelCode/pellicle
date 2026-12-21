import Foundation

/// How the editor draws the cursor over a recording that logged one.
public struct CursorStyle: Codable, Equatable, Sendable {
    public static let sizes = [1.0, 1.5, 2.0, 3.0]
    /// Seconds the smoothing spring takes to settle; long enough to iron out a shaky hand, short enough to stay on target.
    public static let smoothTime = 0.12

    public var isVisible: Bool
    public var smoothing: Bool
    public var size: Double
    public var clickRipple: Bool

    public init(isVisible: Bool = true, smoothing: Bool = true, size: Double = 1, clickRipple: Bool = false) {
        self.isVisible = isVisible
        self.smoothing = smoothing
        self.size = size
        self.clickRipple = clickRipple
    }

    /// A style read from disk draws nothing outlandish: the size stays within what the editor offers, give or take.
    public var isValid: Bool { size.isFinite && (0.5...4).contains(size) }
}
