import Testing
@testable import Trimming

struct TrimRangeTests {
    @Test func startsAtFullLength() {
        let range = TrimRange(duration: 12)
        #expect(range.start == 0)
        #expect(range.end == 12)
        #expect(range.length == 12)
        #expect(range.isFullLength())
    }

    @Test func handlesStopShortOfEachOther() {
        var range = TrimRange(duration: 10, minimumLength: 0.5)
        range.setEnd(4)
        range.setStart(9)
        #expect(range.start == 3.5)
        range.setEnd(1)
        #expect(range.end == 4)
        #expect(range.length == 0.5)
        #expect(!range.isFullLength())
    }

    @Test func endsStayInsideTheClip() {
        var range = TrimRange(duration: 10)
        range.setStart(-3)
        range.setEnd(42)
        #expect(range.start == 0)
        #expect(range.end == 10)
    }

    @Test func clampKeepsThePlayheadInRange() {
        var range = TrimRange(duration: 10)
        range.setStart(2)
        range.setEnd(6)
        #expect(range.clamp(1) == 2)
        #expect(range.clamp(4) == 4)
        #expect(range.clamp(8) == 6)
        #expect(range.contains(2))
        #expect(!range.contains(6.01))
    }

    @Test func resetRestoresTheWholeClip() {
        var range = TrimRange(duration: 5)
        range.setStart(1)
        range.setEnd(2)
        range.reset()
        #expect(range == TrimRange(duration: 5))
    }

    @Test func minimumLengthNeverExceedsAShortClip() {
        var range = TrimRange(duration: 0.05, minimumLength: 0.1)
        #expect(range.minimumLength == 0.05)
        range.setStart(0.04)
        #expect(range.start == 0)
    }

    @Test func badDurationsBecomeEmpty() {
        #expect(TrimRange(duration: .nan).duration == 0)
        #expect(TrimRange(duration: -4).duration == 0)
    }

    @Test func snapsToWholeFrames() {
        #expect(TrimRange.snap(1.016, frameRate: 30) == 1.0)
        #expect(TrimRange.snap(1.02, frameRate: 30) == 31.0 / 30)
        #expect(TrimRange.snap(0.5, frameRate: 0) == 0.5)
    }

    @Test func toleranceCountsNearEndsAsFull() {
        var range = TrimRange(duration: 10)
        range.setEnd(9.9995)
        #expect(range.isFullLength())
        #expect(!range.isFullLength(tolerance: 0))
    }
}

struct TimelineScaleTests {
    @Test func mapsBothWays() {
        let scale = TimelineScale(minX: 14, width: 400, duration: 8)
        #expect(scale.x(for: 0) == 14)
        #expect(scale.x(for: 8) == 414)
        #expect(scale.x(for: 2) == 114)
        #expect(scale.time(at: 214) == 4)
    }

    @Test func clampsOutsideTheStrip() {
        let scale = TimelineScale(minX: 10, width: 100, duration: 4)
        #expect(scale.time(at: -50) == 0)
        #expect(scale.time(at: 500) == 4)
        #expect(scale.x(for: 99) == 110)
    }

    @Test func emptyScalesDontDivideByZero() {
        #expect(TimelineScale(minX: 5, width: 0, duration: 4).time(at: 20) == 0)
        #expect(TimelineScale(minX: 5, width: 100, duration: 0).x(for: 3) == 5)
    }

    @Test func thumbnailsCoverTheStrip() {
        let scale = TimelineScale(minX: 0, width: 500, duration: 10)
        #expect(scale.thumbnailCount(thumbnailWidth: 70) == 8)
        #expect(scale.thumbnailCount(thumbnailWidth: 0) == 1)
        #expect(scale.thumbnailTimes(count: 4) == [1.25, 3.75, 6.25, 8.75])
        #expect(scale.thumbnailTimes(count: 0).isEmpty)
    }
}

struct TimecodeTests {
    @Test func formatsMinutesAndHundredths() {
        #expect(Timecode.string(0) == "0:00.00")
        #expect(Timecode.string(7.4) == "0:07.40")
        #expect(Timecode.string(65.129) == "1:05.12")
        #expect(Timecode.string(3727.5) == "1:02:07.50")
    }

    @Test func fractionDigitsAreAdjustable() {
        #expect(Timecode.string(9.99, fractionDigits: 0) == "0:09")
        #expect(Timecode.string(9.99, fractionDigits: 1) == "0:09.9")
    }

    @Test func badValuesReadAsZero() {
        #expect(Timecode.string(-2) == "0:00.00")
        #expect(Timecode.string(.infinity) == "0:00.00")
    }

    @Test func durationRoundsToTheNearestSecond() {
        #expect(Timecode.duration(7.98) == "0:08")
        #expect(Timecode.duration(5.4) == "0:05")
        #expect(Timecode.duration(65.5) == "1:06")
        #expect(Timecode.duration(0) == "0:00")
        #expect(Timecode.duration(-.infinity) == "0:00")
    }

    @Test func durationUnderASecondShowsTenths() {
        #expect(Timecode.duration(0.47) == "0:00.4")
        #expect(Timecode.duration(0.96) == "0:01")
    }
}

struct ExportSizingTests {
    @Test func scalesTheShortSideAndKeepsSidesEven() {
        let size = ExportSizing.size(width: 2880, height: 1800, shortSide: 720)
        #expect(size.width == 1152)
        #expect(size.height == 720)
        let odd = ExportSizing.size(width: 1001, height: 777, shortSide: nil)
        #expect(odd.width == 1002 && odd.height == 778)
    }

    @Test func neverScalesUp() {
        let size = ExportSizing.size(width: 640, height: 400, shortSide: 1080)
        #expect(size.width == 640 && size.height == 400)
    }

    @Test func portraitUsesWidthAsTheShortSide() {
        let size = ExportSizing.size(width: 1170, height: 2532, shortSide: 540)
        #expect(size.width == 540)
        #expect(size.height == 1168)
    }

    @Test func gifWidthKeepsAspect() {
        let size = ExportSizing.size(width: 1440, height: 900, maxWidth: 640)
        #expect(size.width == 640 && size.height == 400)
        let untouched = ExportSizing.size(width: 300, height: 200, maxWidth: 640)
        #expect(untouched.width == 300 && untouched.height == 200)
    }

    @Test func bitRateScalesWithPixelsAndHasAFloor() {
        #expect(ExportSizing.bitRate(width: 1920, height: 1080, frameRate: 30, bitsPerPixel: 0.1) == 6_220_800)
        #expect(ExportSizing.bitRate(width: 100, height: 100, frameRate: 30, bitsPerPixel: 0.1) == 500_000)
    }

    @Test func emptyFramesStayEmpty() {
        #expect(ExportSizing.size(width: 0, height: 100, shortSide: 720) == (0, 0))
    }
}
