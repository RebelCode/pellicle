import CoreGraphics
import Recording
import Testing

struct RecordingFormatTests {
    private let retinaArea = CGSize(width: 1512, height: 982)

    @Test func nativeKeepsEveryPixel() {
        let size = RecordingResolution.native.outputSize(points: retinaArea, scale: 2)
        #expect(size.width == 3024 && size.height == 1964)
    }

    @Test func oneXRecordsAPixelPerPoint() {
        let size = RecordingResolution.oneX.outputSize(points: retinaArea, scale: 2)
        #expect(size.width == 1512 && size.height == 982)
    }

    @Test func capScalesTheShorterSideDownAndKeepsTheShape() {
        let size = RecordingResolution.p1080.outputSize(points: retinaArea, scale: 2)
        #expect(size.height == 1080)
        #expect(size.width == 1662)
        let ratio = Double(size.width) / Double(size.height)
        #expect(abs(ratio - 1512.0 / 982.0) < 0.01)
    }

    @Test func capNeverScalesUp() {
        let small = CGSize(width: 400, height: 300)
        let size = RecordingResolution.p1080.outputSize(points: small, scale: 2)
        #expect(size.width == 800 && size.height == 600)
        #expect(RecordingResolution.p2160.outputSize(points: small, scale: 1) == (400, 300))
    }

    @Test func portraitAreasCapTheWidth() {
        let size = RecordingResolution.p720.outputSize(points: CGSize(width: 600, height: 1200), scale: 2)
        #expect(size.width == 720 && size.height == 1440)
    }

    @Test func sidesComeOutEven() {
        for resolution in RecordingResolution.allCases {
            let size = resolution.outputSize(points: CGSize(width: 333.3, height: 207.7), scale: 2)
            #expect(size.width % 2 == 0 && size.height % 2 == 0, "\(resolution)")
            #expect(size.width >= 2 && size.height >= 2)
        }
    }

    @Test func highFrameRateOnlyOnFastDisplays() {
        #expect(RecordingFrameRate.choices(maximumDisplayRate: 60) == [15, 24, 30, 60])
        #expect(RecordingFrameRate.choices(maximumDisplayRate: 120) == [15, 24, 30, 60, 120])
    }
}
