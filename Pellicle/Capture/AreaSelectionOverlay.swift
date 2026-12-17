import AppKit

enum SelectionPurpose {
    case screenshot
    case window
    case text
    case recording
    case scrolling

    var hint: String {
        switch self {
        case .screenshot: "Drag to capture an area, or click a window. Hold Space to move, Esc to cancel."
        case .window: "Click a window to capture it. Esc to cancel."
        case .text: "Drag over the text you want to copy. Esc to cancel."
        case .recording: "Drag to record an area, click a window, or press Return to record the whole screen."
        case .scrolling: "Drag over the area that scrolls. Esc to cancel."
        }
    }

    var allowsWindowClick: Bool {
        switch self {
        case .screenshot, .window, .recording: true
        case .text, .scrolling: false
        }
    }

    var allowsDrag: Bool {
        self != .window
    }
}

struct AreaSelection {
    /// Global points, top-left origin of the main display (same space as Capture.sourceRect).
    var rect: CGRect
    var screen: NSScreen
    /// Set when the person clicked a window instead of dragging.
    var windowID: CGWindowID?
}

/// Full-screen selection overlay, one panel per display. Internal state is kept in AppKit
/// global coordinates and converted to global top-left coordinates on completion.
final class AreaSelectionOverlay {
    private static var current: AreaSelectionOverlay?

    static func select(purpose: SelectionPurpose) async -> AreaSelection? {
        guard current == nil else { return nil }
        let overlay = AreaSelectionOverlay(purpose: purpose)
        current = overlay
        let result = await withCheckedContinuation { overlay.begin($0) }
        current = nil
        return result
    }

    let purpose: SelectionPurpose
    private(set) var mouse: NSPoint = NSEvent.mouseLocation
    private(set) var selection: NSRect?
    private(set) var hoveredWindow: WindowPicker.Item?
    private(set) var snapshots: [CGDirectDisplayID: CGImage] = [:]
    private(set) var isDragging = false

    private var panels: [OverlayPanel] = []
    private var continuation: CheckedContinuation<AreaSelection?, Never>?
    private var windows: [WindowPicker.Item] = []
    private var anchor: NSPoint?
    private var downPoint: NSPoint?
    private var lastDragPoint: NSPoint?
    private var isSpaceDown = false
    private let settings = SettingsStore.shared

    private init(purpose: SelectionPurpose) {
        self.purpose = purpose
    }

    private func begin(_ continuation: CheckedContinuation<AreaSelection?, Never>) {
        self.continuation = continuation
        windows = purpose.allowsWindowClick ? WindowPicker.windowsOnScreen() : []
        panels = NSScreen.screens.map { OverlayPanel(screen: $0, overlay: self) }
        panels.forEach { $0.orderFrontRegardless() }
        panelUnderMouse()?.makeKey()
        NSCursor.crosshair.push()
        updateHover()
        redraw()

        guard purpose.allowsDrag else { return }
        let screens = NSScreen.screens
        Task {
            for screen in screens {
                guard self.continuation != nil else { return }
                if let image = try? await CaptureService.shared.snapshot(of: screen) {
                    snapshots[screen.displayID] = image
                    redraw()
                }
            }
        }
    }

    // MARK: Events from the panels

    func mouseMoved() {
        mouse = NSEvent.mouseLocation
        if !isDragging { updateHover() }
        redraw()
    }

    func mouseDown() {
        mouse = NSEvent.mouseLocation
        downPoint = mouse
        lastDragPoint = mouse
        guard purpose.allowsDrag else { return }
        anchor = mouse
        selection = nil
        isDragging = true
        redraw()
    }

    func mouseDragged() {
        let point = NSEvent.mouseLocation
        defer {
            mouse = point
            lastDragPoint = point
            redraw()
        }
        guard isDragging, let anchor, let downPoint else { return }
        if isSpaceDown, let selection, let last = lastDragPoint {
            let dx = point.x - last.x, dy = point.y - last.y
            self.selection = selection.offsetBy(dx: dx, dy: dy)
            self.anchor = NSPoint(x: anchor.x + dx, y: anchor.y + dy)
        } else if hypot(point.x - downPoint.x, point.y - downPoint.y) > 2 {
            selection = NSRect(
                x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                width: abs(point.x - anchor.x), height: abs(point.y - anchor.y)
            )
            hoveredWindow = nil
        }
    }

    func mouseUp() {
        mouse = NSEvent.mouseLocation
        isDragging = false
        defer { redraw() }
        if let selection, selection.width >= 2, selection.height >= 2 {
            if settings.confirmSelectionOnRelease { finish(area: selection) }
            return
        }
        selection = nil
        anchor = nil
        if purpose.allowsWindowClick, let window = WindowPicker.item(at: mouse, in: windows) {
            finish(window: window)
        }
    }

