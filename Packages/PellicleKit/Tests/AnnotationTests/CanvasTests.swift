import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Annotation

/// Turning and mirroring the picture, the added canvas, image layers and saved colours.
@Suite struct CanvasTests {
    // MARK: Helpers

    /// A picture whose every pixel is a different colour, so any wrong turn shows.
    private func pattern(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for y in 0..<height {
            for x in 0..<width {
                context.setFillColor(CGColor(srgbRed: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height), blue: 0.5, alpha: 1))
                // Rows counted from the top.
                context.fill(CGRect(x: x, y: height - 1 - y, width: 1, height: 1))
            }
        }
        return context.makeImage()!
    }

    private struct Pixels {
        let width: Int, height: Int, bytes: [UInt8]

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(
                data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.bytes = bytes
        }

        /// RGBA of the pixel at x, y counted from the top-left.
        subscript(x: Int, y: Int) -> [UInt8] {
            let start = (y * width + x) * 4
            return Array(bytes[start..<start + 4])
        }
    }

    private func png(_ image: CGImage, in directory: URL, name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func solid(_ color: CGColor, width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("canvas-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Orientation

    @Test func composedOrientationMatchesEachTurnAppliedInTurn() {
        let stored = CGSize(width: 30, height: 20)
        let probes = [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 7, y: 13), CGPoint(x: 30, y: 20)]
        var sequences: [[CanvasTurn]] = [[]]
        for _ in 0..<4 { sequences += sequences.flatMap { sequence in CanvasTurn.allCases.map { sequence + [$0] } } }
        sequences = Array(Set(sequences.map { $0.map(\.rawValue) })).map { $0.compactMap(CanvasTurn.init(rawValue:)) }
        #expect(sequences.count == 341)
        var mismatches = 0
        for sequence in sequences {
            var orientation = ImageOrientation.up
            var stepwise = CGAffineTransform.identity
            var size = stored
            for turn in sequence {
                orientation = orientation.applying(turn)
                stepwise = stepwise.concatenating(turn.transform(for: size))
                if turn == .rotateLeft || turn == .rotateRight { size = CGSize(width: size.height, height: size.width) }
            }
            let composed = orientation.transform(for: stored)
            #expect(orientation.size(for: stored) == size)
            for probe in probes where probe.applying(composed) != probe.applying(stepwise) { mismatches += 1 }
        }
        #expect(mismatches == 0)
    }

    @Test func orientationAlwaysHoldsAQuarterTurnCount() throws {
        #expect(ImageOrientation(quarterTurns: -1).quarterTurns == 3)
        #expect(ImageOrientation(quarterTurns: 9).quarterTurns == 1)
        let decoded = try JSONDecoder().decode(ImageOrientation.self, from: Data(#"{"quarterTurns": -7, "mirrored": true}"#.utf8))
        #expect(decoded == ImageOrientation(quarterTurns: 1, mirrored: true))
        #expect(try JSONDecoder().decode(ImageOrientation.self, from: Data("{}".utf8)) == .up)
    }

    // MARK: Turning a document

    private func sample() -> AnnotationDocument {
        var document = AnnotationDocument(size: CGSize(width: 100, height: 50), scale: 2)
        document.items = [
            AnnotationItem(kind: .rectangle, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 10, y: 5)),
            AnnotationItem(kind: .arrow, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 60, y: 30), control: CGPoint(x: 30, y: 40)),
            AnnotationItem(kind: .pen, points: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)]),
            AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 20), text: "Hi", fontSize: 12),
            AnnotationItem(kind: .counter, start: CGPoint(x: 80, y: 10)),
            AnnotationItem(kind: .image, start: CGPoint(x: 50, y: 20), end: CGPoint(x: 90, y: 40), imageURL: URL(fileURLWithPath: "/tmp/layer.png")),
        ]
        document.crop = CGRect(x: 5, y: 5, width: 80, height: 40)
        document.canvasPadding = CanvasPadding(top: 1, left: 2, bottom: 3, right: 4)
        return document
    }

    @Test func fourQuarterTurnsBringTheDocumentBack() {
        let document = sample()
        var turned = document
        for _ in 0..<4 { turned = turned.turned(.rotateRight) }
        #expect(turned == document)
        #expect(document.turned(.rotateRight).turned(.rotateLeft) == document)
        #expect(document.turned(.flipHorizontal).turned(.flipHorizontal) == document)
        #expect(document.turned(.flipVertical).turned(.flipVertical) == document)
        #expect(document.turned(.rotateRight) != document)
    }

    @Test func aVerticalFlipIsAHalfTurnAndAHorizontalFlip() {
        let document = sample()
        let flipped = document.turned(.flipVertical)
        let composed = document.turned(.rotateRight).turned(.rotateRight).turned(.flipHorizontal)
        #expect(flipped.orientation == composed.orientation)
        #expect(flipped.crop == composed.crop)
        #expect(flipped.canvasPadding == composed.canvasPadding)
        #expect(flipped.items.map(\.rect) == composed.items.map(\.rect))
    }

    @Test func turningMovesItemsCropAndCanvasWithTheImage() {
        let turned = sample().turned(.rotateRight)
        #expect(turned.bounds.size == CGSize(width: 50, height: 100))
        #expect(turned.items[0].rect == CGRect(x: 45, y: 0, width: 5, height: 10))
        #expect(turned.crop == CGRect(x: 5, y: 5, width: 40, height: 80))
        // Left becomes top, bottom becomes left, right becomes bottom, top becomes right.
        #expect(turned.canvasPadding == CanvasPadding(top: 2, left: 3, bottom: 4, right: 1))
        #expect(turned.items[5].imageOrientation == ImageOrientation(quarterTurns: 1))
        #expect(turned.items[5].rect == CGRect(x: 10, y: 50, width: 20, height: 40))
        #expect(turned.items[4].start == CGPoint(x: 40, y: 80))
    }

    @Test func textMovesButStaysUpright() {
        let document = sample()
        let text = document.items[3]
        let turned = document.turned(.flipHorizontal).items[3]
        let before = AnnotationRenderer.textBounds(of: text)
        let after = AnnotationRenderer.textBounds(of: turned)
        #expect(after.size == before.size)
        #expect(abs(after.midX - (100 - before.midX)) < 0.001)
        #expect(after.midY == before.midY)
        #expect(turned.text == "Hi")
    }

    @Test func aTurnedOrPaddedDocumentIsNotPlain() {
        let plain = AnnotationDocument(size: CGSize(width: 10, height: 10))
        #expect(plain.isPlain)
        #expect(!plain.turned(.rotateLeft).isPlain)
        var padded = plain
        padded.canvasPadding = CanvasPadding(all: 4)
        #expect(!padded.isPlain)
        #expect(padded.canvasRect == CGRect(x: -4, y: -4, width: 18, height: 18))
        #expect(padded.visibleRect == padded.canvasRect)
    }

    // MARK: Rendering

    @Test func renderTurnsThePixels() throws {
        let base = pattern(width: 4, height: 2)
        let source = Pixels(base)
        let document = AnnotationDocument(image: base, scale: 1)

        let right = Pixels(try #require(AnnotationRenderer.render(document.turned(.rotateRight), baseImage: base)))
        #expect(right.width == 2 && right.height == 4)
        // Turning clockwise brings the bottom-left pixel to the top-left.
        #expect(right[0, 0] == source[0, 1])
        #expect(right[1, 0] == source[0, 0])
        #expect(right[0, 3] == source[3, 1])

        let left = Pixels(try #require(AnnotationRenderer.render(document.turned(.rotateLeft), baseImage: base)))
        #expect(left[0, 0] == source[3, 0])

        let mirrored = Pixels(try #require(AnnotationRenderer.render(document.turned(.flipHorizontal), baseImage: base)))
        #expect(mirrored[0, 0] == source[3, 0])
        #expect(mirrored[3, 1] == source[0, 1])

        let upsideDown = Pixels(try #require(AnnotationRenderer.render(document.turned(.flipVertical), baseImage: base)))
        #expect(upsideDown[0, 0] == source[0, 1])

        let unturned = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(unturned.bytes == source.bytes)
    }

    @Test func paddingAddsFilledOrClearRoomAroundTheImage() throws {
        let base = pattern(width: 4, height: 2)
        let source = Pixels(base)
        var document = AnnotationDocument(image: base, scale: 2)
        document.canvasPadding = CanvasPadding(top: 1, left: 2, bottom: 0, right: 1)
        document.canvasFill = RGBAColor(red: 1, green: 0, blue: 0)

        let filled = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(filled.width == 4 + 6 && filled.height == 2 + 2)
        #expect(filled[0, 0] == [255, 0, 0, 255])
        #expect(filled[9, 3] == [255, 0, 0, 255])
        #expect(filled[4, 2] == source[0, 0])
        #expect(filled[7, 3] == source[3, 1])

        document.canvasFill = nil
        let clear = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(clear[0, 0][3] == 0)
        #expect(clear[4, 2] == source[0, 0])
    }

    @Test func itemsAndCropReachIntoTheAddedRoom() throws {
        let base = solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), width: 10, height: 10)
        var document = AnnotationDocument(image: base, scale: 1)
        document.canvasPadding = CanvasPadding(all: 10)
        document.canvasFill = RGBAColor(red: 0, green: 0, blue: 1)
        document.items = [AnnotationItem(kind: .blackout, start: CGPoint(x: -10, y: -10), end: CGPoint(x: -5, y: -5), color: RGBAColor(red: 0, green: 1, blue: 0))]
        document.crop = CGRect(x: -10, y: -10, width: 20, height: 20)
        let pixels = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(pixels.width == 20 && pixels.height == 20)
        #expect(pixels[1, 1] == [0, 255, 0, 255])
        #expect(pixels[7, 7] == [0, 0, 255, 255])
        #expect(pixels[15, 15] == [255, 255, 255, 255])
    }

    @Test func pixelateWorksInTheAddedRoomToo() throws {
        let base = pattern(width: 20, height: 20)
        var document = AnnotationDocument(image: base, scale: 1)
        document.canvasPadding = CanvasPadding(top: 10, left: 10)
        let plain = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        document.items = [AnnotationItem(kind: .pixelate, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 20, y: 20), lineWidth: 2)]
        let pixelated = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(pixelated[12, 12] != plain[12, 12])
        // Outside the box, in the added room above and left of the image, nothing changes.
        #expect(pixelated[2, 2] == plain[2, 2])
    }

    @Test func imageLayerDrawsItsPictureTurnedAndStretched() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let base = solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), width: 20, height: 20)
        // Red on the left, blue on the right.
        let context = CGContext(
            data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        let url = try png(context.makeImage()!, in: directory, name: String(repeating: "c", count: 64) + ".png")
        LayerImages.allow(directory)

        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .image, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 10, y: 4), imageURL: url)]
        var pixels = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(pixels[1, 1] == [255, 0, 0, 255])
        #expect(pixels[8, 2] == [0, 0, 255, 255])
        #expect(pixels[15, 15] == [255, 255, 255, 255])

        // Turned clockwise, the left half goes to the top.
        document.items[0].imageOrientation = ImageOrientation(quarterTurns: 1)
        document.items[0].end = CGPoint(x: 4, y: 10)
        pixels = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(pixels[2, 1] == [255, 0, 0, 255])
        #expect(pixels[2, 8] == [0, 0, 255, 255])

        // Turning the whole document keeps the layer reading the same way relative to the image.
        let turned = Pixels(try #require(AnnotationRenderer.render(document.turned(.rotateLeft), baseImage: base)))
        #expect(turned[1, 17] == [255, 0, 0, 255])
        #expect(turned[8, 17] == [0, 0, 255, 255])
    }

    @Test func missingLayerPictureLeavesTheImageAlone() throws {
        let base = solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), width: 8, height: 8)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .image, start: .zero, end: CGPoint(x: 8, y: 8), imageURL: URL(fileURLWithPath: "/nonexistent/\(UUID()).png"))]
        let pixels = Pixels(try #require(AnnotationRenderer.render(document, baseImage: base)))
        #expect(pixels.bytes == Pixels(base).bytes)
    }

    // MARK: Placement

    @Test func droppedPictureKeepsItsSizeOrShrinksToFit() {
        let area = CGRect(x: 0, y: 0, width: 400, height: 300)
        let small = LayerImages.placement(pixelSize: CGSize(width: 100, height: 60), scale: 2, at: CGPoint(x: 200, y: 150), within: area)
        #expect(small == CGRect(x: 175, y: 135, width: 50, height: 30))
        let large = LayerImages.placement(pixelSize: CGSize(width: 2000, height: 1000), scale: 1, at: CGPoint(x: 200, y: 150), within: area)
        #expect(large.width == 320 && large.height == 160)
        let corner = LayerImages.placement(pixelSize: CGSize(width: 100, height: 100), scale: 1, at: CGPoint(x: 395, y: 2), within: area)
        #expect(corner == CGRect(x: 300, y: 0, width: 100, height: 100))
    }

    // MARK: Saving

    @Test func versionTwoKeepsLayersTurnsAndCanvas() throws {
        var document = sample()
        document.canvasFill = RGBAColor(hex: 0x22A6E8)
        document = document.turned(.rotateRight).turned(.flipHorizontal)
        let decoded = try EditableDocument.decode(EditableDocument.encode(document))
        #expect(decoded == document)
        #expect(EditableDocument.currentVersion == 2)
    }

    @Test func versionOneFileMigratesToTheSameDocument() throws {
        var document = sample()
        document.items.removeAll { $0.kind == .image }
        document.canvasPadding = .zero
        var saved = try #require(JSONSerialization.jsonObject(with: EditableDocument.encode(document)) as? [String: Any])
        var body = try #require(saved["document"] as? [String: Any])
        // Exactly what a version 1 build wrote: none of the keys version 2 added.
        for key in ["orientation", "canvasPadding", "canvasFill"] { body[key] = nil }
        body["items"] = (body["items"] as? [[String: Any]])?.map { item in
            var item = item
            item["imageURL"] = nil
            item["imageOrientation"] = nil
            return item
        }
        saved["document"] = body
        saved["version"] = 1
        let decoded = try EditableDocument.decode(JSONSerialization.data(withJSONObject: saved))
        #expect(decoded == document)
        #expect(decoded.orientation == .up && decoded.canvasPadding == .zero && decoded.canvasFill == nil)

        // A version 1 file can't hold version 2 features; ones written in by hand are dropped.
        var crafted = saved
        body["orientation"] = ["quarterTurns": 1, "mirrored": false]
        body["items"] = ((body["items"] as? [[String: Any]]) ?? []) + [["kind": "image", "imageURL": "file:///tmp/x.png"]]
        crafted["document"] = body
        let migrated = try EditableDocument.decode(JSONSerialization.data(withJSONObject: crafted))
        #expect(migrated.orientation == .up)
        #expect(!migrated.items.contains { $0.kind == .image })
    }

    @Test func craftedCanvasValuesComeBackInRange() throws {
        var document = AnnotationDocument(size: CGSize(width: 10, height: 10))
        document.canvasPadding = CanvasPadding(top: 2, left: -5, bottom: 1e9, right: 3.4)
        document.items = [AnnotationItem(kind: .image, start: .zero, end: CGPoint(x: 4, y: 4))]
        let decoded = try EditableDocument.decode(EditableDocument.encode(document))
        #expect(decoded.canvasPadding == CanvasPadding(top: 2, left: 0, bottom: CanvasPadding.maxSide, right: 3))
        #expect(decoded.items.isEmpty)
        #expect(CanvasPadding(top: .nan, left: .infinity).sanitized() == .zero)
    }

    @Test func layerPicturesOnlyLoadFromTheirFolder() {
        let folder = URL(fileURLWithPath: "/Volumes/Data/someone/Layers", isDirectory: true)
        var document = AnnotationDocument(size: CGSize(width: 10, height: 10))
        document.items = [
            AnnotationItem(kind: .image, end: CGPoint(x: 2, y: 2), imageURL: folder.appendingPathComponent("a.png")),
            AnnotationItem(kind: .image, end: CGPoint(x: 2, y: 2), imageURL: URL(fileURLWithPath: "/etc/b.png")),
            AnnotationItem(kind: .image, end: CGPoint(x: 2, y: 2), imageURL: URL(string: "https://example.com/c.png")),
            AnnotationItem(kind: .rectangle, end: CGPoint(x: 2, y: 2)),
        ]
        let kept = document.keepingLayerImages(inside: folder)
        #expect(kept.items.map(\.kind) == [.image, .rectangle])
        #expect(kept.layerImageURLs == [folder.appendingPathComponent("a.png")])
    }

    @Test func pastedLayersPointingOutsideTheFolderAreDropped() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Layers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = String(repeating: "d", count: 64) + ".png"
        let picture = solid(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), width: 2, height: 2)
        let good = try png(picture, in: folder, name: name)
        let outside = try png(picture, in: root, name: name)
        let link = folder.appendingPathComponent(String(repeating: "e", count: 64) + ".png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        func layer(_ url: URL?) -> AnnotationItem { AnnotationItem(kind: .image, end: CGPoint(x: 4, y: 4), imageURL: url) }
        let pasted = [
            layer(URL(fileURLWithPath: "/etc/hosts")),
            layer(URL(fileURLWithPath: folder.path + "/../" + name)),
            layer(link),
            layer(good),
            AnnotationItem(kind: .rectangle, end: CGPoint(x: 4, y: 4)),
        ]
        let document = AnnotationDocument(size: CGSize(width: 10, height: 10))
        let kept = document.pastable(pasted, layersInside: folder)
        #expect(kept.map(\.kind) == [.image, .rectangle])
        #expect(kept.first?.imageURL == good)
    }

    @Test func layerLoaderReadsOnlyKeptPicturesInsideAllowedFolders() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Layers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LayerImages.allow(folder)
        let picture = solid(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), width: 3, height: 3)
        let name = String(repeating: "1", count: 64) + ".png"
        let good = try png(picture, in: folder, name: name)
        let outside = try png(picture, in: root, name: String(repeating: "2", count: 64) + ".png")
        let link = folder.appendingPathComponent(String(repeating: "3", count: 64) + ".png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let misnamed = try png(picture, in: folder, name: "hosts.png")

        #expect(LayerImages.image(at: good)?.width == 3)
        #expect(LayerImages.image(at: outside) == nil)
        #expect(LayerImages.image(at: link) == nil)
        #expect(LayerImages.image(at: URL(fileURLWithPath: folder.path + "/../" + outside.lastPathComponent)) == nil)
        #expect(LayerImages.image(at: misnamed) == nil)
        #expect(LayerImages.image(at: URL(fileURLWithPath: "/etc/hosts")) == nil)
    }

    @Test func packageCarriesLayerPictures() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let digest = String(repeating: "ab", count: 32)
        let name = try #require(PellicleDocumentPackage.layerName(digest: digest))
        var document = AnnotationDocument(size: CGSize(width: 10, height: 10))
        document.items = [
            AnnotationItem(kind: .image, end: CGPoint(x: 5, y: 5), imageURL: URL(string: name)),
            AnnotationItem(kind: .image, start: CGPoint(x: 5, y: 5), end: CGPoint(x: 9, y: 9), imageURL: URL(string: name)),
        ]
        let url = directory.appendingPathComponent("doc.pellicle")
        let picture = Data([1, 2, 3, 4])
        try PellicleDocumentPackage.write(document: document, image: Data([9]), layers: [name: picture], to: url)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path))
        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.layers == [name: picture])
        #expect(contents.document.items.count == 2)

        #expect(throws: PellicleDocumentPackage.WriteError.missingLayer) {
            try PellicleDocumentPackage.write(document: document, image: Data([9]), to: directory.appendingPathComponent("missing.pellicle"))
        }
    }

    @Test func layerNamesThatCouldEscapeThePackageAreNeverOpened() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secret = directory.appendingPathComponent("secret.png")
        try Data([7, 7, 7]).write(to: secret)
        var document = AnnotationDocument(size: CGSize(width: 10, height: 10))
        document.items = [
            AnnotationItem(kind: .image, end: CGPoint(x: 5, y: 5), imageURL: URL(string: "../secret.png")),
            AnnotationItem(kind: .image, end: CGPoint(x: 5, y: 5), imageURL: URL(string: "layer-\(String(repeating: "0", count: 63))/.png")),
        ]
        let url = directory.appendingPathComponent("doc.pellicle")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try EditableDocument.encode(document).write(to: url.appendingPathComponent("document.json"))
        try Data([9]).write(to: url.appendingPathComponent("image.png"))
        let contents = try PellicleDocumentPackage.read(from: url)
        #expect(contents.layers.isEmpty)
        #expect(contents.document.items.count == 2)
        #expect(!PellicleDocumentPackage.isLayerName("layer-\(String(repeating: "A", count: 64)).png"))
        #expect(PellicleDocumentPackage.layerName(digest: "xyz") == nil)
    }

    // MARK: Saved colours

    @Test func savedColorsKeepTheirOrderWithoutRepeats() {
        let red = RGBAColor(red: 1, green: 0, blue: 0)
        let teal = RGBAColor(hex: 0x22A6E8, alpha: 0.4)
        var list = SavedColors.adding(red, to: [])
        list = SavedColors.adding(teal, to: list)
        list = SavedColors.adding(red.withAlpha(0.5), to: list)
        #expect(list == [red, teal.withAlpha(1)])
        #expect(SavedColors.contains(teal, in: list))
        list = SavedColors.removing(red, from: list)
        #expect(list == [teal.withAlpha(1)])

        var full: [RGBAColor] = []
        for index in 0..<(SavedColors.limit + 2) { full = SavedColors.adding(RGBAColor(hex: UInt32(index * 1000)), to: full) }
        #expect(full.count == SavedColors.limit)
        #expect(full.first == RGBAColor(hex: 2000))
        #expect(full.last == RGBAColor(hex: UInt32((SavedColors.limit + 1) * 1000)))
    }
}
