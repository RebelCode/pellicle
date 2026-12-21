import CoreGraphics

public enum KeystrokePosition: String, CaseIterable, Codable, Sendable {
    case topLeft, top, topRight, bottomLeft, bottom, bottomRight

    public var isTop: Bool { [.topLeft, .top, .topRight].contains(self) }

    public var title: String {
        switch self {
        case .topLeft: "Top Left"
        case .top: "Top Center"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottom: "Bottom Center"
        case .bottomRight: "Bottom Right"
        }
    }
}

public enum KeystrokeSize: String, CaseIterable, Codable, Sendable {
    case small, medium, large

    /// Scales the keycaps on top of the fit to the area's width.
    public var factor: CGFloat {
        switch self {
        case .small: 0.78
        case .medium: 1
        case .large: 1.3
        }
    }
}

public enum KeystrokeStyle: String, CaseIterable, Codable, Sendable {
    case dark, light
}

/// Where the keystroke pill sits inside its band of the recorded area, in a y-up space.
public enum KeystrokeLayout {
    /// The keycap scale for an area: smaller in narrow areas, never past the chosen size.
    public static func scale(areaWidth: CGFloat, size: KeystrokeSize) -> CGFloat {
        min(1, max(0.62, areaWidth / 960)) * size.factor
    }

    /// The band of the area the overlay window covers: tall enough for the pill and its margin, at the top or bottom.
    public static func band(in area: CGRect, scale: CGFloat, position: KeystrokePosition) -> CGRect {
        let height = min(area.height, (132 * scale).rounded())
        let y = position.isTop ? area.maxY - height : area.minY
        return CGRect(x: area.minX, y: y, width: area.width, height: height)
    }

    /// The pill's origin in the band: `edge` from the area's outer edge, `inset` from the sides for the corner positions.
    public static func origin(pill: CGSize, in band: CGRect, position: KeystrokePosition, edge: CGFloat, inset: CGFloat) -> CGPoint {
        let x: CGFloat = switch position {
        case .topLeft, .bottomLeft: band.minX + inset
        case .top, .bottom: band.midX - pill.width / 2
        case .topRight, .bottomRight: band.maxX - inset - pill.width
        }
        let y = position.isTop ? band.maxY - edge - pill.height : band.minY + edge
        return CGPoint(x: max(band.minX, x).rounded(), y: y.rounded())
    }
}
