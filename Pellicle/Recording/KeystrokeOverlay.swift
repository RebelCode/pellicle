import AppKit
import ApplicationServices
import Carbon.HIToolbox
import OSLog
import Recording

/// Listening to keys needs Input Monitoring, or Accessibility, which also allows it.
enum KeystrokeAccess {
    private static let requestedKey = "didRequestInputMonitoring"
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!

    static var isGranted: Bool {
        CGPreflightListenEventAccess() || AXIsProcessTrusted()
    }

    /// Asks macOS once, which also lists Pellicle under Input Monitoring; after that, opens System Settings.
    static func requestOrOpenSettings() {
        let defaults = QuietMode.settingsDefaults
        if !defaults.bool(forKey: requestedKey) {
            defaults.set(true, forKey: requestedKey)
            _ = CGRequestListenEventAccess()
            return
        }
        NSWorkspace.shared.open(settingsURL)
    }
}

/// Whether a password field has focus: macOS's secure input is on, or the focused element is a secure text field.
/// An app that doesn't answer in time counts as not secure, so keys keep showing everywhere else.
enum SecureInput {
    static var isActive: Bool {
        if IsSecureEventInputEnabled() { return true }
        guard AXIsProcessTrusted() else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.05)
        var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success else { return false }
        return subrole as? String == kAXSecureTextFieldSubrole
    }
}

/// Listens to key presses anywhere, without being able to change or block them.
final class KeystrokeMonitor {
    var onKey: ((Keystroke, _ secureInput: Bool) -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    /// False when macOS refuses the tap, which happens without Input Monitoring or Accessibility.
    func start() -> Bool {
        stop()
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, type, event, info in
                if let info {
                    let monitor = Unmanaged<KeystrokeMonitor>.fromOpaque(info).takeUnretainedValue()
                    MainActor.assumeIsolated { monitor.handle(type, event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let tap else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .keyDown, let key = NSEvent(cgEvent: event) else { return }
        let flags = key.modifierFlags
        var modifiers: KeyModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        onKey?(Keystroke(
            keyCode: key.keyCode, base: key.characters(byApplyingModifiers: []) ?? "",
            typed: key.characters ?? "", modifiers: modifiers
        ), SecureInput.isActive)
    }
}

/// Keycaps for the latest shortcut, or the text being typed, at the chosen edge and corner of the recorded area,
/// dark or light and in three sizes. A click-through window over a band of the area, so the recording holds it;
/// it fades out shortly after the last press.
final class KeystrokeOverlayWindow: NSWindow {
    private static let linger: TimeInterval = 1.5

    /// Screen rect the keycaps step aside from, such as the camera bubble.
    var obstacle: (() -> NSRect?)?
    /// Told what the overlay shows each time it changes, nil once it clears, so a recording can log it.
    var onDisplay: ((KeystrokeFeed.Display?) -> Void)?

    private let view: KeystrokeView
    private var feed: KeystrokeFeed
    private var hideTask: Task<Void, Never>?

    init(globalArea: CGRect, mode: KeystrokeFeed.Mode, position: KeystrokePosition = .bottom, size: KeystrokeSize = .medium, style: KeystrokeStyle = .dark) {
        let area = Displays.appKitRect(fromGlobal: globalArea)
        let scale = KeystrokeLayout.scale(areaWidth: area.width, size: size)
        let frame = KeystrokeLayout.band(in: area, scale: scale, position: position)
        view = KeystrokeView(frame: NSRect(origin: .zero, size: frame.size), scale: scale, position: position, style: style)
        feed = KeystrokeFeed(mode: mode)
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        contentView = view
        setAccessibilityElement(false)
    }

    func start() {
        view.alphaValue = 0
        orderFrontRegardless()
    }

    func stop() {
        hideTask?.cancel()
        orderOut(nil)
    }

    func receive(_ keystroke: Keystroke, at date: Date = Date(), secureInput: Bool = false) {
        guard feed.receive(keystroke, at: date, secureInput: secureInput), let display = feed.display else {
            if secureInput {
                hideTask?.cancel()
                view.disappear()
                onDisplay?(nil)
            }
            return
        }
        onDisplay?(display)
        let appearing = view.alphaValue < 1
        view.show(display, avoiding: obstacle?().map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) })
        if appearing { view.appear() }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.linger))
            guard !Task.isCancelled, let self else { return }
            feed.clear()
            view.disappear()
            onDisplay?(nil)
        }
    }

    #if DEBUG
    var debugPillFrame: NSRect { view.pillFrame.offsetBy(dx: frame.minX, dy: frame.minY) }

    func debugHold() {
        hideTask?.cancel()
    }
    #endif
}

private final class KeystrokeView: NSView {
    private let scale: CGFloat
    private let position: KeystrokePosition
    private let style: KeystrokeStyle
    private let pill = NSVisualEffectView()
    private let tint = NSView()
    private let row = NSStackView()

