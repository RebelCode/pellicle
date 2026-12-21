import Foundation
import Testing
import Utilities

struct HistoryRetentionTests {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func record(daysAgo: Double, path: String? = nil, modified: Date? = nil) -> HistoryRecord {
        let id = UUID()
        return HistoryRecord(
            id: id, createdAt: now.addingTimeInterval(-daysAgo * 86400), kind: .image, pixelWidth: 10, pixelHeight: 10, scale: 1,
            fileName: "\(id.uuidString).png", thumbnailName: "\(id.uuidString)-thumb.png", sourcePath: path, sourceModifiedAt: modified
        )
    }

    @Test func olderThanTheAgeArePruned() {
        let records = [record(daysAgo: 0.5), record(daysAgo: 6.9), record(daysAgo: 7.1), record(daysAgo: 40)]
        let doomed = HistoryPolicy.idsToPrune(records, limit: 0, maxAge: HistoryRetention.oneWeek.maxAge, now: now)
        #expect(Set(doomed) == Set([records[2].id, records[3].id]))
    }

    @Test func foreverKeepsEverything() {
        let records = [record(daysAgo: 400), record(daysAgo: 1)]
        #expect(HistoryPolicy.idsToPrune(records, limit: 0, maxAge: HistoryRetention.forever.maxAge, now: now).isEmpty)
        #expect(HistoryPolicy.idsToPrune(records, limit: 0, maxAge: 0, now: now).isEmpty)
    }

    @Test func countAndAgeCombineWithoutDuplicates() {
        let records = (0..<5).map { record(daysAgo: Double($0) * 10) }
        let doomed = HistoryPolicy.idsToPrune(records, limit: 2, maxAge: HistoryRetention.oneMonth.maxAge, now: now)
        #expect(doomed.count == 3)
        #expect(Set(doomed) == Set(records[2...].map(\.id)))
    }

    @Test func retentionChoices() {
        #expect(HistoryRetention(days: 30) == .oneMonth)
        #expect(HistoryRetention(days: 12) == .forever)
        #expect(HistoryRetention.oneDay.maxAge == 86400)
        #expect(HistoryRetention.allCases.first == .forever)
    }

    @Test func reopeningAnUnchangedFileFindsItsEntry() {
        let modified = Date(timeIntervalSince1970: 1_900_000_000)
        let older = record(daysAgo: 3, path: "/tmp/a.png", modified: modified)
        let newer = record(daysAgo: 1, path: "/tmp/a.png", modified: modified)
        let other = record(daysAgo: 0, path: "/tmp/b.png", modified: modified)
        let records = [older, newer, other, record(daysAgo: 0)]
        #expect(HistoryPolicy.record(openedFrom: "/tmp/a.png", modifiedAt: modified.addingTimeInterval(0.4), in: records)?.id == newer.id)
        #expect(HistoryPolicy.record(openedFrom: "/tmp/a.png", modifiedAt: modified.addingTimeInterval(60), in: records) == nil)
        #expect(HistoryPolicy.record(openedFrom: "/tmp/c.png", modifiedAt: modified, in: records) == nil)
        #expect(HistoryPolicy.record(openedFrom: "/tmp/a.png", modifiedAt: nil, in: records) == nil)
    }

    @Test func oldRecordsWithoutSourceStillDecode() throws {
        let json = """
        {"id":"8F2C6B1E-2E43-4C1B-9E7A-6B0E0D8C9A11","createdAt":"2025-01-01T00:00:00Z","kind":"image","pixelWidth":1,"pixelHeight":1,
        "scale":2,"fileName":"8F2C6B1E-2E43-4C1B-9E7A-6B0E0D8C9A11.png","thumbnailName":"8F2C6B1E-2E43-4C1B-9E7A-6B0E0D8C9A11-thumb.png"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(HistoryRecord.self, from: Data(json.utf8))
        #expect(decoded.sourcePath == nil && decoded.sourceModifiedAt == nil)
        #expect(decoded.hasExpectedFileNames)
    }
}
