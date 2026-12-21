import Foundation
import Recording
import Testing

struct UnfinishedRecordingTests {
    private let manifest = UnfinishedRecording(fileName: "Recording.mp4", startedAt: Date(timeIntervalSince1970: 1_000), processID: 4242, gif: false)

    @Test func aRunningWriterIsLeftAlone() {
        #expect(UnfinishedRecording.verdict(manifest: manifest, movieExists: true, isRunning: { $0 == 4242 }) == .inProgress)
    }

    @Test func aGoneWriterIsRecovered() {
        #expect(UnfinishedRecording.verdict(manifest: manifest, movieExists: true, isRunning: { _ in false }) == .recover)
    }

    @Test func nothingToSaveIsRemoved() {
        #expect(UnfinishedRecording.verdict(manifest: manifest, movieExists: false, isRunning: { _ in false }) == .remove)
        #expect(UnfinishedRecording.verdict(manifest: nil, movieExists: true, isRunning: { _ in true }) == .remove)
    }

    @Test func manifestRoundTrips() throws {
        let data = try JSONEncoder().encode(manifest)
        #expect(try JSONDecoder().decode(UnfinishedRecording.self, from: data) == manifest)
    }
}
