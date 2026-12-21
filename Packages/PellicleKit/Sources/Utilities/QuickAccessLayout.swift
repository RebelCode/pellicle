import CoreGraphics

public enum QuickAccessSize: String, CaseIterable, Sendable {
    case small
    case medium
    case large

    /// The largest card for this size; captures are fitted inside it at their own aspect ratio.
    public var maximum: CGSize {
        switch self {
        case .small: CGSize(width: 200, height: 136)
        case .medium: CGSize(width: 256, height: 172)
        case .large: CGSize(width: 336, height: 224)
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

public enum QuickAccessLayout {
    /// Room for the corner buttons and the centred Copy and Save pair at every size.
    public static let minimumCard = CGSize(width: 168, height: 104)

    /// Card size for content measured in points: the content's aspect ratio, never upscaled,
    /// never larger than the size's maximum, never smaller than the minimum.
    public static func cardSize(for content: CGSize, size: QuickAccessSize) -> CGSize {
        let maximum = size.maximum
        guard content.width > 0, content.height > 0 else { return maximum }
        let scale = min(1, maximum.width / content.width, maximum.height / content.height)
        let width = min(max((content.width * scale).rounded(), minimumCard.width), maximum.width)
        let height = min(max((content.height * scale).rounded(), minimumCard.height), maximum.height)
        return CGSize(width: width, height: height)
    }

    /// A recording's size in points: measured against the screen area it recorded, which knows the display's
    /// scale, or at fallbackScale when the area is unknown.
    public static func videoContentSize(pixelSize: CGSize, recordedArea: CGSize?, fallbackScale: CGFloat) -> CGSize {
        let measured = recordedArea.flatMap { $0.width > 0 && pixelSize.width > 0 ? pixelSize.width / $0.width : nil }
        let scale = measured ?? max(fallbackScale, 1)
        return CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)
    }

    /// The largest rect with content's aspect ratio centred in bounds, never scaled above 1.
    public static func aspectFit(_ content: CGSize, in bounds: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0 else { return bounds }
        let scale = min(1, bounds.width / content.width, bounds.height / content.height)
        let width = content.width * scale
        let height = content.height * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }

    /// True when the fitted content leaves a visible band (over half a point) on any side.
    public static func isLetterboxed(_ content: CGSize, in bounds: CGRect) -> Bool {
        let fitted = aspectFit(content, in: bounds)
        return bounds.width - fitted.width > 1 || bounds.height - fitted.height > 1
    }
}

public enum QuickAccessSwipe {
    public enum Outcome: Equatable, Sendable {
        case settle
        case close
        case save
    }

    /// Points per second that count as a fling even before the distance threshold.
    public static let flingVelocity: CGFloat = 900

    /// edgeDirection is -1 when the stack sits on the left edge of the screen and 1 on the right.
    /// Swiping towards that edge closes the card, swiping away from it saves.
    public static func outcome(offset: CGFloat, velocity: CGFloat = 0, edgeDirection: CGFloat, cardWidth: CGFloat) -> Outcome {
        let towardEdge = offset * edgeDirection
        let speed = velocity * edgeDirection
        let threshold = cardWidth * 0.4
        let flung = abs(towardEdge) > 24 && abs(speed) > flingVelocity && (towardEdge > 0) == (speed > 0)
        if towardEdge > threshold || (flung && towardEdge > 0) { return .close }
        if -towardEdge > threshold || (flung && towardEdge < 0) { return .save }
        return .settle
    }

    /// Movement away from the edge resists past the save threshold so the card never travels far into the screen.
    public static func displayedOffset(_ offset: CGFloat, edgeDirection: CGFloat, cardWidth: CGFloat) -> CGFloat {
        let inward = -offset * edgeDirection
        let limit = cardWidth * 0.4
        guard inward > limit else { return offset }
        let extra = inward - limit
        let damped = limit + extra / (1 + extra / (cardWidth * 0.25))
        return -damped * edgeDirection
    }
}

public enum QuickAccessCommand: Equatable, Sendable {
    case copy
    case copyText
    case save
    case saveAs
    case annotate
    case pin
    case quickLook
    case close

    /// keyCode is the hardware key code, characters the event's charactersIgnoringModifiers.
    public static func command(keyCode: UInt16, characters: String, command: Bool, shift: Bool) -> QuickAccessCommand? {
        switch keyCode {
        case 53, 51, 117: return .close
        case 49 where !command: return .quickLook
        default: break
        }
        guard command else { return nil }
        switch characters.lowercased() {
        case "c" where !shift: return .copy
        case "t" where !shift: return .copyText
        case "s": return shift ? .saveAs : .save
        case "e" where !shift: return .annotate
        case "p" where !shift: return .pin
        case "w" where !shift: return .close
        default: return nil
        }
    }
}
