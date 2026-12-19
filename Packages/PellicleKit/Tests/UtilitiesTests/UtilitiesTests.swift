import Foundation
import Testing
@testable import Utilities

@Suite struct ReadingOrderTests {
    private func line(_ text: String, x: Double, y: Double, w: Double = 0.2, h: Double = 0.05) -> RecognizedLine {
        RecognizedLine(text: text, x: x, y: y, width: w, height: h)
    }

    @Test func ordersTopToBottomRegardlessOfInputOrder() {
        let result = ReadingOrder.text(from: [
            line("third", x: 0.1, y: 0.2),
            line("first", x: 0.1, y: 0.8),
            line("second", x: 0.1, y: 0.5),
        ])
        #expect(result == "first\n\nsecond\n\nthird")
    }

    @Test func adjacentLinesStayOnSeparateLines() {
        let result = ReadingOrder.text(from: [
            line("b", x: 0.1, y: 0.74),
            line("a", x: 0.1, y: 0.80),
        ])
        #expect(result == "a\nb")
    }

    @Test func joinsSameRowLeftToRight() {
        let result = ReadingOrder.text(from: [
            line("world", x: 0.5, y: 0.801),
            line("Hello", x: 0.1, y: 0.8),
        ])
        #expect(result == "Hello world")
    }

    @Test func dropsBlankLinesAndHandlesEmptyInput() {
        #expect(ReadingOrder.text(from: []) == "")
        #expect(ReadingOrder.text(from: [line("  ", x: 0, y: 0.5)]) == "")
    }
}

@Suite struct HistoryPolicyTests {
    private func record(daysAgo: Int) -> HistoryRecord {
        HistoryRecord(
            id: UUID(), createdAt: Date(timeIntervalSince1970: 1_000_000 - Double(daysAgo) * 86_400),
            kind: .image, pixelWidth: 100, pixelHeight: 50, scale: 2, fileName: "a.png", thumbnailName: "a-thumb.png"
        )
    }

    @Test func prunesOldestBeyondLimit() {
        let records = (0..<5).map(record(daysAgo:))
        let pruned = HistoryPolicy.idsToPrune(records.shuffled(), limit: 3)
        #expect(Set(pruned) == Set([records[3].id, records[4].id]))
    }

    @Test func underLimitAndOffPruneNothing() {
        let records = (0..<3).map(record(daysAgo:))
        #expect(HistoryPolicy.idsToPrune(records, limit: 3).isEmpty)
        #expect(HistoryPolicy.idsToPrune(records, limit: 0).isEmpty)
        #expect(HistoryPolicy.idsToPrune(records, limit: -1).isEmpty)
    }

    @Test func textIndexingWaitsForTextSearch() {
        var read = record(daysAgo: 0)
        read.text = "already read"
        var video = record(daysAgo: 1)
        video.kind = .video
        let unread = record(daysAgo: 2)
        let records = [read, video, unread]
        #expect(HistoryPolicy.nextToIndex(records, textSearch: true)?.id == unread.id)
        #expect(HistoryPolicy.nextToIndex(records, textSearch: false) == nil)
        #expect(HistoryPolicy.nextToIndex([read, video], textSearch: true) == nil)
    }

    @Test func recordRoundTripsThroughJSON() throws {
        let original = record(daysAgo: 1)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(HistoryRecord.self, from: encoder.encode(original))
        #expect(decoded == original)
        #expect(decoded.pointWidth == 50)
        #expect(decoded.pointHeight == 25)
    }
}

@Suite struct PinScaleTests {
    @Test func clampsToRange() {
        #expect(PinScale.clamped(0.01) == 0.1)
        #expect(PinScale.clamped(50) == 8)
        #expect(PinScale.clamped(1) == 1)
    }

    @Test func adjustsMultiplicatively() {
        #expect(abs(PinScale.adjusted(1, by: 0.1) - 1.1) < 1e-9)
        #expect(PinScale.adjusted(7.9, by: 0.5) == 8)
        #expect(PinScale.adjusted(0.1, by: -0.5) == 0.1)
    }

    @Test func labelsAsPercent() {
        #expect(PinScale.label(for: 1) == "100%")
        #expect(PinScale.label(for: 0.755) == "76%")
    }
}
