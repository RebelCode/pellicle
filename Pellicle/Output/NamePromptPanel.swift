import AppKit

/// Asks for a file name before a capture is saved to the folder. Return saves, Esc skips the save.
final class NamePromptPanel: NSPanel, NSTextFieldDelegate {
    private static var current: NamePromptPanel?

    private let field = NSTextField()
    private var continuation: CheckedContinuation<String?, Never>?

    private static let width: CGFloat = 420
    private static let padding = Design.Space.lg
    private static let thumbnail: CGFloat = 64

    /// The typed name, or nil when the person chose not to save.
    static func ask(defaultName: String, fileExtension: String, thumbnail: CGImage?, on screen: NSScreen) async -> String? {
        current?.finish(nil)
        let panel = NamePromptPanel(name: defaultName, fileExtension: fileExtension, thumbnail: thumbnail, screen: screen)
        current = panel
        return await withCheckedContinuation { continuation in
            panel.continuation = continuation
            panel.present()
        }
    }

    private init(name: String, fileExtension: String, thumbnail: CGImage?, screen: NSScreen) {
        let padding = Self.padding, side = Self.thumbnail
        let buttonHeight = Design.ControlHeight.small
        let height = padding + side + Design.Space.md + buttonHeight + padding
        let visible = screen.visibleFrame
        let frame = NSRect(
            x: (visible.midX - Self.width / 2).rounded(), y: (visible.minY + visible.height * 0.62 - height / 2).rounded(),
            width: Self.width, height: height
        )
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let surface = BarBackground(frame: NSRect(origin: .zero, size: frame.size))
        Design.Floating.style(surface, cornerRadius: Design.Radius.md)
        contentView = surface

        let top = height - padding
        let preview = NSImageView()
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = Design.Radius.sm
        preview.layer?.cornerCurve = .continuous
        preview.layer?.masksToBounds = true
        if let thumbnail {
            // The capture at its own shape, so no grey letterbox shows around it.
            let aspect = CGFloat(thumbnail.width) / CGFloat(max(thumbnail.height, 1))
            let size = aspect >= 1 ? NSSize(width: side, height: (side / aspect).rounded()) : NSSize(width: (side * aspect).rounded(), height: side)
            preview.frame = NSRect(x: padding + ((side - size.width) / 2).rounded(), y: top - side + ((side - size.height) / 2).rounded(), width: size.width, height: size.height)
            preview.image = NSImage(cgImage: thumbnail, size: .zero)
            preview.layer?.borderWidth = Design.CaptureEdge.width(backingScale: screen.backingScaleFactor)
            preview.layer?.borderColor = Design.CaptureEdge.color(for: effectiveAppearance).cgColor
        } else {
            preview.frame = NSRect(x: padding, y: top - side, width: side, height: side)
            preview.image = NSImage(systemSymbolName: "film", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .regular))
            preview.contentTintColor = .secondaryLabelColor
            preview.imageScaling = .scaleNone
            preview.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        }
        preview.setAccessibilityElement(false)
        surface.addSubview(preview)

        let left = padding + side + Design.Space.lg
        let title = NSTextField(labelWithString: "Name this capture")
        title.font = Design.Typography.emphasis.nsFont
        title.textColor = .labelColor
        title.sizeToFit()

        let suffix = NSTextField(labelWithString: "." + fileExtension)
        suffix.font = Design.Typography.body.nsFont
        suffix.textColor = .secondaryLabelColor
        suffix.sizeToFit()
        let fieldHeight = Design.ControlHeight.mini
        // Title and field sit as one block, centred on the thumbnail.
        let block = title.frame.height + Design.Space.sm + fieldHeight
        let fieldY = (top - side + (side - block) / 2).rounded()
        title.frame.origin = NSPoint(x: left, y: fieldY + fieldHeight + Design.Space.sm)
        surface.addSubview(title)
        suffix.frame.origin = NSPoint(x: Self.width - padding - suffix.frame.width, y: (fieldY + (fieldHeight - suffix.frame.height) / 2).rounded())
        surface.addSubview(suffix)

        field.stringValue = name
        field.font = Design.Typography.body.nsFont
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byTruncatingMiddle
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("File name")
        field.frame = NSRect(x: left, y: fieldY, width: suffix.frame.minX - Design.Space.xxs - left, height: fieldHeight)
        surface.addSubview(field)

        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.keyEquivalent = "\r"
        save.toolTip = "Save to the folder with this name"
        let skip = NSButton(title: "Skip", target: self, action: #selector(skip(_:)))
        skip.keyEquivalent = "\u{1b}"
        skip.toolTip = "Don't save this capture to the folder"
        for button in [save, skip] {
            button.bezelStyle = .push
            button.controlSize = .regular
            button.sizeToFit()
            button.frame.size.width = max(button.frame.width, 80)
        }
        let buttonY = (padding + (buttonHeight - save.frame.height) / 2).rounded()
        save.frame.origin = NSPoint(x: Self.width - padding - save.frame.width, y: buttonY)
        skip.frame.origin = NSPoint(x: save.frame.minX - Design.Space.md - skip.frame.width, y: buttonY)
        [skip, save].forEach(surface.addSubview)
        initialFirstResponder = field
        setAccessibilityLabel("Name the capture")
    }

    override var canBecomeKey: Bool { true }

    private func present() {
        alphaValue = 0
        let target = frame
        setFrame(target.offsetBy(dx: 0, dy: Motion.reduced ? 0 : -8), display: false)
        orderFrontRegardless()
        makeKey()
        makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            animator().alphaValue = 1
            animator().setFrame(target, display: true)
        }
    }

    @objc private func save(_ sender: Any?) {
        finish(field.stringValue)
    }

    @objc private func skip(_ sender: Any?) {
        finish(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        finish(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            finish(field.stringValue)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finish(nil)
            return true
        default:
            return false
        }
    }

    private func finish(_ name: String?) {
        guard let continuation else { return }
        self.continuation = nil
        if Self.current === self { Self.current = nil }
        continuation.resume(returning: name)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.reduced ? 0 : 0.12
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in self?.orderOut(nil) }
        }
    }

    #if DEBUG
    static var debugCurrent: NamePromptPanel? { current }

    func debugType(_ text: String, confirm: Bool) {
        field.stringValue = text
        confirm ? save(nil) : skip(nil)
    }
    #endif
}
