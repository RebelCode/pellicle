/// What the All-In-One picker can do with a selection.
public enum CaptureMode: String, CaseIterable, Sendable {
    case area, window, fullscreen, scrolling, text, video, gif

    /// The key that picks the mode while the picker is open.
    public var key: Character {
        switch self {
        case .area: "a"
        case .window: "w"
        case .fullscreen: "f"
        case .scrolling: "s"
        case .text: "t"
        case .video: "r"
        case .gif: "g"
        }
    }

    public init?(key: Character) {
        guard let mode = Self.allCases.first(where: { $0.key == Character(key.lowercased()) }) else { return nil }
        self = mode
    }

    /// Stills can wait for the self-timer; scrolling and recordings have their own start step.
    public var supportsTimer: Bool {
        switch self {
        case .area, .window, .fullscreen, .text: true
        case .scrolling, .video, .gif: false
        }
    }

    /// Modes that work on a dragged area, so a remembered area carries over between them.
    public var usesArea: Bool {
        self != .window && self != .fullscreen
    }
}

public enum SelfTimer {
    public static let choices = [3, 5, 10]
    public static let defaultSeconds = 5
    /// Any whole number of seconds in this range can be set in Settings.
    public static let range = 1...99

    public static func clamped(_ seconds: Int) -> Int {
        min(max(seconds, range.lowerBound), range.upperBound)
    }

    /// The preset lengths with `custom`, the length set in Settings, in its place among them.
    public static func choices(including custom: Int) -> [Int] {
        guard range.contains(custom), !choices.contains(custom) else { return choices }
        return (choices + [custom]).sorted()
    }

    /// Off, then each length in `choices(including:)` in turn, then off again.
    public static func next(after seconds: Int, including custom: Int) -> Int {
        let lengths = choices(including: custom)
        guard let index = lengths.firstIndex(of: seconds) else { return seconds == 0 ? lengths[0] : 0 }
        return index + 1 < lengths.count ? lengths[index + 1] : 0
    }

    /// Off, then each choice in turn, then off again. A value that isn't a choice starts the cycle over.
    public static func next(after seconds: Int) -> Int {
        guard let index = choices.firstIndex(of: seconds) else { return seconds == 0 ? choices[0] : 0 }
        return index + 1 < choices.count ? choices[index + 1] : 0
    }
}
