import AppKit
import CoreImage
import Utilities

enum ThumbnailEffects {
    static let context = CIContext(options: [.cacheIntermediates: false])

    /// A blurred copy, optionally darker, used behind letterboxed content and under the hover controls.
    static func blurred(_ image: CGImage, radius: CGFloat, exposure: CGFloat = 0, saturation: CGFloat = 1) -> CGImage? {
        let input = CIImage(cgImage: image)
        var output = input.clampedToExtent().applyingGaussianBlur(sigma: radius)
        if exposure != 0 || saturation != 1 {
            output = output
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
        }
        return context.createCGImage(output.cropped(to: input.extent), from: input.extent)
    }
}

final class QuickAccessView: NSView, NSDraggingSource {
    weak var panel: QuickAccessPanel?
    private(set) var isHovering = false
    private(set) var capture: Capture
    private(set) var isConverting = false
    private(set) var thumbnail: NSImage?
    private let forceHover: Bool

    private let radius: CGFloat = 11
    private let ambientShadow = CALayer()
    private let contactShadow = CALayer()
    /// Frosted card surface, seen through transparent captures such as window shots without a background.
    private let material = NSVisualEffectView()
    private let media = NSView()
    private let clip = CALayer()
    private let backdrop = CALayer()
    private let imageLayer = CALayer()
    private let blurLayer = CALayer()
    private let scrim = CALayer()
    private let border = CALayer()

    private let controls = NSView()
    private let infoBadge = InfoBadge()
    private let durationBadge = InfoBadge()
    private let progressCover = ProgressCover()
    private let swipeHint = SwipeHint()
    private var contentPixelSize = CGSize.zero
    private var mouseDownPoint: NSPoint?
    private var hoverTracking: NSTrackingArea?

    private var cardRect: NSRect {
        bounds.insetBy(dx: QuickAccessPanel.shadowPadding, dy: QuickAccessPanel.shadowPadding)
    }

    var fittedContentRect: NSRect {
        let fitted = QuickAccessLayout.aspectFit(contentPointSize, in: CGRect(origin: .zero, size: cardRect.size))
        return fitted.offsetBy(dx: cardRect.minX, dy: cardRect.minY)
    }

    private var contentPointSize: CGSize {
        guard contentPixelSize != .zero else { return cardRect.size }
        if capture.image != nil {
            return CGSize(width: contentPixelSize.width / capture.scale, height: contentPixelSize.height / capture.scale)
        }
        let scale = max(contentPixelSize.width / cardRect.width, contentPixelSize.height / cardRect.height)
        return CGSize(width: contentPixelSize.width / scale, height: contentPixelSize.height / scale)
    }

    var quickLookURL: URL? {
        try? OutputService.shared.fileForDragging(capture)
    }

