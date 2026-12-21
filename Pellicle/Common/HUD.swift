import AppKit

enum HUD {
    private static var panel: NSPanel?
    private static var label: NSTextField?
    private static var iconView: NSImageView?
    private static var hideTask: Task<Void, Never>?
    private static var actionButton: NSButton?
    private static let actionTarget = ActionTarget()

    /// A button on the right of the message, such as Open for a copied link.
    struct Action {
        let title: String
        let perform: () -> Void
    }
    #if DEBUG
    static private(set) var debugMessages: [String] = []
    #endif

    /// With an action the HUD takes clicks, stays up longer and hides as soon as the action runs.
    static func show(_ text: String, symbol: String? = nil, duration: TimeInterval = 1.6, action: Action? = nil) {
        #if DEBUG
        debugMessages.append(text)
        #endif
        let panel = panel ?? makePanel()
        label?.stringValue = text
        if let symbol {
            iconView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(Design.IconButton.Size.small.symbolConfiguration)
            iconView?.isHidden = false
        } else {
            iconView?.isHidden = true
        }
        actionTarget.perform = action.map { action in
            {
                action.perform()
                hide()
            }
        }
        actionButton?.title = action?.title ?? ""
        actionButton?.isHidden = action == nil
        panel.ignoresMouseEvents = action == nil
        let duration = action == nil ? duration : max(duration, 4)

        let size = panel.contentView?.fittingSize ?? NSSize(width: 200, height: Design.Bar.compactHeight)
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

    private static func hide() {
        hideTask?.cancel()
        guard let panel else { return }
        hideTask = Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    #if DEBUG
    /// The HUD's window, for screenshots.
    static var debugPanel: NSPanel? { panel }

    static func debugPerformAction() {
        actionTarget.perform?()
    }
    #endif

    private final class ActionTarget: NSObject {
        var perform: (() -> Void)?

        @objc func run(_ sender: Any?) {
            perform?()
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

        let background = BarBackground()
        Design.Floating.style(background, cornerRadius: Design.Radius.capsule(height: Design.Bar.compactHeight))

        let icon = NSImageView()
        icon.contentTintColor = .labelColor
        let text = NSTextField(labelWithString: "")
        text.font = Design.Typography.body.nsFont
        text.textColor = .labelColor

        let button = NSButton(title: "", target: actionTarget, action: #selector(ActionTarget.run(_:)))
        button.isBordered = false
        button.font = Design.Typography.emphasis.nsFont
        button.contentTintColor = .controlAccentColor
        button.isHidden = true
        button.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [icon, text, button])
        stack.spacing = Design.Space.sm
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Design.Space.lg, bottom: 0, right: Design.Space.xl)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.heightAnchor.constraint(equalToConstant: Design.Bar.compactHeight),
        ])
        panel.contentView = background

        self.panel = panel
        label = text
        iconView = icon
        actionButton = button
        return panel
    }
}
