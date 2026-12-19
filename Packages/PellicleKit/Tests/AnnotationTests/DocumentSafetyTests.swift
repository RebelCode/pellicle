import CoreGraphics
import Foundation
import Testing
@testable import Annotation

@Suite struct DocumentSafetyTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentSafetyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func picturedDocument(_ url: URL) -> AnnotationDocument {
        var document = AnnotationDocument(size: CGSize(width: 40, height: 30))
        document.style = BeautifyStyle(enabled: true, background: .image(url))
        return document
    }

    @Test func backgroundPicturesOnlyComeFromTheirFolder() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Backgrounds", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let inside = folder.appendingPathComponent("picture.png")
        try Data([1]).write(to: inside)
        let outside = root.appendingPathComponent("secret.png")
        try Data([1]).write(to: outside)
        let link = folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let fallback = BeautifyStyle().background
        let refused = [
            URL(string: "https://example.com/picture.png")!,
            URL(string: "http://127.0.0.1:9/picture.png")!,
            URL(fileURLWithPath: "/etc/hosts"),
            outside,
            folder.appendingPathComponent("../secret.png"),
            link,
            folder,
        ]
        for url in refused {
            #expect(picturedDocument(url).keepingBackgroundPictures(inside: folder).style.background == fallback, "\(url)")
        }
        #expect(picturedDocument(inside).keepingBackgroundPictures(inside: folder).style.background == .image(inside))
        let solid = BeautifyStyle.solids[2]
        var plain = AnnotationDocument(size: CGSize(width: 4, height: 4))
        plain.style.background = solid
        #expect(plain.keepingBackgroundPictures(inside: folder).style.background == solid)
    }

    @Test func backdropOnlyLoadsFilePictures() {
        #expect(BeautifyBackdrop.image(at: URL(string: "http://127.0.0.1:9/picture.png")!) == nil)
        #expect(BeautifyBackdrop.image(at: URL(string: "data:image/png;base64,AAAA")!) == nil)
    }

    @Test func packageCarriesItsBackgroundPicture() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Shared.pellicle")
        let picture = Data("picture bytes".utf8)
        try PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 4, height: 4)), image: Data([1, 2, 3]), background: picture, to: url)
        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.background == picture)
        #expect(contents.image == Data([1, 2, 3]))
    }

    @Test func craftedValuesComeBackInsideTheirRange() throws {
        var document = AnnotationDocument(size: CGSize(width: 100, height: 80), counterStart: Int.min)
        document.style = BeautifyStyle(
            enabled: true, padding: 1e300, cornerRadius: -1e300, aspect: .custom, customRatio: CGSize(width: 1e300, height: 1e-300),
            inset: 1e300, border: 1e300
        )
        let stroke = (0..<(AnnotationDocument.maxPoints + 50)).map { CGPoint(x: CGFloat($0), y: 1e300) }
        document.items = [
            AnnotationItem(kind: .pen, start: CGPoint(x: -1e300, y: 1e300), points: stroke, lineWidth: 1e300, cornerRadius: 1e300, fontSize: 1e300),
        ] + Array(repeating: AnnotationItem(kind: .counter), count: AnnotationDocument.maxItems + 10)

        let decoded = try EditableDocument.decode(EditableDocument.encode(document))
        let style = decoded.style
        #expect(style.padding <= 1000 && style.inset <= 200 && style.border <= 200 && style.cornerRadius >= 0)
        #expect(style.customRatio.width <= 100 && style.customRatio.height >= 0.1)
        #expect(decoded.counterStart == 1)
        #expect(decoded.items.count == AnnotationDocument.maxItems)
        let pen = try #require(decoded.items.first)
        #expect(pen.points.count == AnnotationDocument.maxPoints)
        #expect(pen.lineWidth <= 256 && pen.cornerRadius <= 1000 && pen.fontSize <= 1000)
        #expect(abs(pen.start.x) < 1e6 && abs(pen.points[0].y) < 1e6)
        #expect(decoded.counterLabel(of: decoded.items[1]) == "1")
    }

    @Test func nonFiniteValuesFallBackToTheDefaults() {
        var document = AnnotationDocument(size: CGSize(width: 10, height: 10), crop: CGRect(x: CGFloat.nan, y: 0, width: 5, height: 5))
        document.style = BeautifyStyle(padding: .nan, customRatio: CGSize(width: CGFloat.infinity, height: 1), border: -.infinity)
        document.items = [AnnotationItem(kind: .arrow, start: CGPoint(x: CGFloat.nan, y: 2), lineWidth: .infinity, fontSize: .nan)]
        let sanitized = document.sanitized()
        let defaults = BeautifyStyle()
        #expect(sanitized.style.padding == defaults.padding)
        #expect(sanitized.style.customRatio == defaults.customRatio)
        #expect(sanitized.style.border == defaults.border)
        #expect(sanitized.crop == nil)
        #expect(sanitized.items[0].start == CGPoint(x: 0, y: 2))
        #expect(sanitized.items[0].lineWidth == AnnotationItem(kind: .arrow).lineWidth)
        #expect(sanitized.items[0].fontSize == AnnotationItem(kind: .arrow).fontSize)
    }

    @Test func legitimateDocumentsComeThroughUnchanged() {
        var document = AnnotationDocument(size: CGSize(width: 400, height: 300), scale: 2, counterStart: 7)
        document.style = BeautifyStyle(enabled: true, padding: 160, cornerRadius: 40, aspect: .custom, customRatio: CGSize(width: 1.91, height: 1), inset: 48, border: 16)
        document.items = [AnnotationItem(kind: .text, start: CGPoint(x: -20, y: 320), text: "Hi", fontSize: 48)]
        #expect(document.sanitized() == document)
    }

    @Test func rendererRefusesCanvasesTooLargeToDraw() throws {
        let base = try Canvas.solid(width: 20, height: 10, gray: 128)
        var padded = AnnotationDocument(image: base, scale: 1)
        padded.style = BeautifyStyle(enabled: true, padding: 1e300)
        #expect(AnnotationRenderer.render(padded, baseImage: base) == nil)
        var stretched = AnnotationDocument(image: base, scale: 1)
        stretched.style = BeautifyStyle(enabled: true, padding: 0, aspect: .custom, customRatio: CGSize(width: 1e12, height: 1))
        #expect(AnnotationRenderer.render(stretched, baseImage: base) == nil)
    }

    @Test func oversizedDocumentIsDamaged() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Large.pellicle")
        try PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 4, height: 4)), image: Data([1]), to: url)
        let json = url.appendingPathComponent(PellicleDocumentPackage.documentName)
        var data = try Data(contentsOf: json)
        data.append(Data(repeating: 0x20, count: PellicleDocumentPackage.maxDocumentBytes))
        try data.write(to: json)
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }
    }

    @Test func linkedFilesInsideAPackageAreNotFollowed() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Linked.pellicle")
        try PellicleDocumentPackage.write(document: AnnotationDocument(size: CGSize(width: 4, height: 4)), image: Data([1]), to: url)
        let outside = root.appendingPathComponent("outside.png")
        try Data([9, 9, 9]).write(to: outside)
        let image = url.appendingPathComponent(PellicleDocumentPackage.imageName)
        try FileManager.default.removeItem(at: image)
        try FileManager.default.createSymbolicLink(at: image, withDestinationURL: outside)
        #expect(try PellicleDocumentPackage.read(from: url).image == nil)

        let document = url.appendingPathComponent(PellicleDocumentPackage.documentName)
        let saved = root.appendingPathComponent("document.json")
        try FileManager.default.moveItem(at: document, to: saved)
        try FileManager.default.createSymbolicLink(at: document, withDestinationURL: saved)
        #expect(throws: EditableDocument.ReadError.damaged) { try PellicleDocumentPackage.read(from: url) }
    }
}
