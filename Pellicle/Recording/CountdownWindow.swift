import AppKit

/// Big 3-2-1 number centred on the area about to be recorded.
final class CountdownWindow: NSPanel {
    private let label = NSTextField(labelWithString: "")
    var onCancel: (() -> Void)?

    init(globalRect: CGRect) {
        let size: CGFloat = 132
        let area = Displays.appKitRect(fromGlobal: globalRect)
        let frame = NSRect(x: area.midX - size / 2, y: area.midY - size / 2, width: size, height: size)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = size / 2
        background.layer?.masksToBounds = true

        label.font = .systemFont(ofSize: 72, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = NSRect(x: 0, y: (size - 86) / 2 - 2, width: size, height: 86)
        background.addSubview(label)
        contentView = background
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func mouseDown(with event: NSEvent) {
        onCancel?()
    }

    func show(_ number: Int) {
        label.stringValue = String(number)
        if !isVisible {
            alphaValue = 0
            orderFrontRegardless()
            if NSApp.isActive { makeKey() }
        }
        alphaValue = 0.35
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            animator().alphaValue = 1
        }
    }
}
