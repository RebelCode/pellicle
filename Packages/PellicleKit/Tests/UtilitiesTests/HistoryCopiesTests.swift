import Foundation
import Testing
@testable import Utilities

@Suite struct HistoryCopiesTests {
    private func video(_ minutesAgo: Double, copies: [String]?) -> HistoryRecord {
        let id = UUID()
        return HistoryRecord(
            id: id, createdAt: Date().addingTimeInterval(-minutesAgo * 60), kind: .video, pixelWidth: 10, pixelHeight: 10, scale: 1,
            fileName: "\(id.uuidString).mp4", thumbnailName: "\(id.uuidString)-thumb.png", copies: copies
        )
    }

    @Test func findsTheNewestRecordingDeliveredToAPathOfTheSameSize() {
        let older = video(10, copies: ["/Saved/Clip.mp4"])
        let newer = video(1, copies: ["/Cache/Clip.mp4", "/Saved/Clip.mp4"])
        let other = video(0, copies: ["/Saved/Other.mp4"])
        let sizes = [older.id: 500, newer.id: 900, other.id: 900]
        let found = HistoryPolicy.record(forCopy: "/Saved/Clip.mp4", fileSize: 900, in: [older, newer, other]) { sizes[$0.id] }
        #expect(found?.id == newer.id)
        let replaced = HistoryPolicy.record(forCopy: "/Saved/Clip.mp4", fileSize: 500, in: [older, newer, other]) { sizes[$0.id] }
        #expect(replaced?.id == older.id)
        #expect(HistoryPolicy.record(forCopy: "/Saved/Clip.mp4", fileSize: 123, in: [older, newer]) { sizes[$0.id] } == nil)
        #expect(HistoryPolicy.record(forCopy: "/Saved/Clip.mp4", fileSize: nil, in: [older, newer]) { sizes[$0.id] } == nil)
        #expect(HistoryPolicy.record(forCopy: "/Nowhere.mp4", fileSize: 900, in: [older, newer]) { sizes[$0.id] } == nil)
    }

    @Test func readsRecordsWrittenBeforeCopiesExisted() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","createdAt":0,"kind":"video","pixelWidth":4,"pixelHeight":4,"scale":1,"fileName":"\#(id.uuidString).mp4","thumbnailName":"\#(id.uuidString)-thumb.png"}"#
        let record = try JSONDecoder().decode(HistoryRecord.self, from: Data(json.utf8))
        #expect(record.copies == nil && record.hasExpectedFileNames)
    }
}
