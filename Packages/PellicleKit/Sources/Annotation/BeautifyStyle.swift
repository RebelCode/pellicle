import CoreGraphics
import Foundation

public struct BeautifyStyle: Codable, Sendable, Equatable {
    public enum Background: Codable, Sendable, Equatable {
        case none
        case solid(RGBAColor)
        case gradient(RGBAColor, RGBAColor)
        /// The colour along the capture's own edges, worked out at render time so the frame blends into the image.
        case balanced
        case wallpaper(String)
        case image(URL)
    }

    public enum Aspect: String, Codable, Sendable, CaseIterable {
        case auto, square, standard, photo, widescreen, wide, portrait, story, custom

        /// Width over height; nil for auto and for custom, whose ratio lives on the style.
        public var ratio: CGFloat? {
            switch self {
            case .auto, .custom: nil
            case .square: 1
            case .standard: 4.0 / 3.0
            case .photo: 3.0 / 2.0
            case .widescreen: 16.0 / 10.0
            case .wide: 16.0 / 9.0
            case .portrait: 4.0 / 5.0
            case .story: 9.0 / 16.0
            }
        }

        public var title: String {
            switch self {
            case .auto: "Auto"
            case .square: "1:1"
            case .standard: "4:3"
            case .photo: "3:2"
            case .widescreen: "16:10"
            case .wide: "16:9"
            case .portrait: "4:5"
            case .story: "9:16"
            case .custom: "Custom"
            }
        }
    }

    /// Where the image sits on the canvas. Off-centre, it sits flush against that edge with square corners there.
    public enum Alignment: String, Codable, Sendable, CaseIterable {
        case topLeading, top, topTrailing, leading, center, trailing, bottomLeading, bottom, bottomTrailing

        /// -1 for the left edge, 0 for the middle, 1 for the right edge.
        public var horizontal: Int {
            switch self {
            case .topLeading, .leading, .bottomLeading: -1
            case .top, .center, .bottom: 0
            case .topTrailing, .trailing, .bottomTrailing: 1
            }
        }

        /// -1 for the top edge, 0 for the middle, 1 for the bottom edge.
        public var vertical: Int {
            switch self {
            case .topLeading, .top, .topTrailing: -1
            case .leading, .center, .trailing: 0
            case .bottomLeading, .bottom, .bottomTrailing: 1
            }
        }

        public var title: String {
            switch self {
            case .topLeading: "Top left"
            case .top: "Top"
            case .topTrailing: "Top right"
            case .leading: "Left"
            case .center: "Center"
            case .trailing: "Right"
            case .bottomLeading: "Bottom left"
            case .bottom: "Bottom"
            case .bottomTrailing: "Bottom right"
            }
        }
    }

    public enum BorderTone: String, Codable, Sendable, CaseIterable {
        case light, dark

        public var color: RGBAColor {
            switch self {
            case .light: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.5)
            case .dark: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.28)
            }
        }
    }

    public var enabled: Bool
    public var padding: CGFloat
    public var background: Background
    public var cornerRadius: CGFloat
    public var shadow: Bool
    public var aspect: Aspect
    /// Width and height of the custom aspect ratio.
    public var customRatio: CGSize
    public var alignment: Alignment
    /// A band of the capture's edge colour between the image and its rounded frame.
    public var inset: CGFloat
    /// Width of a translucent rim around the frame.
    public var border: CGFloat
    public var borderTone: BorderTone

    public init(
        enabled: Bool = false, padding: CGFloat = 64, background: Background = BeautifyStyle.gradients[0],
        cornerRadius: CGFloat = 12, shadow: Bool = true, aspect: Aspect = .auto, customRatio: CGSize = CGSize(width: 2, height: 1),
        alignment: Alignment = .center, inset: CGFloat = 0, border: CGFloat = 0, borderTone: BorderTone = .light
    ) {
        self.enabled = enabled
        self.padding = padding
        self.background = background
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.aspect = aspect
        self.customRatio = customRatio
        self.alignment = alignment
        self.inset = inset
        self.border = border
        self.borderTone = borderTone
    }

    /// Fields a newer build added, or values it knows and this one doesn't, fall back to the defaults.
    public init(from decoder: Decoder) throws {
        let fallback = BeautifyStyle()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled
        padding = try container.decodeIfPresent(CGFloat.self, forKey: .padding) ?? fallback.padding
        background = (try? container.decodeIfPresent(Background.self, forKey: .background)) ?? fallback.background
        cornerRadius = try container.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? fallback.cornerRadius
        shadow = try container.decodeIfPresent(Bool.self, forKey: .shadow) ?? fallback.shadow
        aspect = (try? container.decodeIfPresent(Aspect.self, forKey: .aspect)) ?? fallback.aspect
        customRatio = try container.decodeIfPresent(CGSize.self, forKey: .customRatio) ?? fallback.customRatio
        alignment = (try? container.decodeIfPresent(Alignment.self, forKey: .alignment)) ?? fallback.alignment
        inset = try container.decodeIfPresent(CGFloat.self, forKey: .inset) ?? fallback.inset
        border = try container.decodeIfPresent(CGFloat.self, forKey: .border) ?? fallback.border
        borderTone = (try? container.decodeIfPresent(BorderTone.self, forKey: .borderTone)) ?? fallback.borderTone
    }

    /// Width over height of the canvas, or nil to fit the image.
    public var ratio: CGFloat? {
        guard aspect == .custom else { return aspect.ratio }
        guard customRatio.width > 0, customRatio.height > 0 else { return nil }
        return customRatio.width / customRatio.height
    }

    func sanitized() -> BeautifyStyle {
        let defaults = BeautifyStyle()
        var style = self
        style.padding = padding.clamped(to: 0...1000, orElse: defaults.padding)
        style.cornerRadius = cornerRadius.clamped(to: 0...1000, orElse: defaults.cornerRadius)
        style.inset = inset.clamped(to: 0...200, orElse: defaults.inset)
        style.border = border.clamped(to: 0...200, orElse: defaults.border)
        if customRatio.width.isFinite && customRatio.height.isFinite {
            style.customRatio = CGSize(width: customRatio.width.clamped(to: 0.1...100, orElse: 1), height: customRatio.height.clamped(to: 0.1...100, orElse: 1))
        } else {
            style.customRatio = defaults.customRatio
        }
        return style
    }

    public static let gradients: [Background] = [
        .gradient(RGBAColor(hex: 0x5B8DEF), RGBAColor(hex: 0xA77BF3)),
        .gradient(RGBAColor(hex: 0xFF9A6B), RGBAColor(hex: 0xF25F8C)),
        .gradient(RGBAColor(hex: 0x3CC9A6), RGBAColor(hex: 0x2B7FD9)),
        .gradient(RGBAColor(hex: 0xFFD36B), RGBAColor(hex: 0xFF7E5F)),
        .gradient(RGBAColor(hex: 0x2E3A59), RGBAColor(hex: 0x111827)),
        .gradient(RGBAColor(hex: 0xE8ECF3), RGBAColor(hex: 0xC9D3E3)),
    ]

    public static let solids: [Background] = [
        .solid(RGBAColor(hex: 0xFFFFFF)),
        .solid(RGBAColor(hex: 0xF1EEE8)),
        .solid(RGBAColor(hex: 0x1F2329)),
        .solid(RGBAColor(hex: 0x4F6BED)),
        .solid(RGBAColor(hex: 0x37B37E)),
        .solid(RGBAColor(hex: 0xF0A04B)),
    ]
}
