#if DEBUG
import AppKit
import AVFoundation
import MotionTrack
import Recording
import Trimming

/// Suite "video-extras": keystrokes and camera kept apart from the picture and drawn in afterwards, editing them,
/// the cursor's styles, size, ripple colour and idle hiding, motion blur, landscape, square and vertical layouts,
/// where a recording's edit data is stored, and recordings made before any of it.
extension DebugSelfTest {
    private static let extrasSeconds = 6.0
    private static let extrasSize = CGSize(width: 1280, height: 800)
    /// Where the synthetic camera bubble sits before it fills the picture, as fractions from the top-left.
    private static let extrasBubble = CGRect(x: 0.74, y: 0.56, width: 0.2, height: 0.32)

    static func videoExtras() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-selftest-extras-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        SettingsStore.shared.videoAutoZoom = false
        SettingsStore.shared.videoMotionBlur = false
        var backdrop = SettingsStore.shared.videoBackdrop
        backdrop.enabled = false
        SettingsStore.shared.videoBackdrop = backdrop
        guard let video = await extrasRecording(in: folder) else { return }
        await editorEditsOverlays(video, folder: folder)
        await editorStylesTheCursor(video, folder: folder)
        await editorBlursMotion(video, folder: folder)
        await editorReframes(video, folder: folder)
        await storageKeepsOneFile(folder: folder)
        await olderRecordingsStillOpen(folder: folder)
    }

    // MARK: Drawing them in

    private static var extrasKeystrokes: KeystrokeTrack {
        KeystrokeTrack(
            position: .bottom, size: .medium, style: .dark, areaWidth: extrasSize.width / 2, areaHeight: extrasSize.height / 2,
            events: [KeystrokeTrack.Event(time: 0.5, display: .keys(["⌘", "⇧", "4"], count: 1)), KeystrokeTrack.Event(time: 2.6, display: nil)]
        )
    }

    private static var extrasCamera: CameraTrack {
        CameraTrack(
            shape: .circle, mirrored: false, areaWidth: extrasSize.width / 2, areaHeight: extrasSize.height / 2, start: 0,
            placements: [
                CameraTrack.Placement(time: 0, frame: extrasBubble),
                CameraTrack.Placement(time: 2, frame: extrasBubble, fullFrame: true),
                CameraTrack.Placement(time: 3, frame: extrasBubble),
            ]
        )
    }

    /// A synthetic recording with its keystrokes, a test-pattern camera movie and a cursor track drawn in as a recording does.
    private static func extrasRecording(in folder: URL) async -> URL? {
        let video = folder.appendingPathComponent("Extras.mp4")
        let movie = folder.appendingPathComponent("camera.mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: extrasSeconds, to: video, size: extrasSize, scene: true, pointer: false)
        } catch {
            check("synthetic recording", false, "\(error)")
            return nil
        }
        guard await CameraRecorder.debugWriteTestPattern(seconds: extrasSeconds + 0.5, to: movie) else {
            check("synthetic camera movie", false, "")
            return nil
        }
        let extras = MotionSidecar.Extras(
            track: DebugRecording.sceneTrack(seconds: extrasSeconds, size: extrasSize, cursorShown: false), keystrokes: extrasKeystrokes, camera: (extrasCamera, movie)
        )
        await MotionSidecar.attach(extras, to: video, drawing: nil, codec: .h264, frameRate: 30)
        guard let contents = MotionSidecar.load(for: video), let clean = contents.clean else {
            check("keystrokes and camera drawn in", false, "no motion folder with an original")
            return nil
        }
        check("motion folder keeps the keystrokes and camera", contents.keystrokes == extrasKeystrokes && contents.camera == extrasCamera && contents.cameraMovie != nil,
              "keystrokes \(contents.keystrokes?.events.count ?? -1) events, camera \(contents.camera?.placements.count ?? -1) placements, movie \(contents.cameraMovie != nil)")
        check("motion folder notes how they were drawn",
              contents.bakedOverlays?.keystrokes == extrasKeystrokes.recordedLook && contents.bakedOverlays?.camera == extrasCamera.initialLayout,
              "\(String(describing: contents.bakedOverlays))")
        guard let baked = await extrasFrame(video, at: 1), let plain = await extrasFrame(clean, at: 1),
              let full = await extrasFrame(video, at: 2.5), let later = await extrasFrame(video, at: 3.5), let plainLater = await extrasFrame(clean, at: 3.5) else {
            check("frames to compare", false, "")
            return nil
        }
        let shown = Bitmap(baked), original = Bitmap(plain)
        check("camera drawn where the bubble sat", extrasIsCamera(shown.average(in: extrasPixels(extrasBubble.centre(16))))
                && !extrasIsCamera(original.average(in: extrasPixels(extrasBubble.centre(16)))),
              "drawn \(shown.average(in: extrasPixels(extrasBubble.centre(16)))) original \(original.average(in: extrasPixels(extrasBubble.centre(16))))")
        let middle = CGRect(x: 0.5, y: 0.5, width: 0, height: 0).centre(16)
        check("camera fills the picture where the recording filled it", extrasIsCamera(Bitmap(full).average(in: extrasPixels(middle)))
                && !extrasIsCamera(shown.average(in: extrasPixels(middle))),
              "at 2.5s \(Bitmap(full).average(in: extrasPixels(middle))), at 1s \(shown.average(in: extrasPixels(middle)))")
        let keysBand = extrasKeysBand(top: false), topBand = extrasKeysBand(top: true)
        let drawn = shown.changed(from: original, in: keysBand), untouched = shown.changed(from: original, in: topBand)
        check("keystrokes drawn while they showed", drawn > 0.02 && untouched < 0.003,
              String(format: "%.3f of the bottom band changed, %.3f of the top band (control)", drawn, untouched))
        let cleared = Bitmap(later).changed(from: Bitmap(plainLater), in: keysBand)
        check("keystrokes gone once cleared", cleared < 0.003, String(format: "%.3f of the bottom band changed at 3.5s", cleared))
        return video
    }

    // MARK: Editing keystrokes and camera

    private static func editorEditsOverlays(_ video: URL, folder: URL) async {
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else {
            return check("editor opens with keystrokes and camera", false, "")
        }
        defer { editor.window?.close() }
        let model = editor.model
        model.shortSide = 0
        check("editor plays the original with both apart", model.sourceURL.lastPathComponent == "clean.mp4" && model.hasKeystrokes && model.hasCamera
                && model.keystrokeLook == extrasKeystrokes.recordedLook && model.cameraFollowsRecording,
              "\(model.sourceURL.lastPathComponent) keys \(model.hasKeystrokes) camera \(model.hasCamera) follows \(model.cameraFollowsRecording)")
        let untouched = folder.appendingPathComponent("untouched.mp4")
        let handedOver = await model.debugExport(to: untouched)
        check("unchanged recording exports as itself", handedOver && extrasFileSize(untouched) == extrasFileSize(video),
              "\(extrasFileSize(untouched)) vs \(extrasFileSize(video)) bytes; \(model.debugUnchangedParts)")
        guard let plain = await extrasFrame(model.sourceURL, at: 1).map(Bitmap.init) else { return check("original frame", false, "") }

        var keys = model.keystrokeLook
        keys.isVisible = false
        model.setKeystrokeLook(keys)
        var camera = model.cameraLayout
        camera.isVisible = false
        model.setCameraLayout(camera)
        if let hidden = await extrasExport(model, folder, "hidden.mp4", at: 1) {
            let bubble = hidden.changed(from: plain, in: extrasPixels(extrasBubble)), band = hidden.changed(from: plain, in: extrasKeysBand(top: false))
            check("hiding both leaves the original picture", bubble < 0.01 && band < 0.003, String(format: "%.3f of the bubble and %.3f of the band changed", bubble, band))
        }

        camera.isVisible = true
        model.setCameraLayout(camera)
        model.seek(to: 1)
        let preview = extrasSize
        model.beginCameraDrag()
        model.dragCamera(by: CGSize(width: -600, height: -300), preview: preview)
        model.endCameraDrag()
        let moved = model.cameraLayout.frame(in: model.contentSize)
        let movedCentre = CGRect(x: moved.midX / extrasSize.width, y: moved.midY / extrasSize.height, width: 0, height: 0).centre(16)
        check("dragging the camera moves it", !model.cameraFollowsRecording && abs(moved.midX - (extrasBubble.midX * extrasSize.width - 600)) < 2
                && abs(moved.midY - (extrasBubble.midY * extrasSize.height - 300)) < 2, "frame \(moved)")
        if let frame = await extrasExport(model, folder, "moved.mp4", at: 1) {
            check("export draws the camera where it was dragged", extrasIsCamera(frame.average(in: extrasPixels(movedCentre)))
                    && !extrasIsCamera(frame.average(in: extrasPixels(extrasBubble.centre(16)))),
                  "new spot \(frame.average(in: extrasPixels(movedCentre))), old spot \(frame.average(in: extrasPixels(extrasBubble.centre(16))))")
            let corner = CGRect(x: (moved.minX + 14) / extrasSize.width, y: (moved.minY + 14) / extrasSize.height, width: 0, height: 0).centre(4)
            check("control: a circle leaves its corners to the picture", !extrasIsCamera(frame.average(in: extrasPixels(corner))), "\(frame.average(in: extrasPixels(corner)))")
            if let full = await extrasFrame(folder.appendingPathComponent("moved.mp4"), at: 2.5).map(Bitmap.init) {
                let middle = CGRect(x: 0.5, y: 0.5, width: 0, height: 0).centre(16)
                check("where it filled the recording, the moved camera still does", extrasIsCamera(full.average(in: extrasPixels(middle))), "\(full.average(in: extrasPixels(middle)))")
            }
        }

        camera = model.cameraLayout
        camera.shape = .square
        model.setCameraLayout(camera)
        let square = model.cameraLayout.frame(in: model.contentSize)
        if let frame = await extrasExport(model, folder, "square.mp4", at: 1) {
            let corner = CGRect(x: (square.minX + 14) / extrasSize.width, y: (square.minY + 14) / extrasSize.height, width: 0, height: 0).centre(4)
            check("a square camera fills its corners", extrasIsCamera(frame.average(in: extrasPixels(corner))), "\(frame.average(in: extrasPixels(corner))) frame \(square)")
        }

        keys.isVisible = true
        keys.position = .top
        model.setKeystrokeLook(keys)
        camera.isVisible = false
        model.setCameraLayout(camera)
        if let frame = await extrasExport(model, folder, "keys-top.mp4", at: 1) {
            let top = frame.changed(from: plain, in: extrasKeysBand(top: true)), bottom = frame.changed(from: plain, in: extrasKeysBand(top: false))
            check("keystrokes move to the top", top > 0.02 && bottom < 0.003, String(format: "%.3f of the top band changed, %.3f of the bottom", top, bottom))
        }
    }

    // MARK: Cursor

    private static func editorStylesTheCursor(_ video: URL, folder: URL) async {
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else { return check("editor opens for the cursor", false, "") }
        defer { editor.window?.close() }
        let model = editor.model
        model.shortSide = 0
        model.setAutoZoom(false)
        model.setKeystrokeLook(KeystrokeLook(isVisible: false))
        var hiddenCamera = model.cameraLayout
        hiddenCamera.isVisible = false
        model.setCameraLayout(hiddenCamera)
        let time = 1.0
        let tip = DebugRecording.sceneCursor(progress: CGFloat(time / extrasSeconds), size: extrasSize)
        let around = CGRect(x: tip.x * extrasSize.width - 60, y: tip.y * extrasSize.height - 40, width: 180, height: 200)
        guard let plain = await extrasFrame(model.sourceURL, at: time).map(Bitmap.init) else { return check("original frame", false, "") }

        var style = CursorStyle(isVisible: true, smoothing: false, size: 1, clickRipple: false)
        func drawn(_ name: String, at seconds: Double = time) async -> Bitmap? {
            model.setCursorStyle(style)
            return await extrasExport(model, folder, name, at: seconds)
        }
        guard let normal = await drawn("cursor-1x.mp4"), let large = await { style.size = 3; return await drawn("cursor-3x.mp4") }() else {
            return check("cursor exports", false, "")
        }
        let normalShare = normal.changed(from: plain, in: around), largeShare = large.changed(from: plain, in: around)
        check("size slider scales the cursor", normalShare > 0.005 && largeShare > normalShare * 4,
              String(format: "%.4f of the box at 1x, %.4f at 3x", normalShare, largeShare))

        style.size = 1.5
        var looks: [CursorStyle.Shape: Bitmap] = [:]
        for shape in CursorStyle.Shape.allCases {
            style.shape = shape
            if let frame = await drawn("cursor-\(shape.rawValue).mp4") { looks[shape] = frame }
        }
        let shapes = CursorStyle.Shape.allCases
        var pairs: [String] = []
        var distinct = looks.count == shapes.count
        for (index, a) in shapes.enumerated() {
            for b in shapes.dropFirst(index + 1) {
                guard let first = looks[a], let second = looks[b] else { continue }
                let share = first.changed(from: second, in: around)
                pairs.append(String(format: "%@/%@ %.4f", a.rawValue, b.rawValue, share))
                // The scene's track logs no pointer shapes of its own, so the system style draws the arrow there. Two
                // exports of the same picture still differ by encoder noise, a few thousandths; real differences start near 0.08.
                let same = a == .recorded && b == .arrow
                if same ? share > 0.01 : share < 0.02 { distinct = false }
            }
        }
        check("each cursor style draws differently", distinct, pairs.joined(separator: ", ") + " (system and arrow match on a track with no shapes logged)")

        style.shape = .highlight
        style.color = CursorColor.swatches[1]
        if let red = await drawn("cursor-highlight-red.mp4") {
            let share = extrasShare(red, in: around) { $0.r - $0.g > 30 && $0.r > 150 }
            let plainShare = extrasShare(plain, in: around) { $0.r - $0.g > 30 && $0.r > 150 }
            check("highlight takes the chosen colour", share > 0.01 && plainShare < 0.002, String(format: "%.3f red in the box, %.3f in the original", share, plainShare))
        }

        let clickTime = Double(DebugRecording.sceneClick) * extrasSeconds
        let click = DebugRecording.sceneCursor(progress: DebugRecording.sceneClick, size: extrasSize)
        let ring = CGRect(x: click.x * extrasSize.width - 90, y: click.y * extrasSize.height - 90, width: 180, height: 180)
        style.shape = .recorded
        style.color = CursorColor.swatches[2]
        func isGreen(_ pixel: (r: Double, g: Double, b: Double)) -> Bool { pixel.g - pixel.r > 40 && pixel.g - pixel.b > 30 && pixel.g > 120 }
        style.clickRipple = false
        let rippleOff = await drawn("ripple-off.mp4", at: clickTime + 0.15)
        style.clickRipple = true
        let rippleOn = await drawn("ripple-green.mp4", at: clickTime + 0.15)
        if let rippleOff, let rippleOn {
            let on = extrasShare(rippleOn, in: ring, isGreen), off = extrasShare(rippleOff, in: ring, isGreen)
            check("click ripple takes the chosen colour", on > 0.01 && off < 0.002, String(format: "%.3f green around the click, %.3f with ripples off", on, off))
        }

        style.clickRipple = false
        style.color = nil
        let rest = 5.8
        let still = DebugRecording.sceneCursor(progress: CGFloat(rest / extrasSeconds), size: extrasSize)
        let restBox = CGRect(x: still.x * extrasSize.width - 30, y: still.y * extrasSize.height - 20, width: 100, height: 120)
        // Compared with an export that draws no cursor but still runs the frames through the renderer (a ripple, long
        // over by then, keeps it busy), so both went through the same pipeline and encoder.
        style.isVisible = false
        style.clickRipple = true
        guard let plainRest = await drawn("no-cursor.mp4", at: rest) else { return }
        style.isVisible = true
        style.clickRipple = false
        style.hidesWhenIdle = false
        let shownAtRest = await drawn("idle-off.mp4", at: rest)
        let opacityShown = model.motion?.cursorOpacity(at: rest) ?? -1
        style.hidesWhenIdle = true
        let hiddenAtRest = await drawn("idle-on.mp4", at: rest)
        let opacityHidden = model.motion?.cursorOpacity(at: rest) ?? -1, opacityMoving = model.motion?.cursorOpacity(at: 1) ?? -1
        if let shownAtRest, let hiddenAtRest {
            let shown = shownAtRest.changed(from: plainRest, in: restBox), hidden = hiddenAtRest.changed(from: plainRest, in: restBox)
            check("hide when idle fades a resting cursor", opacityHidden == 0 && opacityMoving == 1 && opacityShown == 1 && hidden < 0.002 && shown > 0.01,
                  String(format: "opacity %.2f resting, %.2f moving, %.2f with it off; %.4f of the box drawn hidden, %.4f shown", opacityHidden, opacityMoving, opacityShown, hidden, shown))
        }
    }

    // MARK: Motion blur

    private static func editorBlursMotion(_ video: URL, folder: URL) async {
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else { return check("editor opens for blur", false, "") }
        defer { editor.window?.close() }
        let model = editor.model
        model.shortSide = 0
        model.setKeystrokeLook(KeystrokeLook(isVisible: false))
        var camera = model.cameraLayout
        camera.isVisible = false
        model.setCameraLayout(camera)
        model.setCursorStyle(CursorStyle(isVisible: false, smoothing: false, size: 1, clickRipple: false))
        SettingsStore.shared.videoZoomDepth = 2
        model.setAutoZoom(true)
        guard let renderer = model.motion, !model.zooms.isEmpty else { return check("a zoom to blur", false, "\(model.zooms.count) zooms") }
        let step = 1.0 / 60
        func travel(_ time: Double) -> CGFloat {
            MotionBlur.cropTravel(from: renderer.zoom(at: time - step).cropRect, to: renderer.zoom(at: time + step).cropRect, outputSize: extrasSize)
        }
        let times = stride(from: 0.2, through: extrasSeconds - 0.2, by: 1.0 / 30).map { $0 }
        guard let moving = times.max(by: { travel($0) < travel($1) }), let still = times.first(where: { travel($0) == 0 }) else {
            return check("zoom moves somewhere", false, "")
        }
        info("blur sample times", String(format: "moving %.2fs (%.1f px a frame), still %.2fs", moving, travel(moving), still))
        model.setMotionBlur(MotionBlur(isOn: false, strength: 1))
        let sharp = (await extrasExport(model, folder, "blur-off.mp4", at: moving), await extrasFrame(folder.appendingPathComponent("blur-off.mp4"), at: still).map(Bitmap.init))
        model.setMotionBlur(MotionBlur(isOn: true, strength: 1))
        let blurred = (await extrasExport(model, folder, "blur-on.mp4", at: moving), await extrasFrame(folder.appendingPathComponent("blur-on.mp4"), at: still).map(Bitmap.init))
        guard let sharpMoving = sharp.0, let sharpStill = sharp.1, let blurMoving = blurred.0, let blurStill = blurred.1 else { return check("blur exports", false, "") }
        let movingDifference = extrasMeanDifference(sharpMoving, blurMoving), stillDifference = extrasMeanDifference(sharpStill, blurStill)
        let crisp = extrasSharpness(sharpMoving), soft = extrasSharpness(blurMoving)
        check("motion blur softens a zooming frame", movingDifference > 1 && soft < crisp * 0.95,
              String(format: "difference %.2f, edge strength %.2f blurred vs %.2f sharp", movingDifference, soft, crisp))
        check("control: a still frame isn't blurred", stillDifference < 0.6, String(format: "difference %.2f", stillDifference))
        model.setMotionBlur(MotionBlur(isOn: false, strength: 0.5))
    }

    // MARK: Layouts

    private static func editorReframes(_ video: URL, folder: URL) async {
        guard let editor = await VideoEditorWindowController.open(url: video, focus: false) else { return check("editor opens for layouts", false, "") }
        defer { editor.window?.close() }
        let model = editor.model
        model.shortSide = 0
        model.setAutoZoom(false)
        model.setKeystrokeLook(KeystrokeLook(isVisible: false))
        var camera = model.cameraLayout
        camera.isVisible = false
        model.setCameraLayout(camera)
        model.setCursorStyle(CursorStyle(isVisible: false, smoothing: false, size: 1, clickRipple: false))
        guard let plain = await extrasFrame(model.sourceURL, at: 1) else { return check("original frame", false, "") }

        // The crop keeps the recording's short side as the export's: 800 wide from a 1280x800 recording, as 1080x1920 from 1920x1080.
        let tall = CGSize(width: 800, height: 1422)
        model.setExportLayout(.vertical, fill: true)
        check("vertical crop keeps the recording's short side", model.fillsLayout && model.canvasSize == tall && model.exportLayout == .vertical && !model.backdrop.enabled,
              "\(model.canvasSize)")
        let centred = FillCrop.rect(content: extrasSize, ratio: 9.0 / 16.0, focus: CGPoint(x: 0.5, y: 0.5))
        if let frame = await extrasExport(model, folder, "vertical.mp4", at: 1) {
            let size = await videoSize(folder.appendingPathComponent("vertical.mp4"))
            let match = extrasMeanDifference(frame, extrasCropped(plain, crop: centred, size: tall))
            let offset = extrasMeanDifference(frame, extrasCropped(plain, crop: centred.offsetBy(dx: -300, dy: 0), size: tall))
            check("vertical export is the middle of the picture", size == tall && match < 8 && offset > max(15, match * 2.5),
                  String(format: "%@, difference %.1f from the centred crop, %.1f from one 300 px left", "\(size ?? .zero)", match, offset))
        }
        model.beginFillDrag()
        model.dragFill(by: CGSize(width: 150, height: 0), preview: CGSize(width: 450, height: 800))
        model.endFillDrag()
        let dragged = FillCrop.rect(content: extrasSize, ratio: 9.0 / 16.0, focus: model.fillFocus)
        if let frame = await extrasExport(model, folder, "vertical-dragged.mp4", at: 1) {
            let match = extrasMeanDifference(frame, extrasCropped(plain, crop: dragged, size: tall)), centre = extrasMeanDifference(frame, extrasCropped(plain, crop: centred, size: tall))
            check("dragging the picture reframes the crop", abs(dragged.minX - (centred.minX - 150)) < 1 && match < 8 && centre > max(4, match * 5),
                  String(format: "crop x %.0f (was %.0f), difference %.1f from it, %.1f from the centred crop", dragged.minX, centred.minX, match, centre))
        }
        model.format = .gif
        model.gifWidth = 0
        let gif = folder.appendingPathComponent("vertical.gif")
        if await model.debugExport(to: gif), let image = CGImageSourceCreateWithURL(gif as CFURL, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
            check("GIF takes the vertical crop", abs(Double(image.width) / Double(image.height) - 9.0 / 16.0) < 0.01, "\(image.width)x\(image.height)")
        } else {
            check("GIF takes the vertical crop", false, "no GIF")
        }
        model.format = .mp4

        // A crop to another shape keeps the bubble its recorded shape, in its corner and inside the picture.
        camera.isVisible = true
        model.setCameraLayout(camera)
        if let frame = await extrasExport(model, folder, "vertical-camera.mp4", at: 1) {
            let box = extrasBox(frame, extrasIsCamera)
            check("a vertical crop keeps the camera round", box.width > 40 && abs(box.width / max(box.height, 1) - 1) < 0.12
                    && box.minX > 0 && box.maxX < tall.width && box.maxY < tall.height && box.midX > tall.width / 2 && box.midY > tall.height / 2,
                  "camera box \(box.integral) in \(tall)")
        }
        camera.isVisible = false
        model.setCameraLayout(camera)

        model.setExportLayout(.square, fill: false)
        check("square fit frames the whole recording on a background", !model.fillsLayout && model.backdrop.enabled && model.backdrop.aspect == .square
                && abs(model.canvasSize.width - model.canvasSize.height) < 1, "\(model.canvasSize) aspect \(model.backdrop.aspect)")
        model.setExportLayout(.landscape, fill: false)
        check("landscape fit is 16:9", model.backdrop.aspect == .wide && abs(model.canvasSize.width / model.canvasSize.height - 16.0 / 9.0) < 0.01, "\(model.canvasSize)")
        model.setExportLayout(.square, fill: true)
        check("square crop is the short side square, without the fit's background", model.fillsLayout && model.canvasSize == CGSize(width: 800, height: 800)
                && !model.backdrop.enabled && model.backdrop.aspect == .auto,
              "\(model.canvasSize) aspect \(model.backdrop.aspect)")
        model.setExportLayout(.original, fill: false)
        check("original layout goes back to the recording's shape", !model.fillsLayout && model.backdrop.aspect == .auto && model.contentSize == extrasSize, "\(model.canvasSize)")
        var off = model.backdrop
        off.enabled = false
        model.backdrop = off
    }

    // MARK: Storage

    /// A recording delivered the way a real one is: saved once to the save folder, with History keeping the original
    /// and the edit data, and the editor finding them from the saved file.
    private static func storageKeepsOneFile(folder: URL) async {
        let settings = SettingsStore.shared
        let saves = folder.appendingPathComponent("Saves", isDirectory: true)
        try? FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        let previousFolder = settings.saveFolder
        settings.saveFolder = saves
        defer { settings.saveFolder = previousFolder }
        guard settings.historyLimit > 0 else { return info("storage", "skipped: History is off") }

        let video = RecordingController.recordingsDirectory.appendingPathComponent("Extras Storage \(UUID().uuidString.prefix(6)).mp4")
        let movie = folder.appendingPathComponent("storage-camera.mp4")
        do {
            try await DebugRecording.makeSyntheticVideo(seconds: 2, to: video, size: CGSize(width: 640, height: 400), scene: true, pointer: false)
        } catch {
            return check("storage recording", false, "\(error)")
        }
        guard await CameraRecorder.debugWriteTestPattern(seconds: 2.5, to: movie) else { return check("storage camera movie", false, "") }
        await MotionSidecar.attach(MotionSidecar.Extras(track: nil, keystrokes: nil, camera: (extrasCamera, movie)), to: video, drawing: nil, codec: .h264, frameRate: 30)
        let cacheSidecar = MotionSidecar.folder(for: video)
        check("recording arrives with its motion folder", FileManager.default.fileExists(atPath: cacheSidecar.appendingPathComponent("clean.mp4").path), cacheSidecar.lastPathComponent)

        var capture = Capture(kind: .video(video, gifURL: nil))
        guard let saved = try? OutputService.shared.save(capture) else { return check("saved to the save folder", false, "") }
        capture.fileURL = saved
        HistoryStore.shared.add(capture)
        let record = await waitFor(10) { HistoryStore.shared.records.first { $0.id == capture.id } }
        guard let record else { return check("History keeps the recording", false, "") }
        defer { HistoryStore.shared.delete([record]) }
        let historyFolder = MotionSidecar.folder(for: HistoryStore.shared.fileURL(for: record))
        let gone = await waitFor(5) { FileManager.default.fileExists(atPath: cacheSidecar.path) ? nil : true } ?? false
        let saveFolder = (try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? []
        check("save folder holds one file per recording", saveFolder == [saved.lastPathComponent], "\(saveFolder)")
        check("History holds the original and the edit data", ["clean.mp4", "camera.mp4", "camera.json"].allSatisfy {
            FileManager.default.fileExists(atPath: historyFolder.appendingPathComponent($0).path)
        }, historyFolder.lastPathComponent)
        check("the delivered recording's own copy goes", gone, cacheSidecar.path)
        let fromSaved = MotionSidecar.locate(for: saved), fromCard = MotionSidecar.locate(for: video)
        check("the saved file and the card find History's copy", fromSaved?.standardizedFileURL == historyFolder.standardizedFileURL
                && fromCard?.standardizedFileURL == historyFolder.standardizedFileURL,
              "saved \(fromSaved?.lastPathComponent ?? "nil"), card \(fromCard?.lastPathComponent ?? "nil")")

        let changed = folder.appendingPathComponent("changed.mp4")
        try? FileManager.default.copyItem(at: saved, to: changed)
        let stranger = MotionSidecar.locate(for: changed)
        if let handle = try? FileHandle(forWritingTo: saved) {
            handle.seekToEndOfFile()
            handle.write(Data(repeating: 0, count: 16))
            try? handle.close()
        }
        let edited = MotionSidecar.locate(for: saved)
        check("control: other files and a changed saved file find nothing", stranger == nil && edited == nil,
              "copy elsewhere \(stranger?.lastPathComponent ?? "nil"), changed \(edited?.lastPathComponent ?? "nil")")
        try? FileManager.default.removeItem(at: saved)
        try? FileManager.default.copyItem(at: HistoryStore.shared.fileURL(for: record), to: saved)

        guard let editor = await VideoEditorWindowController.open(url: saved, focus: false) else { return check("editor opens the saved file", false, "") }
        let model = editor.model
        check("editor on the saved file plays History's original", model.sourceURL.deletingLastPathComponent().standardizedFileURL == historyFolder.standardizedFileURL && model.hasCamera,
              "\(model.sourceURL.deletingLastPathComponent().lastPathComponent)/\(model.sourceURL.lastPathComponent)")
        let savedAs = folder.appendingPathComponent("Saved As.mp4")
        let before = MotionSidecar.locate(for: savedAs)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            model.export(.saveAs(savedAs)) {
                if !resumed { resumed = true; continuation.resume() }
            }
            Task {
                try? await Task.sleep(for: .seconds(10))
                if !resumed { resumed = true; continuation.resume() }
            }
        }
        await pause(0.3)
        let after = MotionSidecar.locate(for: savedAs)
        check("saving an unchanged recording elsewhere keeps it editable", before == nil && after?.standardizedFileURL == historyFolder.standardizedFileURL,
              "before \(before?.lastPathComponent ?? "nil"), after \(after?.lastPathComponent ?? "nil")")
        editor.window?.close()
        try? FileManager.default.removeItem(at: video)
    }

    // MARK: Older recordings

    private static func olderRecordingsStillOpen(folder: URL) async {
        let plain = folder.appendingPathComponent("Old Plain.mp4")
        try? await DebugRecording.makeSyntheticVideo(seconds: 1.5, to: plain, size: CGSize(width: 640, height: 400), scene: true)
        if let editor = await VideoEditorWindowController.open(url: plain, focus: false) {
            let model = editor.model
            check("a recording with no motion folder opens as it is", model.sourceURL == plain && !model.hasOverlays && model.cameraFrameAtPlayhead == nil, model.sourceURL.lastPathComponent)
            editor.window?.close()
        } else {
            check("a recording with no motion folder opens as it is", false, "")
        }

        // A folder written before keystrokes and cameras: a track, the original, and a drawn style with its old keys only.
        let old = folder.appendingPathComponent("Old Cursor.mp4")
        let oldFolder = MotionSidecar.folder(for: old)
        try? FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try? await DebugRecording.makeSyntheticVideo(seconds: 1.5, to: old, size: CGSize(width: 640, height: 400), scene: true)
        try? FileManager.default.copyItem(at: old, to: oldFolder.appendingPathComponent("clean.mp4"))
        let track = DebugRecording.sceneTrack(seconds: 1.5, size: CGSize(width: 640, height: 400))
        try? track.encoded().write(to: oldFolder.appendingPathComponent("track.json"))
        try? Data(#"{"isVisible":true,"smoothing":true,"size":1.5,"clickRipple":false}"#.utf8).write(to: oldFolder.appendingPathComponent("baked.json"))
        let contents = MotionSidecar.load(for: old)
        check("an older motion folder still loads", contents?.clean != nil && contents?.baked?.size == 1.5 && contents?.baked?.shape == .recorded
                && contents?.baked?.hidesWhenIdle == false && contents?.bakedOverlays == nil && contents?.keystrokes == nil,
              "\(String(describing: contents?.baked))")
        if let editor = await VideoEditorWindowController.open(url: old, focus: false) {
            let model = editor.model
            check("editor opens an older motion folder", model.sourceURL.lastPathComponent == "clean.mp4" && !model.hasOverlays && model.cursorStyle.size == 1.5,
                  "\(model.sourceURL.lastPathComponent) size \(model.cursorStyle.size)")
            editor.window?.close()
        }

        let keysFile = oldFolder.appendingPathComponent("keystrokes.json")
        try? Data("not a keystroke track".utf8).write(to: keysFile)
        let damaged = MotionSidecar.load(for: old)
        try? extrasKeystrokes.encoded().write(to: keysFile)
        let fixed = MotionSidecar.load(for: old)
        check("a damaged keystroke file opens the recording plain", damaged == nil && fixed?.keystrokes != nil,
              "damaged \(damaged == nil ? "ignored" : "loaded"), control with a good file \(fixed?.keystrokes == nil ? "ignored" : "loaded")")
    }

    // MARK: Pixels

    private static func extrasFrame(_ url: URL, at time: Double) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }

    private static func extrasExport(_ model: VideoEditorModel, _ folder: URL, _ name: String, at time: Double) async -> Bitmap? {
        let url = folder.appendingPathComponent(name)
        guard await model.debugExport(to: url) else {
            check("export \(name)", false, "")
            return nil
        }
        return await extrasFrame(url, at: time).map(Bitmap.init)
    }

    private static func extrasFileSize(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
    }

    /// Fractions of the recording from its top-left corner to pixels.
    private static func extrasPixels(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * extrasSize.width, y: rect.minY * extrasSize.height, width: rect.width * extrasSize.width, height: rect.height * extrasSize.height)
    }

    /// The middle third of the picture's top or bottom quarter, where centred keystrokes show.
    private static func extrasKeysBand(top: Bool) -> CGRect {
        CGRect(x: extrasSize.width * 0.3, y: top ? 0 : extrasSize.height * 0.75, width: extrasSize.width * 0.4, height: extrasSize.height * 0.25)
    }

    /// The camera test pattern's warm pink.
    private static func extrasIsCamera(_ colour: (r: Double, g: Double, b: Double)) -> Bool {
        colour.r > 170 && colour.g < 140 && colour.b < 150 && colour.r - colour.g > 80
    }

    private static func extrasShare(_ bitmap: Bitmap, in rect: CGRect, _ test: ((r: Double, g: Double, b: Double)) -> Bool) -> Double {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        guard area.width > 0, area.height > 0 else { return 0 }
        var count = 0
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) {
                let i = (y * bitmap.width + x) * 4
                if test((Double(bitmap.bytes[i]), Double(bitmap.bytes[i + 1]), Double(bitmap.bytes[i + 2]))) { count += 1 }
            }
        }
        return Double(count) / Double(area.width * area.height)
    }

    /// The pixel box, top-left origin, around every pixel that passes the test.
    private static func extrasBox(_ bitmap: Bitmap, _ test: ((r: Double, g: Double, b: Double)) -> Bool) -> CGRect {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                let i = (y * bitmap.width + x) * 4
                guard test((Double(bitmap.bytes[i]), Double(bitmap.bytes[i + 1]), Double(bitmap.bytes[i + 2]))) else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        return maxX < 0 ? .zero : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    private static func extrasMeanDifference(_ a: Bitmap, _ b: Bitmap) -> Double {
        guard a.width == b.width, a.height == b.height, !a.bytes.isEmpty else { return 999 }
        var total = 0
        for index in stride(from: 0, to: a.bytes.count, by: 4) {
            total += abs(Int(a.bytes[index]) - Int(b.bytes[index])) + abs(Int(a.bytes[index + 1]) - Int(b.bytes[index + 1])) + abs(Int(a.bytes[index + 2]) - Int(b.bytes[index + 2]))
        }
        return Double(total) / Double(a.bytes.count / 4 * 3)
    }

    /// Mean step between neighbouring pixels across each row: lower once a frame is blurred.
    private static func extrasSharpness(_ bitmap: Bitmap) -> Double {
        var total = 0, count = 0
        for y in stride(from: 0, to: bitmap.height, by: 2) {
            for x in 0..<(bitmap.width - 1) {
                let i = (y * bitmap.width + x) * 4
                total += abs(Int(bitmap.bytes[i]) - Int(bitmap.bytes[i + 4])) + abs(Int(bitmap.bytes[i + 1]) - Int(bitmap.bytes[i + 5]))
                count += 2
            }
        }
        return count > 0 ? Double(total) / Double(count) : 0
    }

    /// The part of image in crop (pixels from the top-left), scaled to size.
    private static func extrasCropped(_ image: CGImage, crop: CGRect, size: CGSize) -> Bitmap {
        let width = Int(size.width), height = Int(size.height)
        let scale = size.width / crop.width
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: -crop.minX * scale, y: -(CGFloat(image.height) - crop.maxY) * scale, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale))
        return Bitmap(context.makeImage()!)
    }
}

private extension CGRect {
    /// A square of side pixels' worth around the middle, in the same fractions of an 1280x800 picture.
    func centre(_ side: CGFloat) -> CGRect {
        CGRect(x: midX - side / 2 / 1280, y: midY - side / 2 / 800, width: side / 1280, height: side / 800)
    }
}
#endif
