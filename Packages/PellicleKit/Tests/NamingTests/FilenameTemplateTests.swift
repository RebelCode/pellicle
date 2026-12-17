import Foundation
import Testing
@testable import Naming

struct FilenameTemplateTests {
    let date = Date(timeIntervalSince1970: 1_772_719_629) // 2026-03-05 14:07:09 UTC
    let utc = TimeZone(identifier: "UTC")!

    @Test func defaultPatternExpands() {
        #expect(FilenameTemplate().expand(date: date, timeZone: utc) == "Pellicle 2026-03-05 at 14.07.09")
    }

    @Test func timeZoneIsApplied() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        #expect(FilenameTemplate("{HH}").expand(date: date, timeZone: tokyo) == "23")
    }

    @Test func literalTextIsKept() {
        #expect(FilenameTemplate("Screenshot").expand(date: date, timeZone: utc) == "Screenshot")
    }

    @Test func multipleTokens() {
        #expect(FilenameTemplate("{yyyy}{MM}{dd}-{HHmmss}").expand(date: date, timeZone: utc) == "20260305-140709")
    }

    @Test func unclosedBraceStaysLiteral() {
        #expect(FilenameTemplate("Shot {yyyy").expand(date: date, timeZone: utc) == "Shot {yyyy")
    }

    @Test func emptyTokenIsDropped() {
        #expect(FilenameTemplate("A{}B").expand(date: date, timeZone: utc) == "AB")
    }

    @Test func pathSeparatorsAreReplaced() {
        #expect(FilenameTemplate("{yyyy/MM/dd} {HH:mm}").expand(date: date, timeZone: utc) == "2026-03-05 14-07")
    }

    @Test func leadingDotsAndWhitespaceAreStripped() {
        #expect(FilenameTemplate.sanitize("  ..hidden  ") == "hidden")
    }

    @Test func emptyResultFallsBack() {
        #expect(FilenameTemplate("   ").expand(date: date, timeZone: utc) == "Pellicle")
        #expect(FilenameTemplate.sanitize("\n") == "Pellicle")
    }

    @Test func uniqueNameReturnsBaseWhenFree() {
        #expect(FilenameTemplate.uniqueFileName(base: "Shot", fileExtension: "png") { _ in false } == "Shot.png")
    }

    @Test func uniqueNameCountsUp() {
        let taken: Set = ["Shot.png", "Shot 2.png", "Shot 3.png"]
        #expect(FilenameTemplate.uniqueFileName(base: "Shot", fileExtension: "png") { taken.contains($0) } == "Shot 4.png")
    }
}
