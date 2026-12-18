import CoreGraphics
import Foundation
import Testing
@testable import Annotation

@Suite struct EditableDocumentTests {
    private func sample() -> AnnotationDocument {
        var document = AnnotationDocument(size: CGSize(width: 400, height: 300), scale: 2)
        document.items = [
            AnnotationItem(kind: .arrow, start: CGPoint(x: 10, y: 20), end: CGPoint(x: 200, y: 150), color: RGBAColor(hex: 0x22A6E8), lineWidth: 7),
            AnnotationItem(kind: .text, start: CGPoint(x: 40, y: 240), text: "Ship it", fontSize: 34, textStyle: .pill),
            AnnotationItem(kind: .pen, points: [CGPoint(x: 1, y: 2), CGPoint(x: 3.5, y: 4.25)]),
            AnnotationItem(kind: .counter, start: CGPoint(x: 300, y: 40)),
            AnnotationItem(kind: .blur, start: CGPoint(x: 50, y: 50), end: CGPoint(x: 120, y: 90), cornerRadius: 6),
        ]
        document.crop = CGRect(x: 5, y: 5, width: 380, height: 280)
        document.style = BeautifyStyle(enabled: true, padding: 48, background: BeautifyStyle.solids[3], cornerRadius: 10, shadow: false, aspect: .wide)
        return document
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func data(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    @Test func roundTripKeepsEveryDetail() throws {
        let document = sample()
        let decoded = try EditableDocument.decode(EditableDocument.encode(document))
        #expect(decoded == document)
        #expect(decoded.items.map(\.id) == document.items.map(\.id))
    }

    @Test func savedFileCarriesTheCurrentVersion() throws {
        let saved = try object(EditableDocument.encode(sample()))
        #expect(saved["version"] as? Int == EditableDocument.currentVersion)
        #expect(saved["document"] is [String: Any])
    }

    @Test func bareDocumentFromBeforeVersionsStillOpens() throws {
        let document = sample()
        #expect(try EditableDocument.decode(document.json()) == document)
    }

    @Test func newerVersionIsRefusedNotHalfRead() throws {
        var saved = try object(EditableDocument.encode(sample()))
        saved["version"] = EditableDocument.currentVersion + 1
        #expect(throws: EditableDocument.ReadError.newerVersion(EditableDocument.currentVersion + 1)) {
            try EditableDocument.decode(try data(saved))
        }
    }

    @Test func damagedDataIsReportedAsDamaged() throws {
        let inputs = [Data(), Data("not json".utf8), try data([1, 2, 3]), try data(["version": 1]), try data(["version": 0, "document": [:]])]
        for input in inputs {
            #expect(throws: EditableDocument.ReadError.damaged) { try EditableDocument.decode(input) }
        }
    }

    @Test func fieldsMissingFromOlderFilesFallBackToDefaults() throws {
        let legacy: [String: Any] = [
            "version": 1,
            "document": [
                "size": [400, 300],
                "items": [["kind": "rectangle", "start": [1, 2], "end": [30, 40]]],
            ],
        ]
        let document = try EditableDocument.decode(try data(legacy))
        #expect(document.size == CGSize(width: 400, height: 300))
        #expect(document.scale == 1)
        #expect(document.crop == nil)
        #expect(document.style == BeautifyStyle())
        let item = try #require(document.items.first)
        #expect(item.kind == .rectangle)
        #expect(item.rect == CGRect(x: 1, y: 2, width: 29, height: 38))
        #expect(item.lineWidth == 4)
        #expect(item.text.isEmpty)
        #expect(item.textStyle == .shadowed)
        #expect(item.arrowStyle == .standard)
        #expect(item.dash == .solid)
        #expect(item.control == nil)
        #expect(document.counterStart == 1)
    }

    @Test func toolOptionsSurviveTheSavedEnvelope() throws {
        var document = sample()
        document.counterStart = 4
        document.items.append(contentsOf: [
            AnnotationItem(
                kind: .arrow, start: CGPoint(x: 5, y: 5), end: CGPoint(x: 90, y: 60), arrowStyle: .double,
                control: CGPoint(x: 40, y: 10), dash: .dotted
            ),
            AnnotationItem(
                kind: .text, start: CGPoint(x: 8, y: 8), text: "Note", textStyle: .outlined, fontWeight: .heavy,
                textAlignment: .center
            ),
            AnnotationItem(kind: .counter, start: CGPoint(x: 20, y: 20), counterStyle: .outlined, counterFormat: .letters),
            AnnotationItem(kind: .blackout, start: CGPoint(x: 1, y: 1), end: CGPoint(x: 9, y: 9), cornerRadius: 3),
        ])
        let decoded = try EditableDocument.decode(try EditableDocument.encode(document))
        #expect(decoded == document)
    }

    @Test func itemsOfUnknownKindsAreDroppedAndTheRestKept() throws {
        let original = sample()
        var saved = try object(EditableDocument.encode(original))
        var document = try #require(saved["document"] as? [String: Any])
        var items = try #require(document["items"] as? [[String: Any]])
        items.insert(["kind": "hologram", "start": [0, 0]], at: 1)
        items.append(["text": "no kind at all"])
        document["items"] = items
        saved["document"] = document
        #expect(try EditableDocument.decode(try data(saved)) == original)
    }

    @Test func plainMeansNothingOnTopOfTheImage() {
        var document = AnnotationDocument(size: CGSize(width: 10, height: 10))
        #expect(document.isPlain)
        document.style.padding = 12
        #expect(document.isPlain)
        document.crop = CGRect(x: 0, y: 0, width: 5, height: 5)
        #expect(!document.isPlain)
        document.crop = nil
        document.items = [AnnotationItem(kind: .line)]
        #expect(!document.isPlain)
        document.items = []
        document.style.enabled = true
        #expect(!document.isPlain)
    }

    @Test func fitsOnlyTheImageItDescribes() {
        let document = AnnotationDocument(size: CGSize(width: 400, height: 300), scale: 2)
        #expect(document.fits(pixelWidth: 800, pixelHeight: 600))
        #expect(document.fits(pixelWidth: 801, pixelHeight: 599))
        #expect(!document.fits(pixelWidth: 400, pixelHeight: 300))
        #expect(!document.fits(pixelWidth: 800, pixelHeight: 640))
        #expect(!AnnotationDocument(size: CGSize(width: 400, height: 300), scale: 0).fits(pixelWidth: 0, pixelHeight: 0))
        #expect(!AnnotationDocument(size: CGSize(width: -400, height: 300), scale: 2).fits(pixelWidth: -800, pixelHeight: 600))
        #expect(!AnnotationDocument(size: CGSize(width: CGFloat.infinity, height: 300), scale: 2).fits(pixelWidth: 800, pixelHeight: 600))
    }
}

@Suite struct PellicleDocumentPackageTests {
    private let image = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4])

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PellicleKitTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Capture.pellicle")
    }

    private let fixture: AnnotationDocument = {
        var document = AnnotationDocument(size: CGSize(width: 120, height: 80), scale: 2)
        document.items = [AnnotationItem(kind: .ellipse, start: CGPoint(x: 4, y: 4), end: CGPoint(x: 60, y: 40), filled: true)]
        return document
    }()

    @Test func roundTripThroughDisk() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PellicleDocumentPackage.write(document: fixture, image: image, to: url)

        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.document == fixture)
        #expect(contents.image == image)
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() == ["document.json", "image.png"])
    }

    @Test func savingAgainReplacesThePackage() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PellicleDocumentPackage.write(document: fixture, image: Data([1, 2]), to: url)
        var edited = fixture
        edited.items.append(AnnotationItem(kind: .text, text: "Later"))
        try PellicleDocumentPackage.write(document: edited, image: image, to: url)

        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.document == edited)
        #expect(contents.image == image)
    }

    @Test func missingImageStillReadsTheAnnotations() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PellicleDocumentPackage.write(document: fixture, image: image, to: url)
        try FileManager.default.removeItem(at: url.appendingPathComponent("image.png"))

        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.image == nil)
        #expect(contents.document == fixture)
    }

    @Test func plainFileOrMissingDocumentIsDamaged() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: url)
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try image.write(to: url.appendingPathComponent("image.png"))
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }

        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url.appendingPathExtension("gone")) }
    }

    @Test func packageFromNewerBuildIsRefused() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PellicleDocumentPackage.write(document: fixture, image: image, to: url)
        let json = url.appendingPathComponent("document.json")
        var saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])
        saved["version"] = 7
        try JSONSerialization.data(withJSONObject: saved).write(to: json)
        #expect(throws: EditableDocument.ReadError.newerVersion(7)) { try PellicleDocumentPackage.read(from: url) }
    }
}
