import AppKit
import Imaging
import Utilities

enum SelectionPurpose {
    case screenshot
    case window
    case fullscreen
    case text
    case recording
    case scrolling
    case selfTimer

    var hint: String {
        switch self {
        case .screenshot: "Drag to capture an area, or click a window"
        case .window: "Click a window to capture it"
        case .fullscreen: "Click to capture this display"
        case .text: "Drag over the text to copy"
        case .recording: "Drag to record an area, or click a window"
        case .scrolling: "Drag over the area that scrolls"
        case .selfTimer: "Drag to time an area, or click a window"
        }
    }

    /// Keys shown beside the instruction before anything is drawn.
    var keyHints: [(key: String, label: String)] {
        let wholeScreen = self == .recording ? [(key: "↩", label: "Whole screen")] : []
        return wholeScreen + [("Esc", "Cancel")]
    }

    /// Keys shown in place of the instruction while an area is being drawn.
    var dragKeyHints: [(key: String, label: String)] {
        allowsDrag ? [("⇧", "Square"), ("⌥", "From center"), ("Space", "Move")] : []
    }

    var confirmTitle: String {
        switch self {
        case .screenshot, .window, .fullscreen: "Capture"
        case .text: "Copy Text"
        case .recording: "Record"
        case .scrolling: "Start"
        case .selfTimer: "Start Timer"
        }
    }

    var allowsWindowClick: Bool {
        switch self {
        case .screenshot, .window, .recording, .selfTimer: true
        case .fullscreen, .text, .scrolling: false
        }
    }

    var allowsDrag: Bool {
        self != .window && self != .fullscreen
    }

    /// Recording and scrolling need the live screen; stills can be cut from the frame taken when the overlay opened.
    /// The self-timer captures once it runs out, so it never freezes.
    var canFreeze: Bool {
        self == .screenshot || self == .text || self == .fullscreen
    }

    /// Holding Control as the capture is confirmed copies it instead of running the after-capture actions.
    var copiesWithControl: Bool {
        switch self {
        case .screenshot, .window, .fullscreen, .selfTimer: true
        case .text, .recording, .scrolling: false
        }
    }
}

extension CaptureMode {
    var title: String {
        switch self {
        case .area: "Area"
        case .window: "Window"
        case .fullscreen: "Full Screen"
        case .scrolling: "Scrolling"
        case .text: "Text"
        case .video: "Record Video"
        case .gif: "Record GIF"
        }
    }

    var purpose: SelectionPurpose {
        switch self {
        case .area: .screenshot
        case .window: .window
        case .fullscreen: .fullscreen
        case .scrolling: .scrolling
        case .text: .text
        case .video, .gif: .recording
        }
    }

    var confirmTitle: String {
        self == .gif ? "Record GIF" : purpose.confirmTitle
    }
}

struct AreaSelection {
    /// Global points, top-left origin of the main display (same space as Capture.sourceRect).
    var rect: CGRect
    var screen: NSScreen
    /// Set when the person clicked a window instead of dragging.
    var windowID: CGWindowID?
    /// The area cut from the frozen frame, when the screen was frozen while selecting.
    var frozenCapture: Capture?
    /// Control was held as the capture was confirmed: copy it instead of the usual after-capture actions.
    var copy = false
    /// The mode picked in All-In-One.
    var mode: CaptureMode?
    /// Seconds of self-timer picked in All-In-One; 0 captures straight away.
    var timer = 0
}

enum SelectionPhase {
    case idle
    case drawing
    case adjusting
    case moving
    case resizing
}

/// Full-screen selection overlay, one panel per display. State is kept in AppKit global coordinates
/// and converted to global top-left coordinates on completion.
final class AreaSelectionOverlay {
    private static var current: AreaSelectionOverlay?

