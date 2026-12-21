import Foundation

public struct RecognizedLine: Sendable, Equatable {
    public var text: String
    /// Normalized image coordinates with the origin at the bottom left, as Vision reports them.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var midY: Double { y + height / 2 }
}

public enum ReadingOrder {
    /// What happens to the breaks between the lines of a paragraph.
    public enum LineBreaks: String, Sendable, CaseIterable {
        /// Every line on its own line, as it appears on screen.
        case keep
        /// Lines that wrap inside a paragraph run on with a space; paragraphs and list items keep their breaks.
        case join
    }

    /// Joins recognised lines top to bottom, left to right. Boxes on the same row are joined with a space,
    /// and a gap of more than one and a half line heights becomes a blank line.
    public static func text(from lines: [RecognizedLine], lineBreaks: LineBreaks = .keep) -> String {
        let paragraphs = self.paragraphs(from: lines)
        switch lineBreaks {
        case .keep:
            return paragraphs.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
        case .join:
            return paragraphs.map(joinWrapped).joined(separator: "\n\n")
        }
    }

    /// Rows of text grouped into paragraphs at the blank-line gaps.
    static func paragraphs(from lines: [RecognizedLine]) -> [[String]] {
        let usable = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let sorted = usable.sorted { $0.midY > $1.midY }

        var rows: [[RecognizedLine]] = []
        for line in sorted {
            if let first = rows.last?.first, abs(first.midY - line.midY) < min(first.height, line.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }

        var paragraphs: [[String]] = []
        var previousBottom: Double?
        var previousHeight = 0.0
        for row in rows {
            let ordered = row.sorted { $0.x < $1.x }
            let top = ordered.map { $0.y + $0.height }.max() ?? 0
            let height = ordered.map(\.height).max() ?? 0
            let text = ordered.map(\.text).joined(separator: " ")
            if let previousBottom, (previousBottom - top) <= max(previousHeight, height) * 1.5 {
                paragraphs[paragraphs.count - 1].append(text)
            } else {
                paragraphs.append([text])
            }
            previousBottom = ordered.map(\.y).min() ?? 0
            previousHeight = height
        }
        return paragraphs
    }

    /// One paragraph's lines run together: a word split by a hyphen at a line end is mended, lines of Chinese,
    /// Japanese or Korean join with no space, and a line that starts a list item stays on its own line.
    static func joinWrapped(_ lines: [String]) -> String {
        var output = ""
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            guard let last = output.last else {
                output = line
                continue
            }
            if startsListItem(line) {
                output += "\n" + line
            } else if last == "-", output.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                output.removeLast()
                output += line
            } else if isWideScript(last) || line.first.map(isWideScript) == true {
                output += line
            } else {
                output += " " + line
            }
        }
        return output
    }

    private static let bullets: Set<Character> = ["•", "◦", "▪", "‣", "–", "—", "-", "*", "·"]

    static func startsListItem(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        if bullets.contains(first) { return line.dropFirst().first == " " }
        // "1." or "12)" followed by a space.
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return false }
        let rest = line.dropFirst(digits.count)
        return (rest.first == "." || rest.first == ")") && rest.dropFirst().first == " "
    }

    /// Han, kana and hangul, which are written without spaces between words.
    static func isWideScript(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x3000...0x303F: true
            default: false
            }
        }
    }
}
