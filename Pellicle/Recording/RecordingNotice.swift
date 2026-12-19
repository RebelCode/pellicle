import AppKit

/// A one-line note under the setup bar, for an option that needs a permission first.
final class RecordingNotice: RecordingBarPanel {
    var onOpen: (() -> Void)?

    private let icon = NSImageView()
    private let message = NSTextField(labelWithString: "")
    private let open = BarButton(symbol: "arrow.up.forward.app", help: "Open System Settings")
    private let close = BarButton(symbol: "xmark", help: "Close")

    init(symbol: String, message text: String, action: String) {
        super.init()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(Design.IconButton.Size.small.symbolConfiguration)
        icon.contentTintColor = .systemOrange
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 22)])
        message.stringValue = text
        message.font = Design.Typography.label.nsFont
        message.textColor = .labelColor
        message.lineBreakMode = .byTruncatingTail
        open.label = action
        open.target = self
        open.action = #selector(openPressed)
        close.target = self
        close.action = #selector(closePressed)
        let lead = NSStackView(views: [icon, message])
        lead.spacing = Design.Space.xs
        lead.edgeInsets = NSEdgeInsets(top: 0, left: Design.Space.md - Design.Bar.inset - 4, bottom: 0, right: Design.Space.xs)
        for view in [lead, Self.separator(), open, close] as [NSView] {
            stack.addArrangedSubview(view)
        }
        setAccessibilityLabel(text)
    }

    /// Below the bar it explains, or above it when there's no room.
    func present(under bar: NSWindow) {
        place(near: Displays.globalRect(fromAppKit: bar.frame.insetBy(dx: 0, dy: -2)))
        present()
    }

    @objc private func openPressed() {
        onOpen?()
        dismiss()
    }

    @objc private func closePressed() { dismiss() }
}
