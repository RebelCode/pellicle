import Foundation
import Testing
@testable import Utilities

@Suite struct CacheCleanupTests {
    private let fileManager = FileManager.default
    private let now = Date()

    private func makeFolder() throws -> URL {
        let url = fileManager.temporaryDirectory.appendingPathComponent("pellicle-cache-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func file(_ path: String, in folder: URL, daysOld: Double) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        try fileManager.setAttributes([.modificationDate: now.addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: url.path)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
    }

    @Test func removesOldFilesInEveryFolderAndKeepsNewOnes() throws {
        let cache = try makeFolder()
        defer { try? fileManager.removeItem(at: cache) }
        let oldRecording = try file("Recordings/old.mp4", in: cache, daysOld: 9)
        let newRecording = try file("Recordings/new.mp4", in: cache, daysOld: 1)
        let oldDrag = try file("\(UUID().uuidString)/Pellicle shot.png", in: cache, daysOld: 8)
        let oldExport = try file("Editor-\(UUID().uuidString)/nested/export.png", in: cache, daysOld: 30)

        let removed = CacheCleanup.removeFiles(in: cache, modifiedBefore: now.addingTimeInterval(-7 * 86_400))

        #expect(removed == 3)
        #expect(!exists(oldRecording) && !exists(oldDrag) && !exists(oldExport))
        #expect(exists(newRecording))
        #expect(exists(oldRecording.deletingLastPathComponent()))
        #expect(!exists(oldDrag.deletingLastPathComponent()))
        #expect(!exists(oldExport.deletingLastPathComponent().deletingLastPathComponent()))
        #expect(exists(cache))
    }

    @Test func leavesFoldersThatWereAlreadyEmpty() throws {
        let cache = try makeFolder()
        defer { try? fileManager.removeItem(at: cache) }
        let empty = cache.appendingPathComponent("Recordings", isDirectory: true)
        try fileManager.createDirectory(at: empty, withIntermediateDirectories: true)

        #expect(CacheCleanup.removeFiles(in: cache, modifiedBefore: now) == 0)
        #expect(exists(empty))
    }

    @Test func neverFollowsOrDeletesSymbolicLinks() throws {
        let cache = try makeFolder()
        let outside = try makeFolder()
        defer {
            try? fileManager.removeItem(at: cache)
            try? fileManager.removeItem(at: outside)
        }
        let outsideFile = try file("keep.png", in: outside, daysOld: 40)
        let folderLink = cache.appendingPathComponent("linked-folder")
        let fileLink = cache.appendingPathComponent("linked-file.png")
        try fileManager.createSymbolicLink(at: folderLink, withDestinationURL: outside)
        try fileManager.createSymbolicLink(at: fileLink, withDestinationURL: outsideFile)

        #expect(CacheCleanup.removeFiles(in: cache, modifiedBefore: now) == 0)
        #expect(exists(outsideFile))
        #expect((try? fileManager.destinationOfSymbolicLink(atPath: folderLink.path)) != nil)
        #expect((try? fileManager.destinationOfSymbolicLink(atPath: fileLink.path)) != nil)
    }
}
