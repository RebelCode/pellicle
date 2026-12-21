import CoreGraphics
import Foundation
import Testing
@testable import MotionTrack

@Suite struct CursorStyleExtrasTests {
    @Test func readsStylesWrittenBeforeShapesAndColours() throws {
        let old = #"{"clickRipple":true,"isVisible":true,"size":1.5,"smoothing":false}"#
        let style = try JSONDecoder().decode(CursorStyle.self, from: Data(old.utf8))
        #expect(style == CursorStyle(isVisible: true, smoothing: false, size: 1.5, clickRipple: true))
        #expect(style.shape == .recorded && style.color == nil && !style.hidesWhenIdle)
    }

    @Test func roundTripsEveryField() throws {
        let style = CursorStyle(size: 2.25, clickRipple: true, shape: .dot, color: CursorColor.swatches[1], hidesWhenIdle: true)
        let decoded = try JSONDecoder().decode(CursorStyle.self, from: JSONEncoder().encode(style))
        #expect(decoded == style)
    }

    @Test func rejectsSizesAndColoursOutsideTheRange() {
        #expect(CursorStyle(size: 3).isValid)
        #expect(!CursorStyle(size: 9).isValid)
        #expect(!CursorStyle(size: .nan).isValid)
        #expect(!CursorStyle(color: CursorColor(red: 2, green: 0, blue: 0)).isValid)
        #expect(!CursorStyle(color: CursorColor(red: .infinity, green: 0, blue: 0)).isValid)
    }
}

@Suite struct CursorIdleTests {
    /// Moves for two seconds, rests for four, moves again for a second.
    private func restingTrack(click: Double? = nil) -> CursorTrack {
        var log = CursorLog()
        for step in 0...420 {
            let time = Double(step) / 60
            let x = time < 2 ? time / 4 : time < 6 ? 0.5 : 0.5 + (time - 6) / 4
            log.add(hostTime: time, x: x, y: 0.5)
        }
        if let click { log.click(hostTime: click, x: 0.5, y: 0.5) }
        return log.track(areaWidth: 800, areaHeight: 500, cursorShown: true) { $0 }
    }

    @Test func fadesOutWhileThePointerRestsAndBackWhenItMoves() {
        let idle = CursorIdle(track: restingTrack())
        #expect(idle.opacity(at: 1) == 1)
        #expect(idle.opacity(at: 2 + CursorIdle.delay - 0.05) == 1)
        let fading = idle.opacity(at: 2 + CursorIdle.delay + CursorIdle.fadeOut / 2)
        #expect(fading > 0.3 && fading < 0.7)
        #expect(idle.opacity(at: 5) == 0)
        #expect(idle.opacity(at: 6 - CursorIdle.fadeIn / 2) > 0.3)
        #expect(idle.opacity(at: 6.5) == 1)
    }

    @Test func aClickWhileRestingShowsTheCursor() {
        let idle = CursorIdle(track: restingTrack(click: 4.5))
        #expect(idle.opacity(at: 4.6) == 1)
        #expect(CursorIdle(track: restingTrack()).opacity(at: 4.6) == 0)
    }

    @Test func aHandThatNeverRestsNeverHides() {
        var log = CursorLog()
        for step in 0...600 { log.add(hostTime: Double(step) / 60, x: Double(step) / 600, y: 0.5) }
        let idle = CursorIdle(track: log.track(areaWidth: 800, areaHeight: 500, cursorShown: true) { $0 })
        #expect(stride(from: 0.0, through: 10, by: 0.25).allSatisfy { idle.opacity(at: $0) == 1 })
    }

    @Test func tinyShakesCountAsResting() {
        var log = CursorLog()
        for step in 0...360 {
            let time = Double(step) / 60
            log.add(hostTime: time, x: 0.5 + 0.0015 * sin(Double(step) * 2.7) + 0.001 * sin(Double(step) * 7.3), y: 0.5 - 0.0015 * sin(Double(step) * 2.7))
        }
        let idle = CursorIdle(track: log.track(areaWidth: 800, areaHeight: 500, cursorShown: true) { $0 })
        #expect(idle.opacity(at: 5) == 0)
    }
}

@Suite struct MotionBlurTests {
    @Test func shutterFollowsStrengthAndFrameRate() {
        #expect(MotionBlur(isOn: false, strength: 1).shutter(frameRate: 30) == 0)
        #expect(abs(MotionBlur(isOn: true, strength: 0.5).shutter(frameRate: 30) - 1.0 / 60) < 1e-12)
        #expect(MotionBlur(isOn: true, strength: 4).shutter(frameRate: 30) == 1.0 / 30)
        #expect(MotionBlur(isOn: true, strength: 0.5).shutter(frameRate: 0) == 0)
    }

    @Test func samplesSpreadAcrossTheShutterAroundTheFrame() {
        let times = MotionBlur.sampleTimes(at: 2, shutter: 0.04, count: 8)
        #expect(times.count == 8)
        #expect(abs(times[0] - 1.98) < 1e-12 && abs(times[7] - 2.02) < 1e-12)
        #expect(abs(times.reduce(0, +) / 8 - 2) < 1e-12)
        #expect(MotionBlur.sampleTimes(at: 2, shutter: 0) == [2])
    }

    @Test func cropTravelIsZeroForAStillCropAndGrowsWithAZoom() {
        let size = CGSize(width: 1920, height: 1080)
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        #expect(MotionBlur.cropTravel(from: full, to: full, outputSize: size) == 0)
        let zoomed = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        #expect(MotionBlur.cropTravel(from: full, to: zoomed, outputSize: size) > 100)
        let panned = CGRect(x: 0.0005, y: 0, width: 1, height: 1)
        #expect(MotionBlur.cropTravel(from: full, to: panned, outputSize: size) < MotionBlur.threshold)
    }

    @Test func travelAddsUpThePath() {
        #expect(MotionBlur.travel([CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 4), CGPoint(x: 3, y: 10)]) == 11)
        #expect(MotionBlur.travel([CGPoint(x: 1, y: 1)]) == 0)
    }
}