    init(frame: NSRect, capture: Capture, forceHover: Bool) {
        self.capture = capture
        self.forceHover = forceHover
        super.init(frame: frame)
        wantsLayer = true
        buildLayers()
        if let image = capture.image {
            setThumbnail(image.thumbnail(maxPixelSize: Int(max(QuickAccessSize.large.maximum.width, QuickAccessSize.large.maximum.height) * 2)))
            contentPixelSize = CGSize(width: image.width, height: image.height)
        }
        buildControls()
        addSubview(infoBadge)
        addSubview(durationBadge)
        addSubview(swipeHint)
        addSubview(progressCover)
        progressCover.isHidden = true
        durationBadge.isHidden = true
        if capture.isGIF { durationBadge.set(text: "GIF", symbol: nil) }
        if let image = capture.image {
            infoBadge.set(text: Dimensions.pixels(image.width, image.height), symbol: nil)
        }
        infoBadge.alphaValue = 0
        infoBadge.isHidden = capture.image == nil
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(capture.isVideo ? "Recording thumbnail" : "Screenshot thumbnail")
        updateAccessibilityActions()
        setHover(forceHover, animated: false)
        needsLayout = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func buildLayers() {
        for shadow in [ambientShadow, contactShadow] {
            shadow.shadowColor = NSColor.black.cgColor
            layer?.addSublayer(shadow)
        }
        ambientShadow.shadowOpacity = 0.24
        ambientShadow.shadowRadius = 16
        ambientShadow.shadowOffset = CGSize(width: 0, height: -7)
        contactShadow.shadowOpacity = 0.2
        contactShadow.shadowRadius = 2
        contactShadow.shadowOffset = CGSize(width: 0, height: -1)

        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = radius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        addSubview(material)
        media.wantsLayer = true
        addSubview(media)

        clip.cornerRadius = radius
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        media.layer?.addSublayer(clip)

        backdrop.contentsGravity = .resizeAspectFill
        backdrop.isHidden = true
        imageLayer.contentsGravity = .resize
        imageLayer.cornerCurve = .continuous
        blurLayer.contentsGravity = .resize
        blurLayer.opacity = 0
        scrim.backgroundColor = NSColor.black.cgColor
        scrim.opacity = 0
        for sublayer in [backdrop, imageLayer, blurLayer, scrim] {
            clip.addSublayer(sublayer)
        }

        border.cornerRadius = radius
        border.cornerCurve = .continuous
        media.layer?.addSublayer(border)
        updateBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBorder()
    }

    /// A hairline that separates a light capture from a light desktop, and a dark one from a dark desktop.
    private func updateBorder() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        border.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
        border.borderColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.2 : 0.16).cgColor
    }

    override func layout() {
        super.layout()
        let card = cardRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGPath(roundedRect: CGRect(origin: .zero, size: card.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        for shadow in [ambientShadow, contactShadow] {
            shadow.frame = card
            shadow.shadowPath = path
        }
        let local = CGRect(origin: .zero, size: card.size)
        clip.frame = local
        border.frame = local
        backdrop.frame = local
        scrim.frame = local
        let fitted = QuickAccessLayout.aspectFit(contentPointSize, in: local)
        let letterboxed = QuickAccessLayout.isLetterboxed(contentPointSize, in: local)
        imageLayer.frame = fitted.integral
        blurLayer.frame = letterboxed ? local : fitted.integral
        blurLayer.contentsGravity = letterboxed ? .resizeAspectFill : .resize
        imageLayer.cornerRadius = letterboxed ? 3 : 0
        backdrop.isHidden = !letterboxed
        CATransaction.commit()

        material.frame = card
        media.frame = card
        controls.frame = card
        layoutControls()
        progressCover.frame = card
        swipeHint.frame = card
        let inset: CGFloat = 7
        let centredOnButtons = inset + ((QuickAccessButton.cornerSize - InfoBadge.height) / 2).rounded()
        infoBadge.setFrameOrigin(NSPoint(x: card.minX + inset, y: card.minY + centredOnButtons))
        durationBadge.setFrameOrigin(durationBadgeOrigin(in: card))
    }

    /// Bottom right, moved left of the trim button while the controls show so the two never overlap.
    private func durationBadgeOrigin(in card: NSRect) -> NSPoint {
        let inset: CGFloat = 7
        let centredOnButtons = inset + ((QuickAccessButton.cornerSize - InfoBadge.height) / 2).rounded()
        let trimRoom = capture.isVideo && isHovering && !isConverting ? QuickAccessButton.cornerSize + 6 : 0
        return NSPoint(x: card.maxX - inset - trimRoom - durationBadge.frame.width, y: card.minY + centredOnButtons)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: cardRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        hoverTracking = area
    }

    private func setThumbnail(_ image: CGImage) {
        imageLayer.contents = image
        thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
        blurLayer.contents = ThumbnailEffects.blurred(image, radius: 3.5, exposure: -0.1)
        backdrop.contents = ThumbnailEffects.blurred(image, radius: 28, exposure: -0.9, saturation: 1.2)
        needsLayout = true
    }

    func setVideo(poster: CGImage?, duration: Double?) {
        if let poster {
            contentPixelSize = CGSize(width: poster.width, height: poster.height)
            setThumbnail(poster)
        }
        if let duration, !capture.isGIF {
            let total = Int(duration.rounded())
            durationBadge.set(text: String(format: "%d:%02d", total / 60, total % 60), symbol: "video.fill")
        }
        durationBadge.isHidden = isConverting || (!capture.isGIF && duration == nil)
        needsLayout = true
    }

    // MARK: Controls

    private var closeButton: QuickAccessButton?
    private var cornerButtons: [(QuickAccessButton, Corner)] = []
    private var pills: [QuickAccessButton] = []

    private enum Corner { case topLeft, topRight, bottomRight }

    private func buildControls() {
        controls.subviews.forEach { $0.removeFromSuperview() }
        controls.wantsLayer = true
        if controls.superview == nil { addSubview(controls) }
        cornerButtons = [(QuickAccessButton(symbol: "xmark", help: "Close") { [weak self] in self?.perform(.close, keepOpen: false) }, .topLeft)]
        if capture.isVideo {
            if !capture.isGIF {
                cornerButtons.append((QuickAccessButton(badge: "GIF", help: "Convert to GIF") { [weak self] in self?.convertToGIF() }, .topRight))
            }
            cornerButtons.append((QuickAccessButton(symbol: "scissors", help: "Trim and export") { [weak self] in self?.perform(.annotate, keepOpen: false) }, .bottomRight))
        } else {
            cornerButtons.append((QuickAccessButton(symbol: "pin.fill", help: "Pin to screen") { [weak self] in self?.perform(.pin, keepOpen: false) }, .topRight))
            cornerButtons.append((QuickAccessButton(symbol: "pencil", help: "Annotate") { [weak self] in self?.perform(.annotate, keepOpen: false) }, .bottomRight))
        }
        pills = [
            QuickAccessButton(title: "Copy", help: "Copy to clipboard. Option-click to keep the thumbnail open.") { [weak self] in
                self?.perform(.copy, keepOpen: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
            },
            QuickAccessButton(title: "Save", help: "Save to folder") { [weak self] in
                self?.perform(.save, keepOpen: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
            },
        ]
        cornerButtons.forEach { controls.addSubview($0.0) }
        pills.forEach { controls.addSubview($0) }
        layoutControls()
    }

    private func layoutControls() {
        let bounds = controls.bounds
        let inset: CGFloat = 7
        for (button, corner) in cornerButtons {
            let size = button.frame.size
            let origin: NSPoint
            switch corner {
            case .topLeft: origin = NSPoint(x: inset, y: bounds.maxY - inset - size.height)
            case .topRight: origin = NSPoint(x: bounds.maxX - inset - size.width, y: bounds.maxY - inset - size.height)
            case .bottomRight: origin = NSPoint(x: bounds.maxX - inset - size.width, y: inset)
            }
            button.setFrameOrigin(origin)
        }
        let gap: CGFloat = 6
        let total = pills.reduce(-gap) { $0 + $1.frame.width + gap }
        var x = ((bounds.width - total) / 2).rounded()
        for pill in pills {
            pill.setFrameOrigin(NSPoint(x: x, y: ((bounds.height - pill.frame.height) / 2).rounded()))
            x += pill.frame.width + gap
        }
    }

    private func setHover(_ hovering: Bool, animated: Bool) {
        isHovering = hovering || forceHover
        refreshControls(animated: animated)
    }

    private func refreshControls(animated: Bool) {
        let visible = isHovering && !isConverting
        controls.isHidden = isConverting
        let duration = animated ? (visible ? 0.14 : 0.22) : 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        CATransaction.setDisableActions(!animated)
        blurLayer.opacity = visible || isConverting ? 1 : 0
        scrim.opacity = isConverting ? 0.45 : (visible ? 0.26 : 0)
        CATransaction.commit()
        let alpha: CGFloat = visible ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                controls.animator().alphaValue = alpha
                if capture.image != nil { infoBadge.animator().alphaValue = alpha }
                durationBadge.animator().setFrameOrigin(durationBadgeOrigin(in: cardRect))
            }
        } else {
            controls.alphaValue = alpha
            if capture.image != nil { infoBadge.alphaValue = alpha }
            durationBadge.setFrameOrigin(durationBadgeOrigin(in: cardRect))
        }
    }

    func showSwipeHint(progress: CGFloat, armed: Bool) {
        swipeHint.update(progress: progress, armed: armed)
        guard isHovering, !isConverting else { return }
        controls.alphaValue = max(0, 1 - progress * 2)
        if capture.image != nil { infoBadge.alphaValue = controls.alphaValue }
    }

    override func mouseEntered(with event: NSEvent) {
        setHover(true, animated: true)
        panel?.takeKeyboard()
    }

    override func mouseExited(with event: NSEvent) {
        setHover(false, animated: true)
        panel?.returnKeyboard()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        guard event.clickCount == 2 else { return }
        perform(.annotate, keepOpen: false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !isConverting else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        mouseDownPoint = nil
        do {
            let url = try OutputService.shared.fileForDragging(capture)
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(fittedContentRect, contents: thumbnail)
            let session = beginDraggingSession(with: [item], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        } catch {
            HUD.show("Couldn't prepare the file", symbol: "exclamationmark.triangle")
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { panel?.dismiss(animated: true) }
    }

    // MARK: Actions

    func perform(_ command: QuickAccessCommand, keepOpen: Bool) {
        guard !isConverting || command == .close else { return }
        switch command {
        case .copy:
            OutputService.shared.copy(capture)
            HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
            if !keepOpen { panel?.dismiss(animated: true) }
        case .save:
            guard let url = saveIfNeeded() else { return }
            HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
            if !keepOpen { panel?.dismiss(animated: true) }
        case .saveAs:
            saveAs(keepOpen: keepOpen)
        case .annotate:
            if case .video(let video, _) = capture.kind {
                AppCoordinator.shared.perform(.editVideo(video, createdAt: capture.createdAt), userInitiated: true)
            } else {
                AppCoordinator.shared.perform(.annotate(capture), userInitiated: true)
            }
            panel?.dismiss(animated: true)
        case .pin:
            guard !capture.isVideo else { return NSSound.beep() }
            AppCoordinator.shared.perform(.pin(capture), userInitiated: true)
            if !keepOpen { panel?.dismiss(animated: true) }
        case .quickLook:
            panel?.showQuickLook()
        case .close:
            panel?.dismiss(animated: true)
        }
    }

    private func saveIfNeeded() -> URL? {
        if let existing = capture.fileURL, FileManager.default.fileExists(atPath: existing.path) { return existing }
        do {
            let url = try OutputService.shared.save(capture)
            capture.fileURL = url
            return url
        } catch {
            HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    private func saveAs(keepOpen: Bool) {
        guard let panel else { return }
        let output = OutputService.shared
        let savePanel = NSSavePanel()
        let fileExtension = capture.mediaURL?.pathExtension ?? SettingsStore.shared.imageFormat.fileExtension
        savePanel.nameFieldStringValue = "\(output.baseName(for: capture)).\(fileExtension)"
        savePanel.directoryURL = SettingsStore.shared.saveFolder
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        panel.isBusy = true
        NSApp.activate()
        savePanel.begin { [weak self] response in
            Task { @MainActor in
                guard let self else { return }
                self.panel?.isBusy = false
                guard response == .OK, let url = savePanel.url else {
                    self.panel?.scheduleAutoClose()
                    return
                }
                do {
                    try? FileManager.default.removeItem(at: url)
                    self.capture.fileURL = try output.save(self.capture, to: url)
                    HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
                    if !keepOpen { self.panel?.dismiss(animated: true) }
                } catch {
                    HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
                }
            }
        }
    }

    private func showInFinder() {
        guard let url = saveIfNeeded() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// The file the Trash command removes: the saved copy, otherwise the recording itself.
    private var trashableURL: URL? {
        let candidate = capture.fileURL ?? capture.mediaURL
        return candidate.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    private func moveToTrash() {
        guard let url = trashableURL else { return }
        NSWorkspace.shared.recycle([url]) { [weak self] _, error in
            Task { @MainActor in
                if error != nil {
                    HUD.show("Couldn't move to Trash", symbol: "exclamationmark.triangle")
                } else {
                    HUD.show("Moved to Trash", symbol: "trash")
                    self?.panel?.dismiss(animated: true, restorable: false)
                }
            }
        }
    }

    private func convertToGIF() {
        panel?.onConvertToGIF?()
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isConverting else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, enabled: Bool = true, alternate: Bool = false, _ handler: @escaping () -> Void) {
            let target = MenuHandler(handler)
            let item = NSMenuItem(title: title, action: #selector(MenuHandler.run), keyEquivalent: key)
            item.target = target
            item.representedObject = target
            item.keyEquivalentModifierMask = modifiers
            item.isEnabled = enabled
            item.isAlternate = alternate
            menu.addItem(item)
        }
        add("Copy", key: "c") { [weak self] in self?.perform(.copy, keepOpen: false) }
        add("Copy and Keep Open", key: "c", modifiers: [.command, .option], alternate: true) { [weak self] in self?.perform(.copy, keepOpen: true) }
        add("Save", key: "s") { [weak self] in self?.perform(.save, keepOpen: false) }
        add("Save As…", key: "s", modifiers: [.command, .shift]) { [weak self] in self?.perform(.saveAs, keepOpen: false) }
        menu.addItem(.separator())
        if capture.isVideo {
            if !capture.isGIF {
                add("Convert to GIF") { [weak self] in self?.convertToGIF() }
            }
            add("Trim and Export\u{2026}", key: "e") { [weak self] in self?.perform(.annotate, keepOpen: false) }
        } else {
            add("Annotate", key: "e") { [weak self] in self?.perform(.annotate, keepOpen: false) }
            add("Pin to Screen", key: "p") { [weak self] in self?.perform(.pin, keepOpen: false) }
        }
        add("Quick Look", key: " ", modifiers: []) { [weak self] in self?.perform(.quickLook, keepOpen: false) }
        add("Show in Finder") { [weak self] in self?.showInFinder() }
        menu.addItem(.separator())
        add("Move to Trash", enabled: trashableURL != nil) { [weak self] in self?.moveToTrash() }
        menu.addItem(.separator())
        add("Close", key: "\u{1b}", modifiers: []) { [weak self] in self?.perform(.close, keepOpen: false) }
        add("Close All") { [weak self] in self?.panel?.onCloseAll?() }
        return menu
    }

    #if DEBUG
    var debugMenuTitles: [String] {
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let menu = menu(for: event) else { return [] }
        return menu.items.map { $0.isSeparatorItem ? "—" : "\($0.title)\($0.isEnabled ? "" : " (disabled)")\($0.isAlternate ? " (alt)" : "")" }
    }
    #endif

    private func updateAccessibilityActions() {
        var actions = [
            NSAccessibilityCustomAction(name: "Copy") { [weak self] in self?.perform(.copy, keepOpen: false); return true },
            NSAccessibilityCustomAction(name: "Save") { [weak self] in self?.perform(.save, keepOpen: false); return true },
        ]
        if capture.isVideo {
            actions.append(NSAccessibilityCustomAction(name: "Trim and Export") { [weak self] in self?.perform(.annotate, keepOpen: false); return true })
        } else {
            actions.append(NSAccessibilityCustomAction(name: "Annotate") { [weak self] in self?.perform(.annotate, keepOpen: false); return true })
            actions.append(NSAccessibilityCustomAction(name: "Pin to Screen") { [weak self] in self?.perform(.pin, keepOpen: false); return true })
        }
        actions.append(NSAccessibilityCustomAction(name: "Close") { [weak self] in self?.perform(.close, keepOpen: false); return true })
        setAccessibilityCustomActions(actions)
    }

    // MARK: GIF conversion

    func showProgress(_ value: Double) {
        isConverting = true
        progressCover.isHidden = false
        progressCover.progress = value
        durationBadge.isHidden = true
        refreshControls(animated: false)
    }

    func finishConversion(with converted: Capture) {
        capture = converted
        isConverting = false
        progressCover.isHidden = true
        durationBadge.set(text: "GIF", symbol: nil)
        durationBadge.isHidden = false
        buildControls()
        updateAccessibilityActions()
        needsLayout = true
        refreshControls(animated: true)
    }

    func failConversion() {
        isConverting = false
        progressCover.isHidden = true
        durationBadge.isHidden = durationBadge.text.isEmpty
        refreshControls(animated: true)
    }
}

final class MenuHandler: NSObject {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() {
        handler()
    }
}
