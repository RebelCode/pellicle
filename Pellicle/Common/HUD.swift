import AppKit

enum HUD {
    private static var panel: NSPanel?
    private static var label: NSTextField?
    private static var iconView: NSImageView?
    private static var hideTask: Task<Void, Never>?
    #if DEBUG
    static private(set) var debugMessages: [String] = []
    #endif

    static func show(_ text: String, symbol: String? = nil, duration: TimeInterval = 1.6) {
        #if DEBUG
        debugMessages.append(text)
        #endif
        let panel = panel ?? makePanel()
        label?.stringValue = text
        if let symbol {
            iconView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
            iconView?.isHidden = false
        } else {
            iconView?.isHidden = true
        }

        let size = panel.contentView?.fittingSize ?? NSSize(width: 200, height: 44)
        let screen = Displays.screenUnderMouse().visibleFrame
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.minY + 96, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }

        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true

        let icon = NSImageView()
        icon.contentTintColor = .labelColor
        let text = NSTextField(labelWithString: "")
        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.textColor = .labelColor

        let stack = NSStackView(views: [icon, text])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        panel.contentView = background

        self.panel = panel
        label = text
        iconView = icon
        return panel
    }
}
