import Foundation

/// What the keystroke overlay showed while a recording ran, kept beside the recording instead of drawn into it,
/// so the editor can show, move, resize or restyle it. Only what the overlay displayed is logged: presses it
/// didn't show (typing in shortcuts mode, anything in a password field) never reach the file. Times are seconds on
/// the recording's own timeline, with pauses cut out.
public struct KeystrokeTrack: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maxEvents = 200_000
    public static let maxLabelLength = 64
    public static let maxFileBytes = 40_000_000

    /// One change to the overlay: keycaps or text appearing, or the overlay clearing when both are nil.
    public struct Event: Codable, Equatable, Sendable {
        public var time: Double
        public var keys: [String]?
        public var count: Int?
        public var text: String?

        public init(time: Double, display: KeystrokeFeed.Display?) {
            self.time = time
            switch display {
            case .keys(let caps, let count):
                keys = caps
                self.count = count
            case .text(let text):
                self.text = text
            case nil:
                break
            }
        }

        public var display: KeystrokeFeed.Display? {
            if let keys { return .keys(keys, count: max(1, count ?? 1)) }
            if let text { return .text(text) }
            return nil
        }
    }

    /// How the overlay looked while recording; the editor starts from it.
    public var version: Int
    public var position: KeystrokePosition
    public var size: KeystrokeSize
    public var style: KeystrokeStyle
    /// The recorded area in points, which sizes the keycaps against the video.
    public var areaWidth: Double
    public var areaHeight: Double
    public var events: [Event]

    public init(position: KeystrokePosition, size: KeystrokeSize, style: KeystrokeStyle, areaWidth: Double, areaHeight: Double, events: [Event] = []) {
        version = Self.currentVersion
        self.position = position
        self.size = size
        self.style = style
        self.areaWidth = areaWidth
        self.areaHeight = areaHeight
        self.events = events
    }

    /// Something was shown at some point.
    public var isEmpty: Bool { !events.contains { $0.display != nil } }

    public var isConsistent: Bool {
        guard version <= Self.currentVersion, events.count <= Self.maxEvents, areaWidth.isFinite, areaHeight.isFinite,
              areaWidth > 0, areaHeight > 0, areaWidth <= 100_000, areaHeight <= 100_000 else { return false }
        var previous = -Double.infinity
        for event in events {
            guard event.time.isFinite, event.time >= 0, event.time <= 86_400, event.time >= previous else { return false }
            previous = event.time
            if let keys = event.keys, keys.count > 8 || keys.contains(where: { $0.count > Self.maxLabelLength }) { return false }
            if let text = event.text, text.count > Self.maxLabelLength { return false }
            if let count = event.count, !(1...10_000).contains(count) { return false }
        }
        return true
    }

    public func fits(duration: Double) -> Bool {
        guard duration.isFinite, duration > 0 else { return false }
        return (events.last?.time ?? 0) <= duration + 1
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) -> KeystrokeTrack? {
        guard data.count <= maxFileBytes, let track = try? JSONDecoder().decode(KeystrokeTrack.self, from: data), track.isConsistent else { return nil }
        return track
    }

    /// Seconds the overlay takes to fade in, and to fade out after it clears; the same as on screen.
    public static let fadeIn = 0.18
    public static let fadeOut = 0.3

    /// What shows at time: the display, how opaque it is, and how far into its rise it is (0 just appeared, 1 settled).
    /// Nil when nothing shows.
    public func state(at time: Double) -> (display: KeystrokeFeed.Display, opacity: Double, rise: Double)? {
        guard time.isFinite else { return nil }
        // The last event at or before time.
        var low = 0, high = events.count
        while low < high {
            let mid = (low + high) / 2
            if events[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let index = low - 1
        if let display = events[index].display {
            // The overlay fades in only when it appears; a new press over a showing overlay replaces it in place.
            var appeared = events[index].time
            var walk = index
            while walk > 0, events[walk - 1].display != nil {
                walk -= 1
                appeared = events[walk].time
            }
            let progress = min(1, (time - appeared) / Self.fadeIn)
            return (display, progress, progress)
        }
        // Fading out what showed before the clear.
        guard index > 0, let previous = events[index - 1].display else { return nil }
        let since = time - events[index].time
        guard since < Self.fadeOut else { return nil }
        return (previous, 1 - since / Self.fadeOut, 1)
    }
}

/// How the editor draws the keystroke overlay: shown or not, and where, how big and in which style.
public struct KeystrokeLook: Codable, Equatable, Sendable {
    public var isVisible: Bool
    public var position: KeystrokePosition
    public var size: KeystrokeSize
    public var style: KeystrokeStyle

    public init(isVisible: Bool = true, position: KeystrokePosition = .bottom, size: KeystrokeSize = .medium, style: KeystrokeStyle = .dark) {
        self.isVisible = isVisible
        self.position = position
        self.size = size
        self.style = style
    }
}

extension KeystrokeTrack {
    /// The look the overlay had while recording.
    public var recordedLook: KeystrokeLook { KeystrokeLook(position: position, size: size, style: style) }
}

/// Collects what the overlay shows on the host clock while a recording runs, then places it on the recording's timeline.
public struct KeystrokeLog: Sendable {
    private var times: [Double] = []
    private var displays: [KeystrokeFeed.Display?] = []

    public init() {}

    public var count: Int { times.count }

    public mutating func record(_ display: KeystrokeFeed.Display?, hostTime: Double) {
        guard hostTime.isFinite, times.count < KeystrokeTrack.maxEvents else { return }
        if let last = displays.last, last == display { return }
        if displays.isEmpty && display == nil { return }
        times.append(max(hostTime, times.last ?? hostTime))
        displays.append(display)
    }

    public mutating func reset() {
        times = []
        displays = []
    }

    /// Maps every host time through timeline, which returns the recording time or nil for a moment that wasn't recorded.
    /// What changed while paused or before the first frame is dropped.
    public func events(timeline: (Double) -> Double?) -> [KeystrokeTrack.Event] {
        var events: [KeystrokeTrack.Event] = []
        for index in times.indices {
            guard let time = timeline(times[index]), time >= 0 else { continue }
            let rounded = (time * 1000).rounded() / 1000
            let event = KeystrokeTrack.Event(time: max(rounded, events.last?.time ?? 0), display: displays[index].map(Self.clipped))
            if let last = events.last, last.time == event.time {
                events[events.count - 1] = event
            } else {
                events.append(event)
            }
        }
        return events
    }

    private static func clipped(_ display: KeystrokeFeed.Display) -> KeystrokeFeed.Display {
        switch display {
        case .keys(let caps, let count): .keys(Array(caps.prefix(8)).map { String($0.prefix(KeystrokeTrack.maxLabelLength)) }, count: min(count, 10_000))
        case .text(let text): .text(String(text.prefix(KeystrokeTrack.maxLabelLength)))
        }
    }
}