    init(frame: NSRect, scale: CGFloat, position: KeystrokePosition, style: KeystrokeStyle) {
        self.scale = scale
        self.position = position
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        // The style is fixed rather than following the system: the keycaps are part of the recording and have to
        // read the same over any content, whatever the Mac's appearance was when it was recorded.
        let appearance = NSAppearance(named: style == .dark ? .darkAqua : .aqua)!
        pill.appearance = appearance
        Design.Floating.style(pill, cornerRadius: (18 * scale).rounded())
        pill.layer?.borderColor = Design.Floating.hairlineColor(for: appearance).cgColor
        addSubview(pill)
        tint.wantsLayer = true
        tint.layer?.backgroundColor = style == .dark ? NSColor.black.withAlphaComponent(0.42).cgColor : NSColor.white.withAlphaComponent(0.55).cgColor
        tint.autoresizingMask = [.width, .height]
        pill.addSubview(tint)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = (7 * scale).rounded()
        pill.addSubview(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var pillFrame: NSRect { pill.frame }

    func show(_ display: KeystrokeFeed.Display, avoiding obstacle: NSRect?) {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch display {
        case .keys(let caps, let count):
            for cap in caps { row.addArrangedSubview(KeycapView(cap, scale: scale, style: style)) }
            if count > 1 {
                let times = label("×\(count)", size: 17, weight: .semibold, color: ink.withAlphaComponent(0.6))
                row.addArrangedSubview(times)
                row.setCustomSpacing((10 * scale).rounded(), after: row.arrangedSubviews[row.arrangedSubviews.count - 2])
            }
        case .text(let text):
            row.addArrangedSubview(label(text, size: 22, weight: .medium, color: ink))
        }
        let padding = (10 * scale).rounded()
        let content = row.fittingSize
        let size = NSSize(width: ceil(content.width) + padding * 2 + (isText(display) ? 8 * scale : 0), height: ceil(content.height) + padding * 2)
        let inset = (16 * scale).rounded()
        let origin = KeystrokeLayout.origin(pill: size, in: bounds, position: position, edge: (26 * scale).rounded(), inset: inset)
        pill.frame = BubblePlacement.avoiding(NSRect(origin: origin, size: size), obstacle: obstacle, within: bounds.insetBy(dx: inset, dy: 0))
        tint.frame = pill.bounds
        row.frame = NSRect(x: ((size.width - ceil(content.width)) / 2).rounded(), y: padding, width: ceil(content.width), height: ceil(content.height))
        setAccessibilityLabel(row.arrangedSubviews.compactMap { $0.accessibilityLabel() }.joined(separator: " "))
    }

    private var ink: NSColor { style == .dark ? .white : NSColor(white: 0.1, alpha: 1) }

    private func isText(_ display: KeystrokeFeed.Display) -> Bool {
        if case .text = display { return true }
        return false
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: (size * scale).rounded(), weight: weight)
        field.textColor = color
        field.lineBreakMode = .byClipping
        field.setAccessibilityLabel(text)
        return field
    }

    func appear() {
        layer?.removeAllAnimations()
        alphaValue = 1
        guard !Motion.reduced, let layer = pill.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = (position.isTop ? 6 : -6) * scale
        rise.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, rise]
        group.duration = 0.18
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "appear")
    }

    func disappear() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.3
            animator().alphaValue = 0
        }
    }
}

/// One key drawn as a keycap: a raised face over a darker base, the label centred on the face.
private final class KeycapView: NSView {
    private let text: String
    private let scale: CGFloat
    private let style: KeystrokeStyle
    private let font: NSFont

    init(_ text: String, scale: CGFloat, style: KeystrokeStyle) {
        self.text = text
        self.scale = scale
        self.style = style
        let size = (text.count > 1 ? 17 : 22) * scale
        font = .systemFont(ofSize: size.rounded(), weight: .medium)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private var depth: CGFloat { (3 * scale).rounded() }

    override var intrinsicContentSize: NSSize {
        let height = (46 * scale).rounded()
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + (28 * scale).rounded()
        return NSSize(width: max(height - depth, width), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = (9 * scale).rounded()
        let base = bounds.insetBy(dx: 0.5, dy: 0.5)
        let dark = style == .dark
        NSColor(white: dark ? 0.08 : 0.68, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: base, xRadius: radius, yRadius: radius).fill()
        let face = NSRect(x: base.minX, y: base.minY + depth, width: base.width, height: base.height - depth)
        let gradient = dark
            ? NSGradient(starting: NSColor(white: 0.34, alpha: 1), ending: NSColor(white: 0.25, alpha: 1))
            : NSGradient(starting: NSColor(white: 1, alpha: 1), ending: NSColor(white: 0.93, alpha: 1))
        gradient?.draw(in: NSBezierPath(roundedRect: face, xRadius: radius, yRadius: radius), angle: -90)
        (dark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.1)).setStroke()
        let rim = NSBezierPath(roundedRect: face.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
        rim.lineWidth = 1
        rim.stroke()

        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: dark ? NSColor.white : NSColor(white: 0.12, alpha: 1)]
        let width = (text as NSString).size(withAttributes: attributes).width
        let baseline = face.midY - font.capHeight / 2
        (text as NSString).draw(at: NSPoint(x: (face.midX - width / 2).rounded(), y: (baseline + font.descender).rounded()), withAttributes: attributes)
    }
}
