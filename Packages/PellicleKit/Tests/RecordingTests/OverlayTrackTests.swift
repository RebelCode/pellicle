import CoreGraphics
import Foundation
import Testing
@testable import Recording

@Suite struct KeystrokeTrackTests {
    /// Recording starts at host 100 and pauses from 101 to 102.
    private let timeline: (Double) -> Double? = { host in
        if host < 100 { return nil }
        if host < 101 { return host - 100 }
        if host < 102 { return nil }
        return host - 101
    }

    @Test func logPlacesWhatShowedOnTheRecordingAndDropsThePause() {
        var log = KeystrokeLog()
        log.record(nil, hostTime: 99)
        log.record(.keys(["⌘", "C"], count: 1), hostTime: 100.2)
        log.record(.keys(["⌘", "C"], count: 1), hostTime: 100.25)
        log.record(.keys(["⌘", "C"], count: 2), hostTime: 100.4)
        log.record(nil, hostTime: 100.9)
        log.record(.text("hidden"), hostTime: 101.5)
        log.record(nil, hostTime: 101.8)
        log.record(.text("hello"), hostTime: 102.5)
        let events = log.events(timeline: timeline)
        #expect(events.map(\.time) == [0.2, 0.4, 0.9, 1.5])
        #expect(events[1].display == .keys(["⌘", "C"], count: 2))
        #expect(events[2].display == nil)
        #expect(events[3].display == .text("hello"))
    }

    @Test func fadesInOnceAndOutAfterTheClear() {
        let track = KeystrokeTrack(position: .bottom, size: .medium, style: .dark, areaWidth: 800, areaHeight: 500, events: [
            .init(time: 1, display: .keys(["⌘", "S"], count: 1)),
            .init(time: 1.5, display: .keys(["⌘", "S"], count: 2)),
            .init(time: 3, display: nil),
        ])
        #expect(track.state(at: 0.9) == nil)
        let appearing = track.state(at: 1 + KeystrokeTrack.fadeIn / 2)
        #expect(appearing.map { $0.opacity > 0.4 && $0.opacity < 0.6 } == true)
        let replaced = track.state(at: 1.52)
        #expect(replaced?.display == .keys(["⌘", "S"], count: 2) && replaced?.opacity == 1)
        let fading = track.state(at: 3 + KeystrokeTrack.fadeOut / 2)
        #expect(fading?.display == .keys(["⌘", "S"], count: 2))
        #expect(fading.map { $0.opacity > 0.4 && $0.opacity < 0.6 } == true)
        #expect(track.state(at: 3 + KeystrokeTrack.fadeOut + 0.01) == nil)
    }

    @Test func roundTripsAndRejectsDamagedFiles() throws {
        let track = KeystrokeTrack(position: .topRight, size: .large, style: .light, areaWidth: 800, areaHeight: 500, events: [
            .init(time: 0.5, display: .text("hi")), .init(time: 1, display: nil),
        ])
        #expect(KeystrokeTrack.decode(try track.encoded()) == track)
        var backwards = track
        backwards.events.reverse()
        #expect(KeystrokeTrack.decode(try backwards.encoded()) == nil)
        var long = track
        long.events[0].text = String(repeating: "a", count: KeystrokeTrack.maxLabelLength + 1)
        #expect(KeystrokeTrack.decode(try long.encoded()) == nil)
        var negative = track
        negative.events[0].time = -1
        #expect(KeystrokeTrack.decode(try negative.encoded()) == nil)
        #expect(!track.isEmpty)
        #expect(KeystrokeTrack(position: .bottom, size: .medium, style: .dark, areaWidth: 1, areaHeight: 1).isEmpty)
    }
}

@Suite struct CameraTrackTests {
    private var track: CameraTrack {
        CameraTrack(shape: .circle, mirrored: true, areaWidth: 1000, areaHeight: 500, start: 0.1, placements: [
            .init(time: 0, frame: CGRect(x: 0.7, y: 0.5, width: 0.2, height: 0.4)),
            .init(time: 2, frame: CGRect(x: 0, y: 0, width: 1, height: 1), fullFrame: true),
            .init(time: 3, frame: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.4), hidden: true),
        ])
    }

    @Test func findsThePlacementInForce() {
        #expect(track.placement(at: -1)?.time == 0)
        #expect(track.placement(at: 1.9)?.fullFrame == false)
        #expect(track.placement(at: 2.5)?.fullFrame == true)
        #expect(track.placement(at: 9)?.hidden == true)
    }

    @Test func startsTheEditorWhereTheBubbleSat() {
        let layout = track.initialLayout
        #expect(abs(layout.centerX - 0.8) < 1e-9 && abs(layout.centerY - 0.7) < 1e-9)
        // 0.4 of a 500 pt area is 200 pt, 0.4 of the shorter side.
        #expect(abs(layout.size - 0.4) < 1e-9)
        #expect(layout.shape == .circle && layout.mirrored)
    }

    @Test func layoutFramesStayInsideThePicture() {
        let picture = CGSize(width: 1920, height: 1080)
        let layout = CameraLayout(shape: .roundedRect, size: 0.3, centerX: 0.99, centerY: 0.99)
        let frame = layout.frame(in: picture)
        #expect(frame.height == 324 && frame.width == 432)
        #expect(frame.maxX <= picture.width && frame.maxY <= picture.height)
        let moved = layout.moved(by: CGSize(width: -960, height: 0), in: picture)
        #expect(abs(moved.centerX - (1 - Double(216.0 / 1920) - 0.5)) < 0.01)
        let pushed = layout.moved(by: CGSize(width: 5000, height: 5000), in: picture)
        #expect(pushed.frame(in: picture).maxX == picture.width)
        #expect(CameraLayout(shape: .circle).cornerRadius(height: 100) == 50)
        #expect(CameraLayout(shape: .square).cornerRadius(height: 100) < CameraLayout(shape: .roundedRect).cornerRadius(height: 100))
    }

    @Test func rejectsDamagedFiles() throws {
        #expect(CameraTrack.decode(try track.encoded()) == track)
        var bad = track
        bad.placements[1].time = -5
        #expect(CameraTrack.decode(try bad.encoded()) == nil)
        bad = track
        bad.placements[0].width = .infinity
        #expect((try? bad.encoded()).flatMap(CameraTrack.decode) == nil)
        bad = track
        bad.areaWidth = 0
        #expect(CameraTrack.decode(try bad.encoded()) == nil)
    }
}

