import CoreGraphics
import Imaging
import Testing

struct SRGBConversionTests {
    private func solid(_ space: CGColorSpace, red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) -> CGImage {
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(colorSpace: space, components: [red, green, blue, alpha])!)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context.makeImage()!
    }

    private func pixel(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes
    }

    @Test func displayP3BecomesSRGBWithTheSameColour() {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        // A P3 orange that sits inside sRGB, so the converted pixel can be checked against the sRGB values.
        let original = solid(p3, red: 0.9, green: 0.5, blue: 0.2)
        let converted = ImageEncoder.convertedToSRGB(original)
        #expect(converted.colorSpace?.name == CGColorSpace.sRGB)
        #expect(converted.width == 4 && converted.height == 4)
        let raw = pixel(original), mapped = pixel(converted)
        #expect(raw != mapped, "the numbers change when the profile does")
        let reference = pixel(solid(CGColorSpace(name: CGColorSpace.sRGB)!, red: 0.9, green: 0.5, blue: 0.2))
        #expect(raw == reference, "control: the same numbers tagged sRGB match the unconverted P3 image")
        // P3 (0.9, 0.5, 0.2) is about sRGB (0.97, 0.47, 0.12): more red, less blue.
        #expect(mapped[0] > raw[0] && mapped[2] < raw[2])
    }

    @Test func sRGBImagesComeBackUntouched() {
        let image = solid(CGColorSpace(name: CGColorSpace.sRGB)!, red: 0.2, green: 0.4, blue: 0.6)
        #expect(ImageEncoder.convertedToSRGB(image) === image)
    }

    @Test func transparencyIsKept() {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let converted = ImageEncoder.convertedToSRGB(solid(p3, red: 1, green: 0, blue: 0, alpha: 0.5))
        let value = pixel(converted)
        #expect((126...129).contains(Int(value[3])))
        #expect(converted.alphaInfo == .premultipliedLast)
    }
}
