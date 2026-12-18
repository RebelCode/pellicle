import AppKit

/// Asks for a file name before a capture is saved to the folder. Return saves, Esc skips the save.
final class NamePromptPanel: NSPanel, NSTextFieldDelegate {
    private static var current: NamePromptPanel?

    private let field = NSTextField()
    private var continuation: CheckedContinuation<String?, Never>?

    private static let width: CGFloat = 420
    private static let padding: CGFloat = 16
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
        let height = padding + side + 14 + 28 + padding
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

        let surface = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 14
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 1 / screen.backingScaleFactor
        contentView = surface
        surface.layer?.borderColor = NSColor.separatorColor.cgColor

        let top = height - padding
        let preview = NSImageView(frame: NSRect(x: padding, y: top - side, width: side, height: side))
        preview.imageScaling = .scaleProportionallyDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 7
        preview.layer?.cornerCurve = .continuous
        preview.layer?.masksToBounds = true
        preview.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        if let thumbnail {
            preview.image = NSImage(cgImage: thumbnail, size: .zero)
        } else {
            preview.image = NSImage(systemSymbolName: "film", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .regular))
            preview.contentTintColor = .secondaryLabelColor
            preview.imageScaling = .scaleNone
        }
        preview.setAccessibilityElement(false)
        surface.addSubview(preview)

        let left = padding + side + 14
        let title = NSTextField(labelWithString: "Save capture as")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.sizeToFit()
        title.frame.origin = NSPoint(x: left, y: top - title.frame.height)
        surface.addSubview(title)

        let suffix = NSTextField(labelWithString: "." + fileExtension)
        suffix.font = .systemFont(ofSize: 13)
        suffix.textColor = .secondaryLabelColor
        suffix.sizeToFit()
        let fieldHeight: CGFloat = 24
        let fieldY = top - side + 2
        suffix.frame.origin = NSPoint(x: Self.width - padding - suffix.frame.width, y: (fieldY + (fieldHeight - suffix.frame.height) / 2).rounded())
        surface.addSubview(suffix)

        field.stringValue = name
        field.font = .systemFont(ofSize: 13)
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byTruncatingMiddle
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("File name")
        field.frame = NSRect(x: left, y: fieldY, width: suffix.frame.minX - 4 - left, height: fieldHeight)
        surface.addSubview(field)

        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.keyEquivalent = "\r"
        save.controlSize = .regular
        save.sizeToFit()
        save.frame.size.width = max(save.frame.width, 84)
        save.frame.origin = NSPoint(x: Self.width - padding - save.frame.width, y: padding)
        let skip = NSButton(title: "Don't Save", target: self, action: #selector(skip(_:)))
        skip.controlSize = .regular
        skip.sizeToFit()
        skip.frame.size.width = max(skip.frame.width, 84)
        skip.frame.origin = NSPoint(x: save.frame.minX - 10 - skip.frame.width, y: padding)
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