    func keyDown(_ event: NSEvent) {
        switch Int(event.keyCode) {
        case 53:
            finish(nil)
        case 36, 76:
            if let selection {
                finish(area: selection)
            } else if let hoveredWindow {
                finish(window: hoveredWindow)
            } else if purpose.allowsDrag {
                finish(area: Displays.screenUnderMouse().frame)
            }
        case 49:
            isSpaceDown = true
        case 123, 124, 125, 126:
            nudge(event)
        default:
            break
        }
    }

    func keyUp(_ event: NSEvent) {
        if event.keyCode == 49 { isSpaceDown = false }
    }

    // MARK: State

    private func nudge(_ event: NSEvent) {
        guard let selection else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch Int(event.keyCode) {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = -step
        default: dy = step
        }
        self.selection = selection.offsetBy(dx: dx, dy: dy)
        if let anchor { self.anchor = NSPoint(x: anchor.x + dx, y: anchor.y + dy) }
        redraw()
    }

    private func updateHover() {
        hoveredWindow = selection == nil ? WindowPicker.item(at: mouse, in: windows) : nil
    }

    private func redraw() {
        panels.forEach { $0.contentView?.needsDisplay = true }
    }

    private func panelUnderMouse() -> OverlayPanel? {
        panels.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? panels.first
    }

    private func finish(area: NSRect) {
        guard let screen = Displays.screen(mostlyContaining: area) else { return finish(nil) }
        let clipped = area.intersection(screen.frame)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return finish(nil) }
        finish(AreaSelection(rect: Displays.globalRect(fromAppKit: clipped), screen: screen))
    }

    private func finish(window: WindowPicker.Item) {
        let screen = Displays.screen(mostlyContaining: window.frame) ?? Displays.screenUnderMouse()
        finish(AreaSelection(rect: Displays.globalRect(fromAppKit: window.frame), screen: screen, windowID: window.id))
    }

    private func finish(_ result: AreaSelection?) {
        guard let continuation else { return }
        self.continuation = nil
        NSCursor.pop()
        panels.forEach { $0.orderOut(nil) }
        panels = []
        continuation.resume(returning: result)
    }
}

private final class OverlayPanel: NSPanel {
    init(screen: NSScreen, overlay: AreaSelectionOverlay) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
        contentView = OverlayView(screen: screen, overlay: overlay)
    }

    override var canBecomeKey: Bool { true }
}

private final class OverlayView: NSView {
    private let screen: NSScreen
    private unowned let overlay: AreaSelectionOverlay

    private let loupePixels = 11
    private let loupeCell: CGFloat = 10

    init(screen: NSScreen, overlay: AreaSelectionOverlay) {
        self.screen = screen
        self.overlay = overlay
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseMoved(with event: NSEvent) { overlay.mouseMoved() }
    override func mouseDown(with event: NSEvent) { overlay.mouseDown() }
    override func mouseDragged(with event: NSEvent) { overlay.mouseDragged() }
    override func mouseUp(with event: NSEvent) { overlay.mouseUp() }
    override func keyDown(with event: NSEvent) { overlay.keyDown(event) }
    override func keyUp(with event: NSEvent) { overlay.keyUp(event) }

    private func local(_ rect: NSRect) -> NSRect {
        rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0, alpha: 0.32).setFill()
        bounds.fill()

        let mouseHere = NSMouseInRect(overlay.mouse, screen.frame, false)
        if let selection = overlay.selection {
            let rect = local(selection)
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            border.stroke()
            if bounds.intersects(rect) { drawDimensions(for: rect, size: selection.size) }
        } else if let window = overlay.hoveredWindow {
            let rect = local(window.frame)
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            rect.fill(using: .sourceOver)
            NSColor.controlAccentColor.setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
            border.lineWidth = 2
            border.stroke()
        }

        guard mouseHere else { return }
        let point = NSPoint(x: overlay.mouse.x - screen.frame.minX, y: overlay.mouse.y - screen.frame.minY)
        if overlay.selection == nil && overlay.purpose.allowsDrag {
            drawCrosshair(at: point)
        }
        if overlay.purpose.allowsDrag {
            drawLoupe(at: point)
        }
        if overlay.selection == nil && !overlay.isDragging {
            drawHint()
        }
    }