    /// Takes the frozen frame before anything else, so open menus and hover states are still on screen,
    /// then activates Pellicle for the overlay when `activating` and hands focus back afterwards. Both focus
    /// changes happen while the overlay covers the screen: the app that loses focus redraws its windows as
    /// inactive, and seen around a frozen frame that still shows them active, the screen would jump.
    static func select(purpose: SelectionPurpose, activating: Bool) async -> AreaSelection? {
        guard current == nil else { return nil }
        return await run(AreaSelectionOverlay(purpose: purpose), activating: activating)
    }

    /// The overlay with the mode picker, opening in the last mode used and on `area` (global points), or the last area.
    static func selectAllInOne(activating: Bool, area start: CGRect? = nil) async -> AreaSelection? {
        guard current == nil else { return nil }
        let settings = SettingsStore.shared
        let overlay = AreaSelectionOverlay(mode: settings.allInOneMode, timer: settings.allInOneTimer)
        if let last = (start ?? settings.lastArea).map(Displays.appKitRect(fromGlobal:)), let screen = Displays.screen(mostlyContaining: last) {
            let area = SelectionGeometry.snapped(last.intersection(screen.frame))
            if area.width >= 2, area.height >= 2 {
                if overlay.mode.usesArea { overlay.selection = area } else { overlay.stashedSelection = area }
            }
        }
        return await run(overlay, activating: activating)
    }

    private static func run(_ overlay: AreaSelectionOverlay, activating: Bool) async -> AreaSelection? {
        current = overlay
        let freezes = overlay.isAllInOne || overlay.purpose.canFreeze
        if freezes && SettingsStore.shared.freezeScreen && Permissions.hasScreenRecording {
            overlay.snapshots = await CaptureService.shared.snapshots(of: NSScreen.screens)
            overlay.hasFrozenFrame = !overlay.snapshots.isEmpty
        }
        let previous = activating ? NSWorkspace.shared.frontmostApplication : nil
        let result = await withCheckedContinuation { continuation in
            overlay.begin(continuation)
            if activating {
                CATransaction.flush()
                NSApp.activate()
            }
        }
        if let previous, previous != NSRunningApplication.current {
            await handBackFocus(to: previous)
        }
        overlay.close()
        current = nil
        return result
    }

