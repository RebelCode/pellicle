import AppKit

/// The bar shown once an area is chosen: format, audio, cursor and countdown, then Record.
/// Every choice except the format is saved as it's made, so the next recording starts the same way.
final class RecordingSetupPanel: RecordingBarPanel {
    var onRecord: ((_ gif: Bool) -> Void)?
    var onCancel: (() -> Void)?

    private let settings = SettingsStore.shared
    private let sizeLabel = NSTextField(labelWithString: "")
    private let format = BarSegmentedControl(titles: ["Video", "GIF"], help: "Format")
    private let microphone = BarButton(symbol: "mic.fill", help: "Microphone", style: .toggle)
    private let systemAudio = BarButton(symbol: "speaker.wave.2.fill", help: "Record system audio", style: .toggle)
    private let cursor = BarButton(symbol: "cursorarrow", help: "Show cursor", style: .toggle)
    private let clicks = BarButton(symbol: "cursorarrow.click.2", help: "Highlight clicks", style: .toggle)
    private let countdown = BarButton(symbol: "timer", help: "Countdown")
    private let cancel = BarButton(symbol: "xmark", help: "Cancel (Esc)")
    private let record = BarPrimaryButton(title: "Record", symbol: "circle.fill", fill: .systemRed, help: "Start recording (Return)")

    init(area: CGRect, gif: Bool) {
        super.init()
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.stringValue = "\(Int(area.width.rounded())) × \(Int(area.height.rounded()))"
        sizeLabel.setAccessibilityLabel("Area \(Int(area.width.rounded())) by \(Int(area.height.rounded())) points")
        let sizeHolder = NSStackView(views: [sizeLabel])
        sizeHolder.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 4)

        format.selectedIndex = gif ? 1 : 0
        format.target = self
        format.action = #selector(formatChanged)
        microphone.showsChevron = true
        countdown.showsChevron = true
        for (button, action) in [
            (microphone, #selector(showMicrophones)), (systemAudio, #selector(toggleSystemAudio)),
            (cursor, #selector(toggleCursor)), (clicks, #selector(toggleClicks)),
            (countdown, #selector(showCountdowns)), (cancel, #selector(cancelPressed)),
        ] {
            button.target = self
            button.action = action
        }
        record.target = self
        record.action = #selector(recordPressed)

        let formatHolder = NSStackView(views: [format])
        formatHolder.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        for view in [sizeHolder, Self.separator(), formatHolder, Self.separator(), microphone, systemAudio, cursor, clicks,
                     Self.separator(), countdown, Self.separator(), cancel] as [NSView] {
            stack.addArrangedSubview(view)
        }
        stack.addArrangedSubview(record)
        stack.setCustomSpacing(6, after: cancel)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        refresh()
        place(near: area)
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: recordPressed()
        default: super.keyDown(with: event)
        }
    }

    var isGIF: Bool { format.selectedIndex == 1 }

    private func refresh() {
        let device = settings.recordingMicrophone ? Microphones.resolve(settings.recordingMicrophoneID) : nil
        microphone.isOn = device != nil && !isGIF
        microphone.symbol = device == nil ? "mic.slash.fill" : "mic.fill"
        microphone.toolTip = isGIF ? "GIFs have no sound" : device.map { "Microphone: \($0.name)" } ?? "Microphone off"
        microphone.isEnabled = !isGIF
        systemAudio.isOn = settings.recordingSystemAudio && !isGIF
        systemAudio.symbol = settings.recordingSystemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill"
        systemAudio.toolTip = isGIF ? "GIFs have no sound" : settings.recordingSystemAudio ? "System audio on" : "System audio off"
        systemAudio.isEnabled = !isGIF
        cursor.isOn = settings.recordingShowCursor
        cursor.symbol = settings.recordingShowCursor ? "cursorarrow" : "cursorarrow.slash"
        cursor.toolTip = settings.recordingShowCursor ? "Cursor shown" : "Cursor hidden"
        clicks.isOn = settings.recordingHighlightClicks
        clicks.toolTip = settings.recordingHighlightClicks ? "Clicks highlighted" : "Clicks not highlighted"
        let seconds = settings.recordingCountdown
        countdown.label = seconds > 0 ? "\(seconds)s" : "Off"
        countdown.toolTip = seconds > 0 ? "\(seconds) second countdown" : "No countdown"
        [microphone, systemAudio, cursor, clicks].forEach { $0.setAccessibilityHelp($0.toolTip) }
        if isVisible { relayout() }
    }

    @objc private func formatChanged() { refresh() }

    @objc private func toggleSystemAudio() {
        settings.recordingSystemAudio.toggle()
        refresh()
    }

    @objc private func toggleCursor() {
        settings.recordingShowCursor.toggle()
        refresh()
    }

    @objc private func toggleClicks() {
        settings.recordingHighlightClicks.toggle()
        refresh()
    }

    @objc private func showMicrophones() {
        let menu = NSMenu()
        let current = settings.recordingMicrophone ? Microphones.resolve(settings.recordingMicrophoneID)?.id : nil
        let off = MenuChoice.item("No Microphone", checked: current == nil) { [weak self] in
            self?.settings.recordingMicrophone = false
            self?.refresh()
        }
        menu.addItem(off)
        menu.addItem(.separator())
        let devices = Microphones.all
        if devices.isEmpty {
            let none = NSMenuItem(title: "No microphones found", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for device in devices {
            menu.addItem(MenuChoice.item(device.name, checked: device.id == current) { [weak self] in
                self?.settings.recordingMicrophoneID = device.id
                self?.settings.recordingMicrophone = true
                self?.refresh()
            })
        }
        pop(menu, from: microphone)
    }

    @objc private func showCountdowns() {
        let menu = NSMenu()
        for seconds in [0, 3, 5, 10] {
            let title = seconds == 0 ? "No Countdown" : "\(seconds) Seconds"
            menu.addItem(MenuChoice.item(title, checked: settings.recordingCountdown == seconds) { [weak self] in
                self?.settings.recordingCountdown = seconds
                self?.refresh()
            })
        }
        pop(menu, from: countdown)
    }

    private func pop(_ menu: NSMenu, from button: NSButton) {
        let below = NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 6 : -6)
        menu.popUp(positioning: nil, at: below, in: button)
    }

    @objc private func cancelPressed() { onCancel?() }
    @objc private func recordPressed() { onRecord?(isGIF) }
}

/// Menu items whose action is a closure; the item keeps the closure alive.
enum MenuChoice {
    private final class Handler: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }

    static func item(_ title: String, checked: Bool = false, run: @escaping () -> Void) -> NSMenuItem {
        let handler = Handler(run)
        let item = NSMenuItem(title: title, action: #selector(Handler.fire), keyEquivalent: "")
        item.target = handler
        item.representedObject = handler
        item.state = checked ? .on : .off
        return item
    }
}
