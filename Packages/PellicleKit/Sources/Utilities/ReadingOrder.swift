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
    /// The text as one run: the lines of a paragraph joined with spaces, a word broken with a hyphen at a line end
    /// joined back up, and paragraphs kept apart by a blank line.
    public static func withoutLineBreaks(_ text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n\n").map { paragraph -> String in
            var joined = ""
            for line in paragraph.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
                if joined.hasSuffix("-"), let first = line.first, first.isLowercase, joined.dropLast().last?.isLetter == true {
                    joined.removeLast()
                    joined += line
                } else {
                    joined += joined.isEmpty ? line : " " + line
                }
            }
            return joined
        }
        return paragraphs.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Joins recognised lines top to bottom, left to right. Boxes on the same row are joined with a space,
    /// and a gap of more than one and a half line heights becomes a blank line.
    public static func text(from lines: [RecognizedLine]) -> String {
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

        var output = ""
        var previousBottom: Double?
        var previousHeight = 0.0
        for row in rows {
            let ordered = row.sorted { $0.x < $1.x }
            let top = ordered.map { $0.y + $0.height }.max() ?? 0
            let height = ordered.map(\.height).max() ?? 0
            if let previousBottom {
                output += (previousBottom - top) > max(previousHeight, height) * 1.5 ? "\n\n" : "\n"
            }
            output += ordered.map(\.text).joined(separator: " ")
            previousBottom = ordered.map(\.y).min() ?? 0
            previousHeight = height
        }
        return output
    }
}
