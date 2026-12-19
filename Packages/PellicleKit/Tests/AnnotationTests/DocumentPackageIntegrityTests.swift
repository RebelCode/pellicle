import CoreGraphics
import Foundation
import Testing
@testable import Annotation

/// A package must never read back as if a file were missing when it is there but unusable, because the next save
/// would write the package without it.
@Suite struct DocumentPackageIntegrityTests {
    private func package() throws -> (root: URL, url: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentPackageIntegrityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("Test.pellicle")
        try PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 4, height: 4)), image: Data([1]), background: Data("picture".utf8), to: url)
        return (root, url)
    }

    /// Makes the file sparse, so its size is over the limit without writing the bytes.
    private func grow(_ url: URL, to size: Int) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
    }

    @Test func oversizedImageIsDamagedRatherThanMissing() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        try grow(url.appendingPathComponent(PellicleDocumentPackage.imageName), to: PellicleDocumentPackage.maxImageBytes + 1)
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }
    }

    @Test func oversizedBackgroundIsDamagedRatherThanMissing() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        try grow(url.appendingPathComponent(PellicleDocumentPackage.backgroundName), to: PellicleDocumentPackage.maxBackgroundBytes + 1)
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }
    }

    @Test func folderInPlaceOfTheBackgroundIsDamaged() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        let background = url.appendingPathComponent(PellicleDocumentPackage.backgroundName)
        try FileManager.default.removeItem(at: background)
        try FileManager.default.createDirectory(at: background, withIntermediateDirectories: false)
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }
    }

    @Test func absentBackgroundReadsAsNone() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.removeItem(at: url.appendingPathComponent(PellicleDocumentPackage.backgroundName))
        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.background == nil)
        #expect(contents.image == Data([1]))
    }

    @Test func fileCutShortWhileReadingIsUnreadable() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        let background = url.appendingPathComponent(PellicleDocumentPackage.backgroundName)
        #expect(throws: EditableDocument.ReadError.unreadable) {
            try PellicleDocumentPackage.read(from: url) { name in
                guard name == PellicleDocumentPackage.backgroundName, let handle = try? FileHandle(forWritingTo: background) else { return }
                try? handle.truncate(atOffset: 2)
                try? handle.close()
            }
        }
    }

    @Test func packageReplacedWhileReadingComesBackWhole() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        var replaced = false
        let contents = try PellicleDocumentPackage.read(from: url) { name in
            guard name == PellicleDocumentPackage.documentName, !replaced else { return }
            replaced = true
            try? PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 8, height: 8)), image: Data([2]), to: url)
        }
        #expect(replaced)
        let generation = (contents.document.size, contents.image, contents.background)
        let old = generation == (CGSize(width: 4, height: 4), Data([1]), Data("picture".utf8))
        let new = generation == (CGSize(width: 8, height: 8), Data([2]), nil)
        #expect(old || new, "\(generation)")
    }

    @Test func writeRefusesAPackageWithoutItsImage() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: PellicleDocumentPackage.WriteError.missingImage) {
            try PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 4, height: 4)), image: Data(), to: url)
        }
        #expect(try PellicleDocumentPackage.read(from: url).image == Data([1]))
    }

    @Test func writeRefusesWhatReadWouldRefuse() throws {
        let (root, url) = try package()
        defer { try? FileManager.default.removeItem(at: root) }
        let large = Data(count: PellicleDocumentPackage.maxBackgroundBytes + 1)
        #expect(throws: PellicleDocumentPackage.WriteError.tooLarge) {
            try PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 4, height: 4)), image: Data([3]), background: large, to: url)
        }
        #expect(try PellicleDocumentPackage.read(from: url).background == Data("picture".utf8))
    }
}
