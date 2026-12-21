import CoreGraphics

/// How clicks show in a recording: the colour, the size, a ring or a filled dot, and whether each click grows and fades.
public struct ClickHighlightStyle: Codable, Equatable, Sendable {
    public enum Tint: String, Codable, CaseIterable, Sendable {
        case accent, yellow, red, green, purple, white

        public var name: String {
            switch self {
            case .accent: "Accent Color"
            case .yellow: "Yellow"
            case .red: "Red"
            case .green: "Green"
            case .purple: "Purple"
            case .white: "White"
            }
        }

        /// sRGB components; nil follows the system accent colour.
        public var rgb: (red: Double, green: Double, blue: Double)? {
            switch self {
            case .accent: nil
            case .yellow: (1, 0.8, 0)
            case .red: (1, 0.23, 0.19)
            case .green: (0.2, 0.78, 0.35)
            case .purple: (0.69, 0.32, 0.87)
            case .white: (1, 1, 1)
            }
        }
    }

    public enum Shape: String, Codable, CaseIterable, Sendable {
        case ring, filled

        public var title: String {
            switch self {
            case .ring: "Ring"
            case .filled: "Filled"
            }
        }
    }

    public enum Size: String, Codable, CaseIterable, Sendable {
        case small, medium, large

        public var diameter: CGFloat {
            switch self {
            case .small: 40
            case .medium: 56
            case .large: 76
            }
        }

        public var title: String {
            switch self {
            case .small: "Small"
            case .medium: "Medium"
            case .large: "Large"
            }
        }
    }

    public var tint: Tint
    public var size: Size
    public var shape: Shape
    public var animated: Bool

    public init(tint: Tint = .accent, size: Size = .medium, shape: Shape = .ring, animated: Bool = true) {
        self.tint = tint
        self.size = size
        self.shape = shape
        self.animated = animated
    }

    public static let standard = ClickHighlightStyle()

    public var diameter: CGFloat { size.diameter }

    /// Thicker on bigger rings so all three read as the same mark.
    public var lineWidth: CGFloat { shape == .ring ? (diameter / 16).rounded(.up) : 0 }

    public var fillOpacity: Double { shape == .ring ? 0.18 : 0.5 }

    public var strokeOpacity: Double { shape == .ring ? 0.9 : 0 }

    /// An animated click starts this small and grows to full size while it fades; a still one shows at full size.
    public var startScale: CGFloat { animated ? 0.3 : 1 }

    /// Seconds an animated click takes to grow and fade.
    public static let pulseDuration = 0.4

    /// A still click stays while the button is held, and at least this long so a quick tap is seen in the recording.
    public static let minimumHold = 0.2

    /// Seconds a still click takes to go once it is released.
    public static let releaseDuration = 0.12

    private enum CodingKeys: String, CodingKey {
        case tint, size, shape, animated
    }

    /// Unknown or missing values fall back to the standard style, so settings from another version still load.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = ClickHighlightStyle.standard
        tint = (try? container.decodeIfPresent(Tint.self, forKey: .tint)) ?? standard.tint
        size = (try? container.decodeIfPresent(Size.self, forKey: .size)) ?? standard.size
        shape = (try? container.decodeIfPresent(Shape.self, forKey: .shape)) ?? standard.shape
        animated = (try? container.decodeIfPresent(Bool.self, forKey: .animated)) ?? standard.animated
    }
}
