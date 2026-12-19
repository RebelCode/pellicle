import Foundation
import Testing
@testable import Utilities

@Suite struct HistorySearchTests {
    private func record(_ kind: HistoryRecord.Kind = .image, ext: String = "png", text: String? = nil, at seconds: Double = 0) -> HistoryRecord {
        let id = UUID()
        return HistoryRecord(
            id: id, createdAt: Date(timeIntervalSince1970: seconds), kind: kind, pixelWidth: 2880, pixelHeight: 1800, scale: 2,
            fileName: "\(id.uuidString).\(ext)", thumbnailName: "\(id.uuidString)-thumb.png", text: text
        )
    }

    @Test func filterSeparatesScreenshotsRecordingsAndGIFs() {
        let image = record()
        let movie = record(.video, ext: "mp4")
        let gif = record(.video, ext: "GIF")
        let all = [image, movie, gif]
        #expect(all.filter(HistoryFilter.all.includes) == all)
        #expect(all.filter(HistoryFilter.screenshots.includes) == [image])
        #expect(all.filter(HistoryFilter.recordings.includes) == [movie])
        #expect(all.filter(HistoryFilter.gifs.includes) == [gif])
    }

    @Test func emptyOrBlankQueryMatchesEverything() {
        #expect(HistorySearch.matches(record(), query: ""))
        #expect(HistorySearch.matches(record(), query: "   "))
    }

    @Test func matchesRecognisedTextIgnoringCaseAndAccents() {
        let invoice = record(text: "Café invoice\nTotal due")
        #expect(HistorySearch.matches(invoice, query: "cafe"))
        #expect(HistorySearch.matches(invoice, query: "TOTAL invoice"))
        #expect(!HistorySearch.matches(invoice, query: "total receipt"))
        #expect(!HistorySearch.matches(record(), query: "invoice"))
    }

    @Test func annotatedScreenshotsMatchTheirState() {
        var edited = record()
        edited.editedAt = Date()
        #expect(HistorySearch.matches(edited, query: "annotated"))
        #expect(HistorySearch.matches(edited, query: "edited screenshot"))
        #expect(!HistorySearch.matches(record(), query: "annotated"))
    }

    @Test func matchesKindSizeAndDates() {
        #expect(HistorySearch.matches(record(), query: "screenshot 1440x900"))
        #expect(HistorySearch.matches(record(), query: "1440\u{00D7}900"))
        #expect(HistorySearch.matches(record(), query: "2880x1800"))
        #expect(HistorySearch.matches(record(), query: "2880\u{00D7}1800"))
        #expect(HistorySearch.matches(record(.video, ext: "gif"), query: "gif"))
        #expect(!HistorySearch.matches(record(.video, ext: "mp4"), query: "gif"))
        #expect(HistorySearch.matches(record(), query: "dec", dateTexts: ["18 Dec 2026"]))
        #expect(!HistorySearch.matches(record(), query: "dec"))
    }

    @Test func groupsByDayInOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let day: Double = 86_400
        let records = [record(at: 2 * day + 50), record(at: 2 * day + 10), record(at: day + 5), record(at: 30)]
        let days = HistoryDays.group(records, calendar: calendar)
        #expect(days.map(\.records.count) == [2, 1, 1])
        #expect(days.map(\.start) == [Date(timeIntervalSince1970: 2 * day), Date(timeIntervalSince1970: day), Date(timeIntervalSince1970: 0)])
        #expect(days.flatMap(\.records) == records)
        #expect(HistoryDays.group([], calendar: calendar).isEmpty)
    }

    @Test func textSurvivesJSONAndOlderRecordsDecodeWithoutIt() throws {
        let withText = record(text: "hello")
        let decoded = try JSONDecoder().decode(HistoryRecord.self, from: JSONEncoder().encode(withText))
        #expect(decoded.text == "hello")
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(withText)) as? [String: Any])
        legacy.removeValue(forKey: "text")
        let old = try JSONDecoder().decode(HistoryRecord.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.text == nil)
    }
}

@Suite struct PinOpacityTests {
    @Test func clampsAndSnapsToWholePercents() {
        #expect(PinOpacity.adjusted(1, by: 0.1) == 1)
        #expect(PinOpacity.adjusted(0.25, by: -0.2) == 0.2)
        #expect(PinOpacity.adjusted(0.5, by: 0.1234) == 0.62)
        #expect(PinOpacity.label(for: 0.62) == "Opacity 62%")
    }
}
