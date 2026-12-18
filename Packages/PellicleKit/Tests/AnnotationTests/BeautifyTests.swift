import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Annotation

struct BeautifyTests {
    private let blue = RGBAColor(red: 0, green: 0, blue: 1)

    @Test func everyAspectSetsItsRatio() throws {
        let base = try Canvas.solid(width: 100, height: 60, gray: 0)
        for aspect in BeautifyStyle.Aspect.allCases where aspect.ratio != nil {
            var document = AnnotationDocument(image: base, scale: 1)
            document.style = BeautifyStyle(enabled: true, padding: 10, aspect: aspect)
            let size = AnnotationRenderer.layout(for: document).canvasSize
            #expect(abs(size.width / size.height - aspect.ratio!) < 0.02, "\(aspect.title)")
            #expect(size.width >= 120 && size.height >= 80, "\(aspect.title) cut into the padding")
        }
    }

    @Test func customRatioIsUsedAndAZeroSideFallsBackToFitting() throws {
        let base = try Canvas.solid(width: 100, height: 100, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 0, aspect: .custom, customRatio: CGSize(width: 3, height: 1))
        #expect(AnnotationRenderer.layout(for: document).canvasSize == CGSize(width: 300, height: 100))
        document.style.customRatio = CGSize(width: 0, height: 5)
        #expect(AnnotationRenderer.layout(for: document).canvasSize == CGSize(width: 100, height: 100))
    }

    @Test func alignmentPutsTheImageFlushAgainstThatEdge() throws {
        let base = try Canvas.solid(width: 100, height: 100, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 20, aspect: .wide, alignment: .bottomTrailing)
        var layout = AnnotationRenderer.layout(for: document)
        #expect(layout.imageRect.maxX == layout.canvasSize.width)
        #expect(layout.imageRect.maxY == layout.canvasSize.height)

        document.style.alignment = .topLeading
        layout = AnnotationRenderer.layout(for: document)
        #expect(layout.imageRect.origin == .zero)

        document.style.alignment = .center
        layout = AnnotationRenderer.layout(for: document)
        #expect(abs(layout.imageRect.midX - layout.canvasSize.width / 2) <= 0.5)
        #expect(abs(layout.imageRect.midY - layout.canvasSize.height / 2) <= 0.5)

        document.style.alignment = .bottom
        document.style.aspect = .auto
        layout = AnnotationRenderer.layout(for: document)
        #expect(layout.canvasSize == CGSize(width: 140, height: 140))
        #expect(layout.imageRect == CGRect(x: 20, y: 40, width: 100, height: 100))
    }

