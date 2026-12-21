import Foundation
import Testing
@testable import Utilities

@Suite struct LineBreakTests {
    private func line(_ text: String, y: Double, x: Double = 0.1) -> RecognizedLine {
        RecognizedLine(text: text, x: x, y: y, width: 0.6, height: 0.05)
    }

    private var wrapped: [RecognizedLine] {
        [
            line("The quick brown fox", y: 0.80),
            line("jumps over the", y: 0.74),
            line("lazy dog.", y: 0.68),
            line("Second paragraph", y: 0.40),
            line("ends here.", y: 0.34),
        ]
    }

    @Test func keepShowsEveryLine() {
        #expect(ReadingOrder.text(from: wrapped) == "The quick brown fox\njumps over the\nlazy dog.\n\nSecond paragraph\nends here.")
        #expect(ReadingOrder.text(from: wrapped, lineBreaks: .keep) == ReadingOrder.text(from: wrapped))
    }

    @Test func joinRunsWrappedLinesTogetherButKeepsParagraphs() {
        #expect(ReadingOrder.text(from: wrapped, lineBreaks: .join) == "The quick brown fox jumps over the lazy dog.\n\nSecond paragraph ends here.")
    }

    @Test func joinMendsHyphenatedWords() {
        #expect(ReadingOrder.joinWrapped(["An exam-", "ple of it"]) == "An example of it")
        // A hyphen before a capital or a number is kept, with no space added.
        #expect(ReadingOrder.joinWrapped(["Pre-", "Release"]) == "Pre- Release")
        #expect(ReadingOrder.joinWrapped(["well -", "known"]) == "well - known")
    }

    @Test func joinKeepsListItemsOnTheirOwnLines() {
        #expect(ReadingOrder.joinWrapped(["Steps:", "1. Open it", "2. Close it", "and leave"]) == "Steps:\n1. Open it\n2. Close it and leave")
        #expect(ReadingOrder.joinWrapped(["• one", "• two"]) == "• one\n• two")
        #expect(!ReadingOrder.startsListItem("2026 was"))
        #expect(!ReadingOrder.startsListItem("-dash"))
    }

    @Test func joinAddsNoSpaceBetweenWideScriptLines() {
        #expect(ReadingOrder.joinWrapped(["これは日本語の", "文章です"]) == "これは日本語の文章です")
        #expect(ReadingOrder.joinWrapped(["中文", "abc"]) == "中文abc")
    }
}

@Suite struct TextLinksTests {
    @Test func findsWebLinksAndEmail() {
        let text = "See https://example.com/docs or write to user@example.com today"
        let links = TextLinks.find(in: text)
        #expect(links.map(\.url.absoluteString) == ["https://example.com/docs", "mailto:user@example.com"])
        let attributed = TextLinks.attributed(text, links: links)
        #expect(attributed.string == text)
        #expect(attributed.attribute(NSAttributedString.Key("NSLink"), at: 5, effectiveRange: nil) as? URL == URL(string: "https://example.com/docs"))
        #expect(attributed.attribute(NSAttributedString.Key("NSLink"), at: 0, effectiveRange: nil) == nil)
    }

    @Test func bareDomainsCountAsLinks() {
        #expect(TextLinks.soleLink(in: "  example.com/pricing \n")?.host() == "example.com")
    }

    @Test func soleLinkOnlyWhenTheTextIsJustTheLink() {
        #expect(TextLinks.soleLink(in: "https://example.com") == URL(string: "https://example.com"))
        #expect(TextLinks.soleLink(in: "go to https://example.com") == nil)
        #expect(TextLinks.soleLink(in: "no links here") == nil)
        #expect(TextLinks.find(in: "").isEmpty)
    }
}