@Suite struct CameraPlacementLogTests {
    private let bubble = CGRect(x: 0.7, y: 0.6, width: 0.2, height: 0.3)

    @Test func aStillBubbleLogsOnce() {
        var log = CameraPlacementLog()
        for step in 0..<30 { log.record(frame: bubble.offsetBy(dx: step.isMultiple(of: 2) ? 0.00001 : 0, dy: 0), fullFrame: false, hidden: false, hostTime: 100 + Double(step) / 15) }
        #expect(log.count == 1)
    }

    @Test func changesMadeWhilePausedHoldFromTheResume() {
        var log = CameraPlacementLog()
        log.record(frame: bubble, fullFrame: false, hidden: false, hostTime: 100)
        log.record(frame: bubble, fullFrame: true, hidden: false, hostTime: 101.5)
        log.record(frame: bubble.offsetBy(dx: -0.3, dy: 0), fullFrame: false, hidden: false, hostTime: 103)
        // Recording starts at 100 and pauses from 101 to 102: 101.5 lands where the pause is.
        let placements = log.placements { host in host < 101 ? host - 100 : host < 102 ? 1 : host - 101 }
        #expect(placements.map(\.time) == [0, 1, 2])
        #expect(placements[1].fullFrame)
        #expect(abs(placements[2].x - 0.4) < 0.0001)
    }

    @Test func changesAtTheSameMomentKeepTheLast() {
        var log = CameraPlacementLog()
        log.record(frame: bubble, fullFrame: false, hidden: false, hostTime: 100)
        log.record(frame: bubble, fullFrame: false, hidden: true, hostTime: 101.2)
        log.record(frame: bubble, fullFrame: false, hidden: false, hostTime: 101.6)
        let placements = log.placements { host in host < 101 ? host - 100 : 1 }
        #expect(placements.count == 2 && placements[1].hidden == false)
    }

    @Test func rejectsEmptyAndNonFiniteFrames() {
        var log = CameraPlacementLog()
        log.record(frame: .zero, fullFrame: false, hidden: false, hostTime: 100)
        log.record(frame: bubble, fullFrame: false, hidden: false, hostTime: .nan)
        log.record(frame: CGRect(x: .infinity, y: 0, width: 0.2, height: 0.2), fullFrame: false, hidden: false, hostTime: 100)
        #expect(log.count == 0)
    }
}

@Suite struct CameraPlacementRectTests {
    private let source = CGSize(width: 1280, height: 800)
    /// A round bubble at the bottom right: 160 px across, 32 px from the right edge and 40 px from the bottom.
    private let corner = CameraTrack.Placement(time: 0, frame: CGRect(x: 1088.0 / 1280, y: 600.0 / 800, width: 160.0 / 1280, height: 160.0 / 800))

    @Test func theRecordingsOwnShapeKeepsTheRecordedSpot() {
        let rect = corner.rect(in: source, source: source)
        #expect(abs(rect.minX - 1088) < 0.01 && abs(rect.minY - 600) < 0.01 && abs(rect.width - 160) < 0.01 && abs(rect.height - 160) < 0.01)
        let half = corner.rect(in: CGSize(width: 640, height: 400), source: source)
        #expect(abs(half.width - 80) < 0.01 && abs(half.minX - 544) < 0.01)
    }

    @Test func aVerticalCropKeepsTheBubbleRoundAndInItsCorner() {
        let rect = corner.rect(in: CGSize(width: 450, height: 800), source: source)
        #expect(abs(rect.width - rect.height) < 0.01)
        #expect(abs(rect.width - 160) < 0.01)
        #expect(abs((450 - rect.maxX) - 32) < 0.01 && abs((800 - rect.maxY) - 40) < 0.01)
    }

    @Test func anUpscaledCropScalesWithIt() {
        let rect = corner.rect(in: CGSize(width: 800, height: 1422), source: source)
        #expect(abs(rect.width - rect.height) < 0.01)
        #expect(abs(rect.height - 160 * 1422 / 800) < 0.01)
    }

    @Test func aCentredBubbleStaysCentredAndInside() {
        let middle = CameraTrack.Placement(time: 0, frame: CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.4))
        let rect = middle.rect(in: CGSize(width: 450, height: 800), source: source)
        #expect(abs(rect.midX - 225) < 0.01)
        #expect(rect.minX >= 0 && rect.maxX <= 450)
        #expect(middle.rect(in: .zero, source: source) == .zero)
    }
}
