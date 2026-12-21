import Foundation
import Naming
import Testing

struct FilenameCounterTests {
    private let date = Date(timeIntervalSince1970: 1_766_232_000) // 2025-12-20 12:00:00 UTC

    @Test func counterTokenIsReplacedAndPadded() {
        #expect(FilenameTemplate("Shot {#}").expand(date: date, counter: 7) == "Shot 7")
        #expect(FilenameTemplate("Shot {###}").expand(date: date, counter: 7) == "Shot 007")
        #expect(FilenameTemplate("Shot {##}").expand(date: date, counter: 1234) == "Shot 1234")
        #expect(FilenameTemplate("Shot {#}").expand(date: date, counter: 0) == "Shot 0")
    }

    @Test func counterSitsBesideDateTokens() {
        let utc = TimeZone(identifier: "UTC")!
        let name = FilenameTemplate("{yyyy-MM-dd} {##} {HH.mm}").expand(date: date, timeZone: utc, counter: 3)
        #expect(name == "2025-12-20 03 12.00")
    }

    @Test func timeZoneChangesTheDateTokens() {
        let utc = TimeZone(identifier: "UTC")!
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let template = FilenameTemplate("{HH.mm}")
        #expect(template.expand(date: date, timeZone: utc) == "12.00")
        #expect(template.expand(date: date, timeZone: tokyo) == "21.00")
    }

    @Test func usesCounterOnlyForAllHashTokens() {
        #expect(FilenameTemplate("a {#}").usesCounter)
        #expect(FilenameTemplate("{###} b").usesCounter)
        #expect(!FilenameTemplate(FilenameTemplate.defaultPattern).usesCounter)
        #expect(!FilenameTemplate("a {#x} b").usesCounter)
        #expect(!FilenameTemplate("a # b").usesCounter)
        #expect(!FilenameTemplate("a {#").usesCounter)
    }

    @Test func defaultCounterIsOne() {
        #expect(FilenameTemplate("n{#}").expand(date: date) == "n1")
    }
}
