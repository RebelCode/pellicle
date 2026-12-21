import Foundation

/// Web links and email addresses in recognised text.
public enum TextLinks {
    public struct Link: Equatable, Sendable {
        /// The link's place in the text, in UTF-16 units, as NSAttributedString counts them.
        public var range: NSRange
        public var url: URL

        public init(range: NSRange, url: URL) {
            self.range = range
            self.url = url
        }
    }

    public static func find(in text: String) -> [Link] {
        guard !text.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: whole).compactMap { match in
            guard let url = match.url, let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
            return Link(range: match.range, url: url)
        }
    }

    /// The link the text is made of, when it's nothing but one link.
    public static func soleLink(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let links = find(in: trimmed)
        guard links.count == 1, let link = links.first, link.range.location == 0, link.range.length == (trimmed as NSString).length else { return nil }
        return link.url
    }

    /// The text with each link made clickable, for apps that paste rich text.
    public static func attributed(_ text: String, links: [Link]) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text)
        for link in links where NSMaxRange(link.range) <= string.length {
            // The key AppKit names .link.
            string.addAttribute(NSAttributedString.Key("NSLink"), value: link.url, range: link.range)
        }
        return string
    }
}