    private func drawCrosshair(at point: NSPoint) {
        NSColor(white: 1, alpha: 0.35).setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: point.y.rounded() + 0.5))
        path.line(to: NSPoint(x: bounds.maxX, y: point.y.rounded() + 0.5))
        path.move(to: NSPoint(x: point.x.rounded() + 0.5, y: 0))
        path.line(to: NSPoint(x: point.x.rounded() + 0.5, y: bounds.maxY))
        path.lineWidth = 1
        path.stroke()
    }

    private func drawDimensions(for rect: NSRect, size: NSSize) {
        let text = "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
        let label = pill(text, font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold))
        var origin = NSPoint(x: rect.minX, y: rect.minY - label.size.height - 6)
        if origin.y < bounds.minY + 4 { origin.y = rect.minY + 6; origin.x = rect.minX + 6 }
        origin.x = min(max(origin.x, 4), bounds.maxX - label.size.width - 4)
        label.draw(at: origin)
    }

    private func drawHint() {
        let label = pill(overlay.purpose.hint, font: .systemFont(ofSize: 13, weight: .medium), padding: NSSize(width: 14, height: 8))
        label.draw(at: NSPoint(x: bounds.midX - label.size.width / 2, y: bounds.maxY - label.size.height - 64))
    }

    private func drawLoupe(at point: NSPoint) {
        guard let snapshot = overlay.snapshots[screen.displayID] else { return }
        let side = CGFloat(loupePixels) * loupeCell
        var origin = NSPoint(x: point.x + 24, y: point.y - 24 - side)
        if origin.x + side > bounds.maxX - 4 { origin.x = point.x - 24 - side }
        if origin.y < bounds.minY + 28 { origin.y = point.y + 24 }
        let loupe = NSRect(origin: origin, size: NSSize(width: side, height: side))

        let pixelScale = CGFloat(snapshot.width) / bounds.width
        let centerX = Int((point.x * pixelScale).rounded(.down))
        let centerY = Int(((bounds.height - point.y) * pixelScale).rounded(.down))
        let half = loupePixels / 2
        let wanted = CGRect(x: centerX - half, y: centerY - half, width: loupePixels, height: loupePixels)
        let available = wanted.intersection(CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height))

        NSGraphicsContext.saveGraphicsState()
        let shape = NSBezierPath(roundedRect: loupe, xRadius: 12, yRadius: 12)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.4)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        if !available.isNull, let crop = snapshot.cropping(to: available), let context = NSGraphicsContext.current?.cgContext {
            context.interpolationQuality = .none
            let destination = CGRect(
                x: loupe.minX + (available.minX - wanted.minX) * loupeCell,
                y: loupe.maxY - (available.maxY - wanted.minY) * loupeCell,
                width: available.width * loupeCell,
                height: available.height * loupeCell
            )
            context.draw(crop, in: destination)
        }
        let grid = NSBezierPath()
        for index in 1..<loupePixels {
            let offset = CGFloat(index) * loupeCell
            grid.move(to: NSPoint(x: loupe.minX + offset, y: loupe.minY))
            grid.line(to: NSPoint(x: loupe.minX + offset, y: loupe.maxY))
            grid.move(to: NSPoint(x: loupe.minX, y: loupe.minY + offset))
            grid.line(to: NSPoint(x: loupe.maxX, y: loupe.minY + offset))
        }
        NSColor(white: 1, alpha: 0.12).setStroke()
        grid.lineWidth = 0.5
        grid.stroke()
        let center = NSRect(x: loupe.minX + CGFloat(half) * loupeCell, y: loupe.minY + CGFloat(half) * loupeCell, width: loupeCell, height: loupeCell)
        NSColor.black.setStroke()
        NSBezierPath(rect: center.insetBy(dx: -0.5, dy: -0.5)).stroke()
        NSColor.white.setStroke()
        NSBezierPath(rect: center.insetBy(dx: 0.5, dy: 0.5)).stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor(white: 1, alpha: 0.9).setStroke()
        let outline = NSBezierPath(roundedRect: loupe.insetBy(dx: 0.75, dy: 0.75), xRadius: 11.5, yRadius: 11.5)
        outline.lineWidth = 1.5
        outline.stroke()

        let global = Displays.globalPoint(fromAppKit: overlay.mouse)
        let label = pill("\(Int(global.x)), \(Int(global.y))", font: .monospacedDigitSystemFont(ofSize: 10, weight: .medium))
        label.draw(at: NSPoint(x: loupe.midX - label.size.width / 2, y: loupe.minY - label.size.height - 4))
    }

    private func pill(_ text: String, font: NSFont, padding: NSSize = NSSize(width: 8, height: 4)) -> PillLabel {
        PillLabel(text: text, font: font, padding: padding)
    }
}

private struct PillLabel {
    let text: NSAttributedString
    let padding: NSSize
    let size: NSSize

    init(text: String, font: NSFont, padding: NSSize) {
        self.text = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        self.padding = padding
        let textSize = self.text.size()
        size = NSSize(width: ceil(textSize.width) + padding.width * 2, height: ceil(textSize.height) + padding.height * 2)
    }

    func draw(at origin: NSPoint) {
        let rect = NSRect(origin: origin, size: size)
        NSColor(white: 0.08, alpha: 0.78).setFill()
        NSBezierPath(roundedRect: rect, xRadius: size.height / 2, yRadius: size.height / 2).fill()
        text.draw(at: NSPoint(x: rect.minX + padding.width, y: rect.minY + padding.height))
    }
}