    /// Gives focus back and waits, briefly, for that app to be in front and to have redrawn its windows as active,
    /// so the overlay lifts off a screen that looks like the frame it was showing.
    private static func handBackFocus(to app: NSRunningApplication) async {
        app.activate(options: [])
        let deadline = Date().addingTimeInterval(0.3)
        while NSWorkspace.shared.frontmostApplication != app, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(8))
        }
        try? await Task.sleep(for: .milliseconds(34))
    }

    private enum Drag {
        case drawing(anchor: NSPoint)
        case moving(start: NSPoint, from: NSRect)
        case resizing(ResizeHandle, from: NSRect)
    }

    private(set) var purpose: SelectionPurpose
    let isAllInOne: Bool
    private(set) var mode: CaptureMode
    /// Self-timer seconds picked in All-In-One; 0 is off.
    private(set) var timer: Int
    private(set) var mouse: NSPoint = NSEvent.mouseLocation
    private(set) var selection: NSRect?
    private(set) var hoveredWindow: WindowPicker.Item?
    private(set) var snapshots: [CGDirectDisplayID: CGImage] = [:]
    /// The display the All-In-One mode picker sits on.
    private(set) var homeScreen: NSScreen?
    private var hasFrozenFrame = false
    /// Keeps the area while a window or fullscreen mode is picked, to bring it back on the way out.
    private var stashedSelection: NSRect?
    private(set) var aspect: AspectRatio?
    private(set) var isEditingSize = false
    private(set) var copiedColor: String?
    private(set) var isPresentation = false

    private var panels: [OverlayPanel] = []
    private var continuation: CheckedContinuation<AreaSelection?, Never>?
    private var windows: [WindowPicker.Item] = []
    private var drag: Drag?
    private var downPoint: NSPoint?
    private var lastPoint: NSPoint?
    private var selectionBeforeDrag: NSRect?
    private var bounds: NSRect = .zero
    private var modifiers: NSEvent.ModifierFlags = []
    private var isSpaceDown = false
    private var copiedTask: Task<Void, Never>?
    private let settings = SettingsStore.shared

    static let handleRadius: CGFloat = 7

    private init(purpose: SelectionPurpose) {
        self.purpose = purpose
        isAllInOne = false
        mode = .area
        timer = 0
    }

    private init(mode: CaptureMode, timer: Int) {
        purpose = mode.purpose
        isAllInOne = true
        self.mode = mode
        self.timer = timer
    }

    /// Showing the frame taken when the overlay opened; modes that need the live screen show it instead.
    var isFrozen: Bool {
        hasFrozenFrame && (purpose.canFreeze || isPresentation)
    }

    /// Control turns the confirm button into Copy for still captures.
    var controlCopies: Bool {
        purpose.copiesWithControl && modifiers.contains(.control)
    }

    var confirmTitle: String {
        let title = controlCopies ? "Copy" : isAllInOne ? mode.confirmTitle : purpose.confirmTitle
        return isAllInOne && timer > 0 && mode.supportsTimer ? "\(title) in \(timer)s" : title
    }

    var phase: SelectionPhase {
        switch drag {
        case .drawing: .drawing
        case .moving: .moving
        case .resizing: .resizing
        case nil: selection == nil ? .idle : .adjusting
        }
    }

    private func begin(_ continuation: CheckedContinuation<AreaSelection?, Never>) {
        self.continuation = continuation
        windows = purpose.allowsWindowClick || isAllInOne ? WindowPicker.windowsOnScreen() : []
        homeScreen = isAllInOne ? Displays.screenUnderMouse() : nil
        updateHover()
        panels = NSScreen.screens.map { OverlayPanel(screen: $0, overlay: self) }
        update()
        panels.forEach {
            $0.orderFrontRegardless()
            $0.overlayView.fadeIn()
        }
        panelUnderMouse()?.makeKey()
        if managesCursor { NSCursor.crosshair.push() }

        guard purpose.allowsDrag, snapshots.isEmpty, Permissions.hasScreenRecording else { return }
        Task {
            let images = await CaptureService.shared.snapshots(of: NSScreen.screens)
            guard self.continuation != nil else { return }
            snapshots = images
            update()
        }
    }

    // MARK: Events from the panels

    func mouseMoved(_ event: NSEvent) {
        guard !isPresentation else { return }
        mouse = location(of: event)
        modifiers = event.modifierFlags
        if drag == nil && selection == nil { updateHover() }
        update()
    }

    func mouseDown(_ event: NSEvent) {
        guard !isPresentation else { return }
        let point = location(of: event)
        mouse = point
        modifiers = event.modifierFlags
        downPoint = point
        lastPoint = point
        selectionBeforeDrag = selection
        defer { update() }

        if let selection {
            bounds = frame(for: selection)
            if event.clickCount >= 2, selection.contains(point) { return confirm() }
            if let handle = SelectionGeometry.handle(at: point, in: selection, radius: Self.handleRadius) {
                drag = .resizing(handle, from: selection)
                return
            }
            if selection.contains(point) {
                drag = .moving(start: point, from: selection)
                return
            }
        }
        guard purpose.allowsDrag else { return }
        bounds = screen(containing: point).frame
        drag = .drawing(anchor: NSPoint(x: point.x.rounded(), y: point.y.rounded()))
        selection = nil
    }

    func mouseDragged(_ event: NSEvent) {
        guard !isPresentation else { return }
        let point = location(of: event)
        modifiers = event.modifierFlags
        defer {
            mouse = point
            lastPoint = point
            update()
        }
        if isSpaceDown, phase != .moving, let last = lastPoint {
            translateDrag(by: CGVector(dx: point.x - last.x, dy: point.y - last.y))
        } else {
            mouse = point
            applyDrag()
        }
    }

    func mouseUp(_ event: NSEvent) {
        guard !isPresentation else { return }
        mouse = location(of: event)
        let finished = drag
        drag = nil
        defer {
            updateHover()
            update()
        }
        switch finished {
        case .drawing:
            if let selection, selection.width >= 2, selection.height >= 2 {
                if settings.confirmSelectionOnRelease { confirm() }
                return
            }
            selection = selectionBeforeDrag
            if selection == nil { clickWindow() }
        case .moving, .resizing:
            break
        case nil:
            if selection == nil { clickWindow() }
        }
    }

    func flagsChanged(_ event: NSEvent) {
        guard !isPresentation else { return }
        modifiers = event.modifierFlags
        if drag != nil { applyDrag() }
        update()
    }

    func keyDown(_ event: NSEvent) {
        guard !isPresentation else { return }
        modifiers = event.modifierFlags
        switch Int(event.keyCode) {
        case 53:
            finish(nil)
        case 36, 76:
            confirm()
        case 49:
            isSpaceDown = true
        case 123, 124, 125, 126:
            arrow(event)
        default:
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let character = event.charactersIgnoringModifiers?.lowercased().first else { return }
            if character == "c" {
                copyColor()
            } else if isAllInOne, let mode = CaptureMode(key: character) {
                setMode(mode)
            }
        }
    }

    func keyUp(_ event: NSEvent) {
        if event.keyCode == 49 { isSpaceDown = false }
    }

    /// Where an event happened in global AppKit points; events handed straight to a view carry their own location.
    private func location(of event: NSEvent) -> NSPoint {
        event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
    }

    // MARK: Controls

    func confirm() {
        if let selection {
            finish(area: selection)
        } else if let hoveredWindow {
            finish(window: hoveredWindow)
        } else if purpose.allowsDrag || purpose == .fullscreen {
            finish(area: screen(containing: mouse).frame)
        }
    }

    /// Switches the All-In-One mode. Window and fullscreen set the area aside; the area modes bring it back.
    func setMode(_ new: CaptureMode) {
        guard isAllInOne, new != mode, drag == nil else { return }
        if mode.usesArea, !new.usesArea {
            stashedSelection = selection
            selection = nil
            isEditingSize = false
        } else if !mode.usesArea, new.usesArea, selection == nil {
            selection = stashedSelection
        }
        mode = new
        purpose = new.purpose
        updateHover()
        update()
    }

    func cycleTimer() {
        guard isAllInOne, mode.supportsTimer else { return }
        timer = SelfTimer.next(after: timer)
        update()
    }

    func cancel() {
        finish(nil)
    }

    func setAspect(_ ratio: AspectRatio?) {
        aspect = ratio
        if let ratio, let selection {
            let reshaped = SelectionGeometry.reshaped(selection, aspect: ratio.value(matching: selection.size), within: frame(for: selection))
            self.selection = SelectionGeometry.snapped(reshaped)
            update(animated: true)
        } else {
            update()
        }
    }

    func beginSizeEditing() {
        guard selection != nil, drag == nil else { return }
        isEditingSize = true
        update()
    }

    /// Applies a typed size, keeping the top-left corner. With a ratio locked, the side that changed leads.
    func commitSize(width: Int?, height: Int?) {
        isEditingSize = false
        guard let selection else { return update() }
        var size = CGSize(width: CGFloat(width ?? Int(selection.width)), height: CGFloat(height ?? Int(selection.height)))
        if let aspect {
            let ratio = aspect.value(matching: selection.size)
            if size.width != selection.width {
                size.height = (size.width / ratio).rounded()
            } else if size.height != selection.height {
                size.width = (size.height * ratio).rounded()
            }
        }
        self.selection = SelectionGeometry.sized(selection, to: size, within: frame(for: selection))
        update(animated: true)
    }

    func endSizeEditing() {
        isEditingSize = false
        update()
    }

    /// The sRGB colour of the pixel under `point`, read from the frame the loupe magnifies.
    func color(at point: NSPoint) -> SampledColor? {
        let screen = screen(containing: point)
        guard let snapshot = snapshots[screen.displayID] else { return nil }
        let scale = CGFloat(snapshot.width) / screen.frame.width
        let x = Int(((point.x - screen.frame.minX) * scale).rounded(.down))
        let y = Int(((screen.frame.maxY - point.y) * scale).rounded(.down))
        return PixelSampler.color(in: snapshot, x: min(x, snapshot.width - 1), y: min(y, snapshot.height - 1))
    }

    /// Quiet debug runs share the Mac with someone working, so they leave the pointer alone.
    var managesCursor: Bool { !isPresentation && !QuietMode.isOn }

    var showsLoupe: Bool {
        purpose.allowsDrag && !isEditingSize && [.idle, .drawing, .resizing].contains(phase)
    }

    func cursor(at point: NSPoint) -> NSCursor {
        switch drag {
        case .moving: return .closedHand
        case .resizing(let handle, _): return Self.cursor(for: handle)
        case .drawing: return .crosshair
        case nil: break
        }
        guard let selection else { return .crosshair }
        if let handle = SelectionGeometry.handle(at: point, in: selection, radius: Self.handleRadius) {
            return Self.cursor(for: handle)
        }
        return selection.contains(point) ? .openHand : .crosshair
    }

    // MARK: State

    private func applyDrag() {
        guard let drag else { return }
        let point = mouse
        let shift = modifiers.contains(.shift), option = modifiers.contains(.option)
        switch drag {
        case .drawing(let anchor):
            guard let downPoint, selection != nil || hypot(point.x - downPoint.x, point.y - downPoint.y) > 2 else { return }
            let span = CGSize(width: abs(point.x - anchor.x), height: abs(point.y - anchor.y))
            let ratio = aspect.map { $0.value(matching: span) } ?? (shift ? 1 : nil)
            let rect = SelectionGeometry.drawn(from: anchor, to: point, aspect: ratio, fromCenter: option, within: bounds)
            selection = SelectionGeometry.snapped(rect)
            hoveredWindow = nil
        case .moving(let start, let from):
            var delta = CGVector(dx: (point.x - start.x).rounded(), dy: (point.y - start.y).rounded())
            if shift { delta = SelectionGeometry.axisLocked(delta) }
            selection = SelectionGeometry.moved(from, by: delta, within: bounds)
        case .resizing(let handle, let from):
            let ratio = aspect?.value(matching: from.size) ?? (shift && from.height > 0 ? from.width / from.height : nil)
            let rect = SelectionGeometry.resized(from, handle: handle, to: point, aspect: ratio, fromCenter: option, within: bounds)
            selection = SelectionGeometry.snapped(rect)
        }
    }

    /// Space held mid-drag moves the selection instead of reshaping it; the drag carries on from there.
    private func translateDrag(by delta: CGVector) {
        guard let drag, let current = selection else {
            mouse = mouse.offsetBy(delta)
            return
        }
        let moved = SelectionGeometry.moved(current, by: CGVector(dx: delta.dx.rounded(), dy: delta.dy.rounded()), within: bounds)
        let applied = CGVector(dx: moved.minX - current.minX, dy: moved.minY - current.minY)
        selection = moved
        switch drag {
        case .drawing(let anchor):
            self.drag = .drawing(anchor: anchor.offsetBy(applied))
        case .resizing(let handle, let from):
            self.drag = .resizing(handle, from: from.offsetBy(dx: applied.dx, dy: applied.dy))
        case .moving:
            break
        }
    }

    private func arrow(_ event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch Int(event.keyCode) {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = -step
        default: dy = step
        }
        guard drag == nil else { return }
        guard let selection else {
            if managesCursor { moveCursor(dx: dx, dy: dy) }
            return
        }
        let frame = frame(for: selection)
        if event.modifierFlags.contains(.option) {
            var size = CGSize(width: selection.width + dx, height: selection.height - dy)
            if let aspect {
                let ratio = aspect.value(matching: selection.size)
                if dx != 0 { size.height = size.width / ratio } else { size.width = size.height * ratio }
            }
            self.selection = SelectionGeometry.sized(selection, to: size, within: frame)
        } else {
            self.selection = SelectionGeometry.moved(selection, by: CGVector(dx: dx, dy: dy), within: frame)
        }
        update()
    }

    /// Before anything is selected the arrows walk the pointer a point at a time, for a pixel-exact start.
    private func moveCursor(dx: CGFloat, dy: CGFloat) {
        let target = NSPoint(x: mouse.x + dx, y: mouse.y + dy)
        guard NSScreen.screens.contains(where: { NSMouseInRect(target, $0.frame, false) }) else { return }
        CGWarpMouseCursorPosition(Displays.globalPoint(fromAppKit: target))
        CGAssociateMouseAndMouseCursorPosition(1)
        mouse = target
        updateHover()
        update()
    }

    private func copyColor() {
        guard showsLoupe, let hex = color(at: mouse)?.hex else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        copiedColor = hex
        update()
        copiedTask?.cancel()
        copiedTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            copiedColor = nil
            update()
        }
    }

    private func clickWindow() {
        if purpose == .fullscreen {
            finish(area: screen(containing: mouse).frame)
        } else if purpose.allowsWindowClick, let window = WindowPicker.item(at: mouse, in: windows) {
            finish(window: window)
        }
    }

    private func updateHover() {
        hoveredWindow = purpose.allowsWindowClick && selection == nil && drag == nil ? WindowPicker.item(at: mouse, in: windows) : nil
    }

    private func update(animated: Bool = false) {
        panels.forEach { $0.overlayView.refresh(animated: animated) }
    }

    private func panelUnderMouse() -> OverlayPanel? {
        panels.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? panels.first
    }

    private func screen(containing point: NSPoint) -> NSScreen {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? Displays.screenUnderMouse()
    }

    private func frame(for rect: NSRect) -> NSRect {
        (Displays.screen(mostlyContaining: rect) ?? screen(containing: mouse)).frame
    }

    private static func cursor(for handle: ResizeHandle) -> NSCursor {
        let position: NSCursor.FrameResizePosition = switch (handle.x, handle.y) {
        case (.min, .min): .bottomLeft
        case (.max, .min): .bottomRight
        case (.min, .max): .topLeft
        case (.max, .max): .topRight
        case (.min, nil): .left
        case (.max, nil): .right
        case (nil, .min): .bottom
        default: .top
        }
        return .frameResize(position: position, directions: .all)
    }

    private func finish(area: NSRect) {
        guard let screen = Displays.screen(mostlyContaining: area) else { return finish(nil) }
        let clipped = area.intersection(screen.frame)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return finish(nil) }
        let rect = Displays.globalRect(fromAppKit: clipped)
        var frozen: Capture?
        if isFrozen, let snapshot = snapshots[screen.displayID] {
            frozen = CaptureService.shared.capture(rect, from: snapshot, of: screen)
        }
        finish(AreaSelection(rect: rect, screen: screen, frozenCapture: frozen))
    }

    private func finish(window: WindowPicker.Item) {
        let screen = Displays.screen(mostlyContaining: window.frame) ?? Displays.screenUnderMouse()
        finish(AreaSelection(rect: Displays.globalRect(fromAppKit: window.frame), screen: screen, windowID: window.id))
    }

    private func finish(_ result: AreaSelection?) {
        guard let continuation, !isPresentation else { return }
        self.continuation = nil
        var result = result
        result?.copy = controlCopies
        if isAllInOne {
            result?.mode = mode
            result?.timer = mode.supportsTimer ? timer : 0
            let settings = SettingsStore.shared
            settings.allInOneMode = mode
            settings.allInOneTimer = timer
        }
        copiedTask?.cancel()
        if managesCursor { NSCursor.pop() }
        panels.forEach { $0.ignoresMouseEvents = true }
        continuation.resume(returning: result)
    }

    /// Takes the panels down once focus is back where it was.
    private func close() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }
}