    @Test func cornersOnAFlushEdgeStaySquare() throws {
        let base = try Canvas.solid(width: 100, height: 100, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 20, background: .solid(blue), cornerRadius: 20, shadow: false, alignment: .bottom)
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 21, 139), [0, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 21, 41), [0, 0, 255]))
    }

    @Test func insetFramesTheImageInItsOwnEdgeColour() throws {
        let base = try Canvas.solid(width: 60, height: 40, gray: 200)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 10, background: .solid(blue), cornerRadius: 0, shadow: false, inset: 8)
        let layout = AnnotationRenderer.layout(for: document)
        #expect(layout.canvasSize == CGSize(width: 96, height: 76))
        #expect(layout.frameRect == CGRect(x: 10, y: 10, width: 76, height: 56))
        #expect(layout.imageRect == CGRect(x: 18, y: 18, width: 60, height: 40))
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 12, 12), [200, 200, 200]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 5, 5), [0, 0, 255]))
    }

    @Test func borderAddsATranslucentRimOutsideTheFrame() throws {
        let base = try Canvas.solid(width: 60, height: 60, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 10, background: .solid(RGBAColor(hex: 0x202020)), cornerRadius: 0, shadow: false, border: 6)
        let layout = AnnotationRenderer.layout(for: document)
        #expect(layout.canvasSize == CGSize(width: 92, height: 92))
        #expect(layout.imageRect == CGRect(x: 16, y: 16, width: 60, height: 60))
        let output = try render(document, base)
        let rim = try Canvas.pixel(output, 13, 40)
        let outside = try Canvas.pixel(output, 5, 40)
        #expect(Int(rim[0]) > Int(outside[0]) + 60)
        document.style.borderTone = .dark
        #expect(try Canvas.pixel(render(document, base), 13, 40)[0] < outside[0])
    }

    @Test func shadowFallsBelowTheFrameAndNotBeyondThePadding() throws {
        let base = try Canvas.solid(width: 100, height: 60, gray: 0)
        var document = AnnotationDocument(image: base, scale: 2)
        document.style = BeautifyStyle(enabled: true, padding: 40, background: .solid(.white), cornerRadius: 0, shadow: true)
        let output = try render(document, base)
        let below = try Canvas.pixel(output, 100, 146)
        let corner = try Canvas.pixel(output, 2, 2)
        #expect(Int(below[0]) < Int(corner[0]) - 25)
        #expect(corner[0] > 250)
        document.style.shadow = false
        #expect(try Canvas.pixel(render(document, base), 100, 146)[0] > 250)
    }

    @Test func decodedLibraryDropsADefaultThatNoLongerExists() throws {
        let json = #"{"presets":[],"defaultID":"\#(UUID().uuidString)"}"#
        var library = try JSONDecoder().decode(BeautifyPresetLibrary.self, from: Data(json.utf8))
        #expect(library.defaultID == nil)
        let saved = library.save(BeautifyStyle(padding: 30))
        #expect(library.defaultID == saved.id)
    }

    @Test func balancedBackgroundTakesTheEdgeColour() throws {
        let base = try image(width: 80, height: 60) { _, _ in [30, 160, 90, 255] }
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 16, background: .balanced, shadow: false)
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 2, 2), [30, 160, 90], tolerance: 3))
    }

    @Test func edgeColourSkipsTransparentMarginsAndOutliers() throws {
        let window = try image(width: 120, height: 90) { x, y in
            let inside = x >= 15 && x < 105 && y >= 15 && y < 75
            guard inside else { return [0, 0, 0, 0] }
            if x < 30 && y < 30 { return [230, 20, 20, 255] }
            return [240, 240, 244, 255]
        }
        let color = try #require(BeautifyBackdrop.edgeColor(of: window))
        #expect(abs(color.red - 240 / 255) < 0.02 && abs(color.blue - 244 / 255) < 0.02)
        let clear = try image(width: 20, height: 20) { _, _ in [0, 0, 0, 0] }
        #expect(BeautifyBackdrop.edgeColor(of: clear) == nil)
    }

    @Test func wallpapersAreDistinctAndFillTheCanvas() throws {
        let ids = BeautifyWallpaper.all.map(\.id)
        #expect(ids.count >= 8)
        #expect(Set(ids).count == ids.count)
        for wallpaper in BeautifyWallpaper.all {
            #expect(BeautifyWallpaper.named(wallpaper.id) == wallpaper)
            let picture = try #require(wallpaper.image(width: 64, height: 40))
            let corner = try Canvas.pixel(picture, 0, 0)
            let other = try Canvas.pixel(picture, 63, 39)
            #expect(corner[3] == 255 && other[3] == 255, "\(wallpaper.name) has holes")
            #expect(corner != other, "\(wallpaper.name) is flat")
        }
        let base = try Canvas.solid(width: 40, height: 40, gray: 0)
        var document = AnnotationDocument(image: base, scale: 2)
        document.style = BeautifyStyle(enabled: true, padding: 20, background: .wallpaper("lagoon"), shadow: false)
        let output = try render(document, base)
        #expect(output.width == 120 && output.height == 120)
        #expect(try Canvas.pixel(output, 1, 1)[3] == 255)
    }

    @Test func imageBackgroundCoversTheCanvasAndAMissingFileLeavesItClear() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("beautify-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let picture = try image(width: 30, height: 10) { _, _ in [200, 40, 180, 255] }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, picture, nil)
        #expect(CGImageDestinationFinalize(destination))

        let base = try Canvas.solid(width: 50, height: 50, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 25, background: .image(url), shadow: false)
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 1, 1), [200, 40, 180]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 98, 98), [200, 40, 180]))

        document.style.background = .image(URL(fileURLWithPath: "/nonexistent/background.png"))
        #expect(try Canvas.pixel(render(document, base), 1, 1)[3] == 0)
    }

    @Test func aspectFillCentresAndCrops() {
        let rect = BeautifyBackdrop.aspectFill(CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(rect == CGRect(x: -50, y: 0, width: 200, height: 100))
    }

    @Test func olderStylesWithoutNewKeysStillDecode() throws {
        let json = #"{"enabled":true,"padding":30,"background":{"solid":{"_0":{"red":1,"green":0,"blue":0,"alpha":1}}},"cornerRadius":4,"shadow":false,"aspect":"wide"}"#
        let style = try JSONDecoder().decode(BeautifyStyle.self, from: Data(json.utf8))
        #expect(style.padding == 30 && style.aspect == .wide && style.background == .solid(RGBAColor(red: 1, green: 0, blue: 0)))
        #expect(style.alignment == .center && style.inset == 0 && style.border == 0)
    }

    @Test func newStylesRoundTrip() throws {
        let style = BeautifyStyle(
            enabled: true, padding: 12, background: .image(URL(fileURLWithPath: "/tmp/b.jpg")), aspect: .custom,
            customRatio: CGSize(width: 5, height: 2), alignment: .topTrailing, inset: 4, border: 3, borderTone: .dark
        )
        #expect(try JSONDecoder().decode(BeautifyStyle.self, from: JSONEncoder().encode(style)) == style)
        for background in [BeautifyStyle.Background.balanced, .wallpaper("dune")] {
            var copy = style
            copy.background = background
            #expect(try JSONDecoder().decode(BeautifyStyle.self, from: JSONEncoder().encode(copy)) == copy)
        }
    }

    // MARK: Presets

    @Test func savedPresetsGetNumberedNamesAndTheFirstIsTheDefault() {
        var library = BeautifyPresetLibrary()
        let first = library.save(BeautifyStyle(padding: 10))
        let second = library.save(BeautifyStyle(padding: 20))
        #expect(first.name == "Preset 1" && second.name == "Preset 2")
        #expect(first.style.enabled)
        #expect(library.defaultPreset == first)
        let named = library.save(BeautifyStyle(padding: 30), named: "  Preset 1 ")
        #expect(named.name == "Preset 1 2")
    }

    @Test func renameTrimsAndIgnoresBlankNames() {
        var library = BeautifyPresetLibrary()
        let a = library.save(BeautifyStyle(), named: "Soft")
        let b = library.save(BeautifyStyle(padding: 8), named: "Tight")
        library.rename(a.id, to: "  Launch  ")
        library.rename(b.id, to: "   ")
        #expect(library.preset(withID: a.id)?.name == "Launch")
        #expect(library.preset(withID: b.id)?.name == "Tight")
        library.rename(b.id, to: "launch")
        #expect(library.preset(withID: b.id)?.name == "launch 2")
    }

    @Test func deletingTheDefaultLeavesNoDefault() {
        var library = BeautifyPresetLibrary()
        let a = library.save(BeautifyStyle())
        let b = library.save(BeautifyStyle(padding: 4))
        library.setDefault(b.id)
        library.delete(a.id)
        #expect(library.defaultID == b.id)
        library.delete(b.id)
        #expect(library.defaultID == nil && library.presets.isEmpty)
        library.setDefault(UUID())
        #expect(library.defaultID == nil)
    }

    @Test func matchingIgnoresWhetherTheStyleIsOn() {
        var library = BeautifyPresetLibrary()
        let preset = library.save(BeautifyStyle(padding: 44, background: .balanced))
        var style = preset.style
        style.enabled = false
        #expect(library.preset(matching: style) == preset)
        style.padding = 45
        #expect(library.preset(matching: style) == nil)
        library.update(preset.id, to: style)
        #expect(library.preset(matching: style)?.id == preset.id)
    }

    @Test func libraryRoundTripsAndTheStarterHasADefault() throws {
        let starter = BeautifyPresetLibrary.starter
        #expect(starter.presets.count == 2 && starter.defaultPreset != nil)
        #expect(try JSONDecoder().decode(BeautifyPresetLibrary.self, from: JSONEncoder().encode(starter)) == starter)
    }

    private func render(_ document: AnnotationDocument, _ base: CGImage) throws -> CGImage {
        try #require(AnnotationRenderer.render(document, baseImage: base))
    }

    private func image(width: Int, height: Int, rgba: (Int, Int) -> [UInt8]) throws -> CGImage {
        var bytes = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let pixel = rgba(x, y)
                let alpha = Double(pixel[3]) / 255
                bytes += pixel.prefix(3).map { UInt8((Double($0) * alpha).rounded()) } + [pixel[3]]
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }
}
