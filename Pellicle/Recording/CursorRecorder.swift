import AppKit
import CoreMedia
import MotionTrack

/// Logs where the pointer is on every frame, which cursor is showing and where it clicks, while a recording runs.
/// It polls NSEvent.mouseLocation and watches mouse-down events with a global monitor; neither needs Input
/// Monitoring or Accessibility access, which only gate key events.
final class CursorRecorder {
    /// Shapes are read a few times a second; the cursor changes far less often than it moves.
    private static let shapeInterval = 0.1

    /// The recorded area in AppKit screen points.
    let area: CGRect
    private let interval: TimeInterval
    private var log = CursorLog()
    private var timer: Timer?
    private var monitors: [Any] = []
    private var shape = -1
    private var lastShapeRead = -Double.infinity
    private var shapeKeys: [Int: Int] = [:]
    /// Where the pointer is, in AppKit screen points; tests swap in a scripted path.
    var location: () -> NSPoint = { NSEvent.mouseLocation }
    /// Reads the cursor showing now; tests swap it out.
    var currentShape: () -> NSCursor? = { NSCursor.currentSystem }

    init(globalArea: CGRect, fps: Int) {
        area = Displays.appKitRect(fromGlobal: globalArea)
        interval = 1 / Double(max(fps, 1))
    }

    static func now() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = interval / 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                #if DEBUG
                // A scripted pointer would place a real click made elsewhere at the scripted spot.
                if self?.debugIgnoresEvents == true { return }
                #endif
                self?.click()
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: handler) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            handler(event)
            return event
        }) {
            monitors.append(local)
        }
        sample()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// Drops what's logged so far, for a recording that starts over.
    func reset() {
        log.reset()
    }

    #if DEBUG
    var debugMonitorCount: Int { monitors.count }
    var debugIgnoresEvents = false
    #endif

    var sampleCount: Int { log.sampleCount }
    var clickCount: Int { log.clickCount }

    /// Places the log on the recording's timeline: `timeline` maps a host time to recording seconds, or nil.
    func track(cursorShown: Bool, timeline: (Double) -> Double?) -> CursorTrack {
        log.track(areaWidth: area.width, areaHeight: area.height, cursorShown: cursorShown, timeline: timeline)
    }

    func click(at point: NSPoint? = nil, hostTime: Double = CursorRecorder.now()) {
        let normalized = normalize(point ?? location())
        log.click(hostTime: hostTime, x: normalized.x, y: normalized.y)
    }

    func sample(at hostTime: Double = CursorRecorder.now()) {
        if hostTime - lastShapeRead >= Self.shapeInterval {
            lastShapeRead = hostTime
            shape = readShape()
        }
        let normalized = normalize(location())
        log.add(hostTime: hostTime, x: normalized.x, y: normalized.y, shape: shape)
    }

    private func normalize(_ point: NSPoint) -> (x: Double, y: Double) {
        (Double((point.x - area.minX) / max(area.width, 1)), Double((area.maxY - point.y) / max(area.height, 1)))
    }

    /// The index of the cursor showing now, adding its picture the first time it appears.
    private func readShape() -> Int {
        guard let cursor = currentShape() else { return -1 }
        let image = cursor.image
        guard let tiff = image.tiffRepresentation else { return -1 }
        var hasher = Hasher()
        hasher.combine(tiff)
        hasher.combine(cursor.hotSpot.x)
        hasher.combine(cursor.hotSpot.y)
        let key = hasher.finalize()
        if let index = shapeKeys[key] { return index }
        var rect = NSRect(origin: .zero, size: image.size)
        guard let picture = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: 2))]),
              let png = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { return -1 }
        let index = log.index(of: CursorShape(
            png: png, width: image.size.width, height: image.size.height, hotX: cursor.hotSpot.x, hotY: cursor.hotSpot.y
        ))
        shapeKeys[key] = index
        return index
    }
}
