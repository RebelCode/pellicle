import Foundation

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
}

/// One key press as the overlay needs it: `base` is the key's character with no modifiers applied
/// ("4" for ⌘⇧4), `typed` is what the press would type ("$").
public struct Keystroke: Equatable, Sendable {
    public var keyCode: UInt16
    public var base: String
    public var typed: String
    public var modifiers: KeyModifiers

    public init(keyCode: UInt16, base: String, typed: String? = nil, modifiers: KeyModifiers = []) {
        self.keyCode = keyCode
        self.base = base
        self.typed = typed ?? base
        self.modifiers = modifiers
    }

    /// ⌃, ⌥ or ⌘ held: a shortcut rather than typing.
    public var isShortcut: Bool { !modifiers.isDisjoint(with: [.control, .option, .command]) }
    public var isSpecialKey: Bool { KeystrokeLabels.special[keyCode] != nil }

    /// Keycap labels in the order the Mac's menus write them: ⌃ ⌥ ⇧ ⌘, then the key.
    public var caps: [String] {
        var caps: [String] = []
        if modifiers.contains(.control) { caps.append("⌃") }
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        if modifiers.contains(.command) { caps.append("⌘") }
        caps.append(KeystrokeLabels.label(keyCode: keyCode, base: base))
        return caps
    }
}

public enum KeystrokeLabels {
    static let special: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 53: "esc", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// Modifier keys on their own produce no keycap.
    static let modifierKeys: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    public static func label(keyCode: UInt16, base: String) -> String {
        if let special = special[keyCode] { return special }
        if keyCode == 49 { return "Space" }
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !trimmed.isEmpty else { return "?" }
        let upper = trimmed.uppercased()
        return upper.count == trimmed.count ? upper : trimmed
    }

    public static func isModifierKey(_ keyCode: UInt16) -> Bool { modifierKeys.contains(keyCode) }
}

/// What the keystroke overlay shows: the latest shortcut (with a count when it's pressed again quickly),
/// or the run of text being typed. Shortcuts mode only shows presses that can't reveal typed text.
public struct KeystrokeFeed: Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        case shortcuts
        case allKeys
    }

    public enum Display: Equatable, Sendable {
        case keys([String], count: Int)
        case text(String)
    }

    public static let repeatWindow: TimeInterval = 1.2
    public static let textWindow: TimeInterval = 2
    public static let textLimit = 24

    public var mode: Mode
    public private(set) var display: Display?
    private var text = ""
    private var lastAt: Date?

    public init(mode: Mode) {
        self.mode = mode
    }

    /// Updates the display for a press; false when the press isn't shown. While a password field has focus no press
    /// is shown, and what was showing is cleared, so no part of a password reaches the recording.
    @discardableResult
    public mutating func receive(_ keystroke: Keystroke, at date: Date, secureInput: Bool = false) -> Bool {
        if secureInput {
            clear()
            return false
        }
        guard !KeystrokeLabels.isModifierKey(keystroke.keyCode) else { return false }
        let recent = lastAt.map { date.timeIntervalSince($0) } ?? .infinity
        let typing = !keystroke.isShortcut && !keystroke.isSpecialKey
        if mode == .shortcuts && typing {
            lastAt = nil
            return false
        }
        lastAt = date

        if typing, case .text = display, recent <= Self.textWindow {
            append(keystroke.keyCode == 49 ? " " : keystroke.typed)
            return true
        }
        if typing && keystroke.keyCode != 49 && !keystroke.typed.isEmpty {
            text = ""
            append(keystroke.typed)
            return true
        }
        if keystroke.keyCode == 51, keystroke.modifiers.isEmpty, case .text = display, recent <= Self.textWindow, !text.isEmpty {
            text.removeLast()
            if !text.isEmpty {
                display = .text(shown(text))
                return true
            }
        }
        let caps = keystroke.caps
        if case .keys(let current, let count) = display, current == caps, recent <= Self.repeatWindow {
            display = .keys(caps, count: count + 1)
        } else {
            display = .keys(caps, count: 1)
        }
        text = ""
        return true
    }

    public mutating func clear() {
        display = nil
        text = ""
        lastAt = nil
    }

    private mutating func append(_ characters: String) {
        text += characters.filter { !$0.isNewline }
        display = .text(shown(text))
    }

    private func shown(_ text: String) -> String {
        text.count > Self.textLimit ? "…" + text.suffix(Self.textLimit - 1) : text
    }
}