private extension NSPoint {
    func offsetBy(_ delta: CGVector) -> NSPoint {
        NSPoint(x: x + delta.dx, y: y + delta.dy)
    }
}

#if DEBUG
extension AreaSelectionOverlay {
    static var active: AreaSelectionOverlay? { current }

    struct DebugScene {
        var purpose: SelectionPurpose = .screenshot
        var background: CGImage
        var phase = "idle"
        /// Global top-left points, like every pellicle:// rect.
        var selection: CGRect?
        var mouse = CGPoint(x: 400, y: 300)
        var aspect: AspectRatio?
        var window: CGRect?
        var windowApp: NSRunningApplication?
        var copied = false
        /// Seconds after which a drawing scene lets go of the mouse, to watch the bar open.
        var releaseAfter: Double?
        /// Opens the All-In-One picker in this mode.
        var mode: CaptureMode?
        var timer = 0
        var control = false
    }

    /// Shows the overlay on the main display in a fixed state over `background`, for screenshots. It takes no input.
    static func present(_ scene: DebugScene) {
        guard let screen = NSScreen.screens.first else { return }
        let overlay = scene.mode.map { AreaSelectionOverlay(mode: $0, timer: scene.timer) } ?? AreaSelectionOverlay(purpose: scene.purpose)
        current = overlay
        overlay.isPresentation = true
        overlay.homeScreen = overlay.isAllInOne ? screen : nil
        overlay.snapshots[screen.displayID] = fill(scene.background, screen: screen)
        overlay.hasFrozenFrame = true
        if scene.control { overlay.modifiers = .control }
        overlay.bounds = screen.frame
        overlay.mouse = NSPoint(x: scene.mouse.x, y: Displays.mainHeight - scene.mouse.y)
        overlay.aspect = scene.aspect
        let selection = scene.selection.map(Displays.appKitRect(fromGlobal:))
        overlay.selection = selection
        if let window = scene.window {
            let app = scene.windowApp
            overlay.hoveredWindow = WindowPicker.Item(
                id: 0, frame: Displays.appKitRect(fromGlobal: window),
                owner: app?.localizedName ?? "Window", pid: app?.processIdentifier ?? 0
            )
        }
        if let selection {
            switch scene.phase {
            case "drawing": overlay.drag = .drawing(anchor: NSPoint(x: selection.minX, y: selection.maxY))
            case "moving": overlay.drag = .moving(start: overlay.mouse, from: selection)
            case "resizing": overlay.drag = .resizing(ResizeHandle(x: .max, y: .min), from: selection)
            case "edit": overlay.isEditingSize = true
            default: break
            }
        }
        if scene.copied { overlay.copiedColor = overlay.color(at: overlay.mouse)?.hex }
        overlay.panels = [OverlayPanel(screen: screen, overlay: overlay)]
        overlay.update()
        overlay.panels.forEach { $0.orderFrontRegardless() }
        if let delay = scene.releaseAfter {
            Task {
                try? await Task.sleep(for: .seconds(delay))
                overlay.drag = nil
                overlay.update()
            }
        }
    }

    private static func fill(_ image: CGImage, screen: NSScreen) -> CGImage {
        let width = Int(screen.frame.width * screen.backingScaleFactor), height = Int(screen.frame.height * screen.backingScaleFactor)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2, width: size.width, height: size.height))
        return context.makeImage() ?? image
    }
}
#endif
