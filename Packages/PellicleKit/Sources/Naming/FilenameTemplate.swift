import Foundation

public struct FilenameTemplate: Sendable, Hashable {
    public static let defaultPattern = "Pellicle {yyyy-MM-dd} at {HH.mm.ss}"
    public static let fallbackName = "Pellicle"

    public var pattern: String

    public init(_ pattern: String = FilenameTemplate.defaultPattern) {
        self.pattern = pattern
    }

    /// True when the pattern has a counter token, so a save should move the counter on.
    public var usesCounter: Bool {
        tokens.contains(where: Self.isCounter)
    }

    /// Replaces every {token} with the date formatted using the token as a DateFormatter pattern, and every
    /// counter token, {#}, {##}, {###} and so on, with `counter` padded with zeros to that many digits.
    /// Unclosed braces are kept as literal text. The result is safe to use as a file name.
    public func expand(date: Date = Date(), timeZone: TimeZone = .current, counter: Int = 1) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone

        var result = ""
        var rest = pattern[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open]
            let token = rest[rest.index(after: open)..<close]
            if Self.isCounter(token) {
                result += Self.padded(counter, digits: token.count)
            } else if !token.isEmpty {
                formatter.dateFormat = String(token)
                result += formatter.string(from: date)
            }
            rest = rest[rest.index(after: close)...]
        }
        result += rest
        return Self.sanitize(result)
    }

    private var tokens: [Substring] {
        var found: [Substring] = []
        var rest = pattern[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            found.append(rest[rest.index(after: open)..<close])
            rest = rest[rest.index(after: close)...]
        }
        return found
    }

    private static func isCounter(_ token: Substring) -> Bool {
        !token.isEmpty && token.count <= 9 && token.allSatisfy { $0 == "#" }
    }

    /// The number with zeros in front up to `digits`; a negative number keeps its sign in front of the zeros.
    private static func padded(_ number: Int, digits: Int) -> String {
        let text = String(number.magnitude)
        let zeros = String(repeating: "0", count: max(0, digits - text.count))
        return (number < 0 ? "-" : "") + zeros + text
    }

    public static func sanitize(_ name: String) -> String {
        cleaned(name) ?? fallbackName
    }

    private static func cleaned(_ name: String) -> String? {
        let replaced = name.map { character -> String in
            switch character {
            case "/", ":": return "-"
            default: return character.isNewline || character.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .control }) ? "" : String(character)
            }
        }.joined()
        var trimmed = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix(".") { trimmed.removeFirst() }
        trimmed = String(trimmed.prefix(200)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A name typed in by hand, made safe, without the format's extension if it was typed too; empty falls back.
    public static func typedName(_ text: String, fileExtension: String, fallback: String) -> String {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = "." + fileExtension.lowercased()
        if name.lowercased().hasSuffix(suffix) { name.removeLast(suffix.count) }
        return cleaned(name) ?? fallback
    }

    /// Returns "base.ext", or "base 2.ext", "base 3.ext", ... for the first name that isn't taken.
    public static func uniqueFileName(base: String, fileExtension: String, isTaken: (String) -> Bool) -> String {
        var name = "\(base).\(fileExtension)"
        var counter = 2
        while isTaken(name) {
            name = "\(base) \(counter).\(fileExtension)"
            counter += 1
        }
        return name
    }
}
