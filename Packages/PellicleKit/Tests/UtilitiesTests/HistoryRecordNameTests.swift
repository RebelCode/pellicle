import Foundation
import Testing
@testable import Utilities

@Suite struct HistoryRecordNameTests {
    private func record(id: UUID = UUID(), fileName: String? = nil, thumbnailName: String? = nil) -> HistoryRecord {
        HistoryRecord(
            id: id, createdAt: Date(), kind: .image, pixelWidth: 10, pixelHeight: 10, scale: 1,
            fileName: fileName ?? "\(id.uuidString).png", thumbnailName: thumbnailName ?? "\(id.uuidString)-thumb.png"
        )
    }

    @Test func acceptsTheNamesHistoryWrites() {
        #expect(record().hasExpectedFileNames)
        let id = UUID()
        #expect(record(id: id, fileName: "\(id.uuidString).mp4").hasExpectedFileNames)
        #expect(record(id: id, fileName: "\(id.uuidString).gif").hasExpectedFileNames)
    }

    @Test func rejectsPathsAndForeignNames() {
        let id = UUID()
        let base = id.uuidString
        let badFileNames = [
            "../\(base).png", "\(base).png/../../x", "/etc/\(base).png", "\(base)", "\(base).", "\(base)..png",
            "\(base).p/g", "\(UUID().uuidString).png", "notes.txt", "\(base).verylongext",
        ]
        for name in badFileNames {
            #expect(!record(id: id, fileName: name).hasExpectedFileNames, "\(name)")
        }
        for name in ["../\(base)-thumb.png", "\(base).png", "\(UUID().uuidString)-thumb.png", "/tmp/x-thumb.png"] {
            #expect(!record(id: id, thumbnailName: name).hasExpectedFileNames, "\(name)")
        }
    }
}
