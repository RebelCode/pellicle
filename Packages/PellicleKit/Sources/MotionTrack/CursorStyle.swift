import Foundation

/// How the editor draws the cursor over a recording that logged one.
public struct CursorStyle: Codable, Equatable, Sendable {
    /// What the drawn cursor looks like.
    public enum Shape: String, Codable, CaseIterable, Sendable {
        /// The cursors the recording logged, an arrow over a button turning into a hand.
        case recorded
        /// The standard arrow throughout.
        case arrow
        /// A round dot centred on the pointer.
        case dot
        /// The logged cursors on a soft disc in the highlight colour.
        case highlight

        public var title: String {
            switch self {
            case .recorded: "System"
            case .arrow: "Arrow"
            case .dot: "Dot"
            case .highlight: "Highlight"
            }
        }
    }

    /// The size slider's range; files from before the slider used 1, 1.5, 2 and 3, all inside it.
    public static let sizeRange = 0.5...3.0
    /// Seconds the smoothing spring takes to settle; long enough to iron out a shaky hand, short enough to stay on target.
    public static let smoothTime = 0.12

    public var isVisible: Bool
    public var smoothing: Bool
    public var size: Double
    public var clickRipple: Bool
    public var shape: Shape
    /// The ripple and highlight colour; nil follows the Mac's accent colour.
    public var color: CursorColor?
    /// Fades the cursor out while it rests and back in when it moves.
    public var hidesWhenIdle: Bool

    public init(
        isVisible: Bool = true, smoothing: Bool = true, size: Double = 1, clickRipple: Bool = false,
        shape: Shape = .recorded, color: CursorColor? = nil, hidesWhenIdle: Bool = false
    ) {
        self.isVisible = isVisible
        self.smoothing = smoothing
        self.size = size
        self.clickRipple = clickRipple
        self.shape = shape
        self.color = color
        self.hidesWhenIdle = hidesWhenIdle
    }

    private enum CodingKeys: String, CodingKey {
        case isVisible, smoothing, size, clickRipple, shape, color, hidesWhenIdle
    }

    /// Styles written before shapes, colours and idle hiding existed read with those at their defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isVisible = try container.decode(Bool.self, forKey: .isVisible)
        smoothing = try container.decode(Bool.self, forKey: .smoothing)
        size = try container.decode(Double.self, forKey: .size)
        clickRipple = try container.decode(Bool.self, forKey: .clickRipple)
        shape = (try? container.decodeIfPresent(Shape.self, forKey: .shape)) ?? .recorded
        color = try? container.decodeIfPresent(CursorColor.self, forKey: .color)
        hidesWhenIdle = (try? container.decodeIfPresent(Bool.self, forKey: .hidesWhenIdle)) ?? false
    }

    /// A style read from disk draws nothing outlandish: the size stays within what the editor offers, give or take.
    public var isValid: Bool { size.isFinite && (0.5...4).contains(size) && (color?.isValid ?? true) }
}

/// An sRGB colour with components from 0 to 1.
public struct CursorColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var isValid: Bool { [red, green, blue].allSatisfy { $0.isFinite && (0...1).contains($0) } }

    /// The colours the editor offers next to the accent colour.
    public static let swatches = [
        CursorColor(red: 1, green: 0.8, blue: 0.0),
        CursorColor(red: 1, green: 0.27, blue: 0.23),
        CursorColor(red: 0.2, green: 0.78, blue: 0.35),
        CursorColor(red: 0.69, green: 0.32, blue: 0.87),
        CursorColor(red: 1, green: 1, blue: 1),
    ]
}
