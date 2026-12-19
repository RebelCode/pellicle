import Foundation
import Testing
import Utilities

struct HistoryCaptionTests {
    private func record(_ kind: HistoryRecord.Kind, file: String = "a.png", duration: Double? = nil, edited: Bool = false) -> HistoryRecord {
        HistoryRecord(
            id: UUID(), createdAt: .now, kind: kind, pixelWidth: 1600, pixelHeight: 1076, scale: 2,
            duration: duration, fileName: file, thumbnailName: "t.png", editedAt: edited ? .now : nil
        )
    }

    @Test func screenshotsShowTheirPixelSize() {
        #expect(HistoryCaption.detail(for: record(.image)) == "1600 × 1076")
        #expect(HistoryCaption.detail(for: record(.image, edited: true)) == "Annotated · 1600 × 1076")
    }

    @Test func recordingsShowKindAndLength() {
        #expect(HistoryCaption.detail(for: record(.video, file: "a.mp4", duration: 12.4)) == "Recording · 0:12")
        #expect(HistoryCaption.detail(for: record(.video, file: "a.gif", duration: 3)) == "GIF · 0:03")
        #expect(HistoryCaption.detail(for: record(.video, file: "a.mp4")) == "Recording · 0:00")
    }

    @Test func durationsPastAnHourShowHours() {
        #expect(HistoryCaption.duration(59.6) == "1:00")
        #expect(HistoryCaption.duration(3_729) == "1:02:09")
        #expect(HistoryCaption.duration(-4) == "0:00")
    }

    @Test func clockTimesKeepTwoDigitHours() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        func time(_ seconds: TimeInterval, _ locale: String) -> String {
            var style = HistoryCaption.clockTime.locale(Locale(identifier: locale))
            style.timeZone = utc
            return Date(timeIntervalSince1970: seconds).formatted(style)
        }
        let quarterToOne = 45.0 * 60
        let fivePastNine = 9.0 * 3600 + 5 * 60
        #expect(time(quarterToOne, "en_GB") == "00:45")
        #expect(time(fivePastNine, "en_GB") == "09:05")
        #expect(time(fivePastNine, "en_US").hasPrefix("09:05"))
        #expect(time(quarterToOne, "en_US").hasPrefix("12:45"))
        #expect(time(quarterToOne, "en_GB") != HistoryCaption.duration(45))
    }

    @Test func sizeIsInPixels() {
        #expect(HistoryCaption.size(of: record(.image)) == "1600 × 1076")
    }
}
