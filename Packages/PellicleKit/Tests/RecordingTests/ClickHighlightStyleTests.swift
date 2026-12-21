import Foundation
import Recording
import Testing

struct ClickHighlightStyleTests {
    @Test func standardIsAnAnimatedAccentRing() {
        let style = ClickHighlightStyle.standard
        #expect(style.tint == .accent)
        #expect(style.tint.rgb == nil)
        #expect(style.shape == .ring)
        #expect(style.size == .medium)
        #expect(style.animated)
    }

    @Test func sizesGrowAndRingsThickenWithThem() {
        let diameters = ClickHighlightStyle.Size.allCases.map(\.diameter)
        #expect(diameters == diameters.sorted())
        #expect(Set(diameters).count == 3)
        let widths = ClickHighlightStyle.Size.allCases.map { ClickHighlightStyle(size: $0).lineWidth }
        #expect(widths == widths.sorted())
        #expect(widths.allSatisfy { $0 >= 2 })
    }

    @Test func ringStrokesAndFilledDoesNot() {
        let ring = ClickHighlightStyle(shape: .ring)
        let filled = ClickHighlightStyle(shape: .filled)
        #expect(ring.strokeOpacity > 0.5)
        #expect(ring.lineWidth > 0)
        #expect(filled.strokeOpacity == 0)
        #expect(filled.lineWidth == 0)
        #expect(filled.fillOpacity > ring.fillOpacity)
    }

    @Test func stillClicksShowAtFullSize() {
        #expect(ClickHighlightStyle(animated: true).startScale < 1)
        #expect(ClickHighlightStyle(animated: false).startScale == 1)
    }

    @Test func everyFixedTintHasComponentsInRange() {
        for tint in ClickHighlightStyle.Tint.allCases where tint != .accent {
            let rgb = try! #require(tint.rgb)
            for value in [rgb.red, rgb.green, rgb.blue] { #expect((0...1).contains(value)) }
            #expect(!tint.name.isEmpty)
        }
    }

    @Test func roundTripsThroughJSON() throws {
        let style = ClickHighlightStyle(tint: .yellow, size: .large, shape: .filled, animated: false)
        let decoded = try JSONDecoder().decode(ClickHighlightStyle.self, from: JSONEncoder().encode(style))
        #expect(decoded == style)
    }

    @Test func unknownAndMissingValuesFallBack() throws {
        let json = Data(#"{"tint":"magenta","size":"large"}"#.utf8)
        let decoded = try JSONDecoder().decode(ClickHighlightStyle.self, from: json)
        #expect(decoded.tint == .accent)
        #expect(decoded.size == .large)
        #expect(decoded.shape == .ring)
        #expect(decoded.animated)
    }
}
