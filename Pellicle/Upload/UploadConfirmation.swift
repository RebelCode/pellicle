import AppKit
import OSLog

/// Asks before an upload that a link or another app started. One question at a time: a request that arrives
/// while one is open is dropped, so a new prompt never takes the place of the one under the pointer. Each button
/// answers only the prompt it was drawn for, and Upload takes clicks only once the prompt has been up a moment.
final class UploadConfirmation {
    static let shared = UploadConfirmation()
    static let clickDelay: Duration = .milliseconds(750)
    static let timeout: Duration = .seconds(30)

    struct Prompt {
        let id: UUID
        let name: String
        let host: String
        let shownAt: ContinuousClock.Instant
        fileprivate let run: () -> Void
    }

    private(set) var pending: Prompt?
    private let clock = ContinuousClock()
    private var panel: NSPanel?
    private var titleLabel: NSTextField?
    private var detailLabel: NSTextField?
    private var uploadButton: NSButton?
    private let target = ButtonTarget()
    private var enableTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?

    /// Shows the question; false when another one is still open and this request was dropped.
    @discardableResult
    func ask(name: String, host: String, then run: @escaping () -> Void) -> Bool {
        guard pending == nil else {
            Logger.pellicle.info("Upload request dropped: another is waiting for an answer")
            return false
        }
        let prompt = Prompt(id: UUID(), name: name, host: host, shownAt: clock.now, run: run)
        pending = prompt
        show(prompt)
        expiryTask = Task {
            try? await Task.sleep(for: Self.timeout)
            guard !Task.isCancelled else { return }
            self.answer(prompt.id, upload: false)
        }
        return true
    }

    /// An answer to the prompt with `id`. Ignored when that prompt is no longer the open one, and an Upload that
    /// comes before `clickDelay` has passed is ignored too, so a click meant for something else can't confirm.
    @discardableResult
    func answer(_ id: UUID, upload: Bool, at instant: ContinuousClock.Instant? = nil) -> Bool {
        guard let prompt = pending, prompt.id == id else { return false }
        if upload, (instant ?? clock.now) - prompt.shownAt < Self.clickDelay { return false }
        pending = nil
        enableTask?.cancel()
        expiryTask?.cancel()
        panel?.orderOut(nil)
        if upload { prompt.run() }
        return true
    }

    #if DEBUG
    var debugPanel: NSPanel? { panel }
    var debugUploadEnabled: Bool { uploadButton?.isEnabled ?? false }

    /// What a click on a button does, through the same path.
    func debugPress(upload: Bool) {
        target.press(upload: upload)
    }
    #endif

    private func show(_ prompt: Prompt) {
        let panel = panel ?? makePanel()
        titleLabel?.stringValue = "Upload \u{201C}\(prompt.name)\u{201D}?"
        detailLabel?.stringValue = "A link or another app asked Pellicle to upload this to \(prompt.host) and copy its link."
        target.promptID = prompt.id
        uploadButton?.isEnabled = false
        enableTask?.cancel()
        enableTask = Task {
            try? await Task.sleep(for: Self.clickDelay)
            guard !Task.isCancelled, self.pending?.id == prompt.id else { return }
            self.uploadButton?.isEnabled = true
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? NSSize(width: 360, height: 120)
        let screen = Displays.screenUnderMouse().visibleFrame
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.minY + 160, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    private final class ButtonTarget: NSObject {
        var promptID: UUID?

        @objc func upload(_ sender: Any?) { press(upload: true) }
        @objc func cancel(_ sender: Any?) { press(upload: false) }

        func press(upload: Bool) {
            guard let promptID else { return }
            UploadConfirmation.shared.answer(promptID, upload: upload)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = BarBackground()
        Design.Floating.style(background, cornerRadius: Design.Radius.md)

        let icon = NSImageView(image: NSImage(systemSymbolName: Design.Symbol.upload, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 22, weight: .regular)
        icon.contentTintColor = .controlAccentColor
        let title = NSTextField(labelWithString: "")
        title.font = Design.Typography.emphasis.nsFont
        title.lineBreakMode = .byTruncatingMiddle
        let detail = NSTextField(wrappingLabelWithString: "")
        detail.font = Design.Typography.label.nsFont
        detail.textColor = .secondaryLabelColor
        detail.preferredMaxLayoutWidth = 300

        let cancel = NSButton(title: "Don\u{2019}t Upload", target: target, action: #selector(ButtonTarget.cancel(_:)))
        cancel.bezelStyle = .push
        let upload = NSButton(title: "Upload", target: target, action: #selector(ButtonTarget.upload(_:)))
        upload.bezelStyle = .push
        upload.isEnabled = false
        let buttons = NSStackView(views: [cancel, upload])
        buttons.spacing = Design.Space.sm

        let text = NSStackView(views: [title, detail, buttons])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = Design.Space.xs
        text.setCustomSpacing(Design.Space.md, after: detail)
        let row = NSStackView(views: [icon, text])
        row.alignment = .top
        row.spacing = Design.Space.md
        row.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: Design.Space.lg),
            row.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -Design.Space.xl),
            row.topAnchor.constraint(equalTo: background.topAnchor, constant: Design.Space.lg),
            row.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -Design.Space.lg),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            detail.widthAnchor.constraint(equalToConstant: 300),
        ])
        panel.contentView = background

        self.panel = panel
        titleLabel = title
        detailLabel = detail
        uploadButton = upload
        return panel
    }
}
