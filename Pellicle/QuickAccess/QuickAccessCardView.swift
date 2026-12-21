import AppKit
import CoreImage
import OSLog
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
    private(set) var isUploading = false
    /// Converting to GIF or uploading: the card holds still and takes no other actions.
    var isBusy: Bool { isConverting || isUploading }
    private(set) var thumbnail: NSImage?
    /// Newest card in a stack of two or more, marked with an accent dot while the card is at rest.
    private(set) var isNewest = false
    private let forceHover: Bool

    private let radius = Design.Radius.md
    private let ambientShadow = CALayer()
    private let contactShadow = CALayer()
    /// Frosted card surface, seen through transparent captures such as window shots without a background.
    private let material = NSVisualEffectView()
    private let media = NSView()
    private let clip = CALayer()
    private let backdrop = CALayer()
    private let imageLayer = CALayer()
    /// Blur and scrim sit over the capture only while it converts; on hover, two edge gradients keep the
    /// corner controls legible and leave the capture itself sharp.
    private let blurLayer = CALayer()
    private let scrim = CALayer()
    private let topScrim = CAGradientLayer()
    private let bottomScrim = CAGradientLayer()
    private let border = CALayer()

    private let controls = NSView()
    /// What the capture is, in plain type on the bottom edge while the controls show: pixel size, length or GIF.
    private let caption = NSTextField(labelWithString: "")
    private let durationBadge = InfoBadge()
    private lazy var progressCover = ProgressCover { [weak self] in
        guard let self else { return }
        if isUploading {
            UploadController.shared.cancel(capture.id)
        } else {
            panel?.onCancelConversion?()
        }
    }
    private let swipeHint = SwipeHint()
    private let newestDot = NewestDot()
    private var contentPixelSize = CGSize.zero
    private var videoLength: String?
    private var mouseDownPoint: NSPoint?
    private var hoverTracking: NSTrackingArea?

    private static let edgeScrimHeight: CGFloat = 40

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
        addSubview(durationBadge)
        addSubview(newestDot)
        newestDot.alphaValue = 0
        addSubview(swipeHint)
        addSubview(progressCover)
        progressCover.isHidden = true
        durationBadge.isHidden = true
        if capture.isGIF {
            durationBadge.set(text: "GIF", symbol: nil)
            setCaption("GIF")
        }
        if capture.image != nil { setImageCaption() }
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
        Design.Floating.ambientShadow.apply(to: ambientShadow)
        Design.Floating.contactShadow.apply(to: contactShadow)

        material.material = Design.Floating.material
        material.blendingMode = Design.Floating.blending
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
        let shade = NSColor(white: 0, alpha: 0.32).cgColor
        let clear = NSColor(white: 0, alpha: 0).cgColor
        topScrim.colors = [clear, shade]
        // Deeper at the bottom edge, where the caption sits on the capture.
        bottomScrim.colors = [NSColor(white: 0, alpha: 0.5).cgColor, NSColor(white: 0, alpha: 0.2).cgColor, clear]
        bottomScrim.locations = [0, 0.5, 1]
        for gradient in [topScrim, bottomScrim] {
            gradient.startPoint = CGPoint(x: 0.5, y: 0)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            gradient.opacity = 0
        }
        for sublayer in [backdrop, imageLayer, blurLayer, scrim, topScrim, bottomScrim] {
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

    private func updateBorder() {
        border.borderWidth = Design.CaptureEdge.width(backingScale: window?.backingScaleFactor ?? 2)
        border.borderColor = Design.CaptureEdge.color(for: effectiveAppearance).cgColor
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
        let scrimHeight = min(Self.edgeScrimHeight, local.height / 2)
        topScrim.frame = CGRect(x: 0, y: local.maxY - scrimHeight, width: local.width, height: scrimHeight)
        bottomScrim.frame = CGRect(x: 0, y: 0, width: local.width, height: scrimHeight)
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
        durationBadge.setFrameOrigin(NSPoint(
            x: card.maxX - QuickAccessButton.cornerInset - durationBadge.frame.width,
            y: card.minY + QuickAccessButton.cornerInset + ((QuickAccessButton.cornerSize - InfoBadge.height) / 2).rounded()
        ))
        // Centred where the Pin or GIF button appears, so the dot hands over to it on hover.
        let corner = QuickAccessButton.cornerInset + QuickAccessButton.cornerSize / 2
        newestDot.setFrameOrigin(NSPoint(
            x: (card.maxX - corner - NewestDot.size / 2).rounded(), y: (card.maxY - corner - NewestDot.size / 2).rounded()
        ))
    }

    func setNewest(_ newest: Bool, animated: Bool) {
        guard newest != isNewest else { return }
        isNewest = newest
        refreshControls(animated: animated)
    }

    func endHover() {
        guard isHovering, !forceHover else { return }
        setHover(false, animated: false)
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
        if let duration {
            let total = Int(duration.rounded())
            let length = String(format: "%d:%02d", total / 60, total % 60)
            videoLength = length
            if capture.isGIF {
                setCaption("GIF", detail: length)
            } else {
                durationBadge.set(text: length, symbol: "video.fill")
                setCaption(length)
            }
        }
        durationBadge.isHidden = isConverting || (!capture.isGIF && duration == nil)
        needsLayout = true
    }

    // MARK: Controls

    private var closeButton: QuickAccessButton?
    private var cornerButtons: [(QuickAccessButton, Corner)] = []
    private var pills: [QuickAccessButton] = []

    /// bottomRightInner sits just left of the bottom-right button.
    private enum Corner { case topLeft, topRight, bottomRight, bottomRightInner }

    private func setImageCaption() {
        guard let image = capture.image else { return }
        let pointWidth = CGFloat(image.width) / capture.scale
        setCaption(Dimensions.pixels(image.width, image.height), detail: Dimensions.scaleSuffix(pixelWidth: image.width, pointWidth: pointWidth))
    }

    private func setCaption(_ text: String, detail: String? = nil) {
        let font = Design.Typography.caption.nsFont
        let title = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.95)])
        if let detail {
            title.append(NSAttributedString(string: " \(detail)", attributes: [.font: font, .foregroundColor: NSColor(white: 1, alpha: 0.62)]))
        }
        caption.attributedStringValue = title
        caption.sizeToFit()
        needsLayout = true
    }

    private func buildControls() {
        controls.subviews.forEach { $0.removeFromSuperview() }
        controls.wantsLayer = true
        if controls.superview == nil { addSubview(controls) }
        cornerButtons = [(QuickAccessButton(symbol: Design.Symbol.close, help: "Close") { [weak self] in self?.perform(.close, keepOpen: false) }, .topLeft)]
        if capture.isVideo {
            if !capture.isGIF {
                cornerButtons.append((QuickAccessButton(text: "GIF", help: "Convert to GIF") { [weak self] in self?.convertToGIF() }, .topRight))
            }
            cornerButtons.append((QuickAccessButton(symbol: Design.Symbol.editVideo, help: "Edit Video") { [weak self] in self?.perform(.annotate, keepOpen: false) }, .bottomRight))
        } else {
            cornerButtons.append((QuickAccessButton(symbol: Design.Symbol.pin, help: "Pin to Screen") { [weak self] in self?.perform(.pin, keepOpen: false) }, .topRight))
            cornerButtons.append((QuickAccessButton(symbol: Design.Symbol.annotate, help: "Annotate") { [weak self] in self?.perform(.annotate, keepOpen: false) }, .bottomRight))
        }
        let share = QuickAccessButton(symbol: Design.Symbol.share, help: "Share") { [weak self] in self?.share() }
        shareButton = share
        cornerButtons.append((share, .bottomRightInner))
        pills = [
            QuickAccessButton(title: "Copy", help: "Copy to Clipboard. Option-click to keep the thumbnail open.") { [weak self] in
                self?.perform(.copy, keepOpen: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
            },
            QuickAccessButton(title: "Save", help: "Save to Folder") { [weak self] in
                self?.perform(.save, keepOpen: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
            },
        ]
        cornerButtons.forEach { controls.addSubview($0.0) }
        pills.forEach { controls.addSubview($0) }
        caption.wantsLayer = true
        caption.shadow = Self.captionShadow
        controls.addSubview(caption)
        layoutControls()
    }

    /// A soft halo that keeps the caption legible where the capture is light under the bottom shade.
    private static var captionShadow: NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.5)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = .zero
        return shadow
    }

    private func layoutControls() {
        let bounds = controls.bounds
        let inset = QuickAccessButton.cornerInset
        for (button, corner) in cornerButtons {
            let size = button.frame.size
            let origin: NSPoint
            switch corner {
            case .topLeft: origin = NSPoint(x: inset, y: bounds.maxY - inset - size.height)
            case .topRight: origin = NSPoint(x: bounds.maxX - inset - size.width, y: bounds.maxY - inset - size.height)
            case .bottomRight: origin = NSPoint(x: bounds.maxX - inset - size.width, y: inset)
            case .bottomRightInner: origin = NSPoint(x: bounds.maxX - inset - QuickAccessButton.cornerSize - Design.Space.xs - size.width, y: inset)
            }
            button.setFrameOrigin(origin)
        }
        // Bottom left, on the centre line of the corner button beside it, and only when it clears that button.
        let captionX = inset + Design.Space.xxs / 2
        let bottomButtons = cornerButtons.filter { $0.1 == .bottomRight || $0.1 == .bottomRightInner }.count
        let bottomRow = CGFloat(bottomButtons) * QuickAccessButton.cornerSize + CGFloat(max(bottomButtons - 1, 0)) * Design.Space.xs
        let captionRoom = bounds.width - captionX - inset - bottomRow - Design.Space.sm
        caption.setFrameOrigin(NSPoint(x: captionX, y: (inset + (QuickAccessButton.cornerSize - caption.frame.height) / 2).rounded()))
        caption.isHidden = caption.frame.width > captionRoom
        let gap = Design.Space.sm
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
        let visible = isHovering && !isBusy
        controls.isHidden = isBusy
        let duration = animated ? (visible ? Motion.hover : Motion.layout) : 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        CATransaction.setDisableActions(!animated)
        blurLayer.opacity = isBusy ? 1 : 0
        scrim.opacity = isBusy ? 0.45 : 0
        topScrim.opacity = visible ? 1 : 0
        bottomScrim.opacity = visible ? 1 : 0
        CATransaction.commit()
        let alpha: CGFloat = visible ? 1 : 0
        // The rest-state badge hands over to the caption, which says the same thing in the controls' layer.
        let dotAlpha: CGFloat = isNewest && !visible && !isBusy ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                controls.animator().alphaValue = alpha
                durationBadge.animator().alphaValue = 1 - alpha
                newestDot.animator().alphaValue = dotAlpha
            }
        } else {
            controls.alphaValue = alpha
            durationBadge.alphaValue = 1 - alpha
            newestDot.alphaValue = dotAlpha
        }
    }

    func showSwipeHint(progress: CGFloat, armed: Bool) {
        swipeHint.update(progress: progress, armed: armed)
        guard isHovering, !isBusy else { return }
        controls.alphaValue = max(0, 1 - progress * 2)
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
        guard !isBusy || command == .close else { return }
        switch command {
        case .copy:
            OutputService.shared.copy(capture)
            HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
            if !keepOpen { panel?.dismiss(animated: true) }
        case .copyText:
            // The card stays: reading the text can come back empty, and the image is still wanted then.
            guard let image = capture.image else { return NSSound.beep() }
            Task { await TextCaptureController.shared.recognize(image: image) }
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
        if let url = saveForSaveAll() { return url }
        HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
        return nil
    }

    /// Saves to the capture folder unless the card already has its file; reports nothing itself.
    func saveForSaveAll() -> URL? {
        if let existing = capture.fileURL, FileManager.default.fileExists(atPath: existing.path) { return existing }
        do {
            let url = try OutputService.shared.save(capture)
            capture.fileURL = url
            return url
        } catch {
            Logger.pellicle.error("Quick Access save failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Replaces a Retina capture with one pixel per point. The result is a capture of its own: a file saved
    /// before, and History's copy, keep the full resolution.
    private func scaleToOneX() {
        guard let image = capture.image,
              let size = RetinaScaling.oneXPixelSize(width: image.width, height: image.height, scale: capture.scale),
              let scaled = Self.resample(image, width: size.width, height: size.height) else { return NSSound.beep() }
        var replacement = Capture(kind: .image(scaled, scale: 1), sourceRect: capture.sourceRect, createdAt: capture.createdAt)
        replacement.isWindow = capture.isWindow
        capture = replacement
        contentPixelSize = CGSize(width: scaled.width, height: scaled.height)
        setThumbnail(scaled.thumbnail(maxPixelSize: Int(max(QuickAccessSize.large.maximum.width, QuickAccessSize.large.maximum.height) * 2)))
        setImageCaption()
        HUD.show("Scaled to 1x, \(Dimensions.pixels(scaled.width, scaled.height))", symbol: "arrow.down.right.and.arrow.up.left")
    }

    private static func resample(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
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
        guard Warnings.confirm(
            .moveToTrash, message: "Move “\(url.lastPathComponent)” to the Trash?",
            detail: "You can put it back from the Trash in the Finder.", action: "Move to Trash"
        ) else { return }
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

    private var shareButton: QuickAccessButton?

    /// The Share menu under its button. The card holds still while it's open, so it can't close under the menu.
    private func share() {
        guard let shareButton, let url = shareableURL() else { return }
        panel?.isBusy = true
        Sharing.show([url], from: shareButton, upload: { [weak self] in self?.upload() }) { [weak self] in
            self?.panel?.isBusy = false
            self?.panel?.scheduleAutoClose()
        }
    }

    private func shareableURL() -> URL? {
        do {
            return try OutputService.shared.fileForDragging(capture)
        } catch {
            HUD.show("Couldn't prepare the file", symbol: "exclamationmark.triangle")
            return nil
        }
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isBusy else { return nil }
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
        add("Upload and Copy Link", key: "u") { [weak self] in self?.upload() }
        if let url = try? OutputService.shared.fileForDragging(capture) {
            menu.addItem(Sharing.menuItem(for: [url]) { [weak self] in self?.upload() })
        }
        menu.addItem(.separator())
        if capture.isVideo {
            if !capture.isGIF {
                add("Convert to GIF") { [weak self] in self?.convertToGIF() }
            }
            add("Edit Video\u{2026}", key: "e") { [weak self] in self?.perform(.annotate, keepOpen: false) }
        } else {
            add("Annotate", key: "e") { [weak self] in self?.perform(.annotate, keepOpen: false) }
            add("Pin to Screen", key: "p") { [weak self] in self?.perform(.pin, keepOpen: false) }
            add("Copy Text", key: "t") { [weak self] in self?.perform(.copyText, keepOpen: true) }
            if let image = capture.image, RetinaScaling.oneXPixelSize(width: image.width, height: image.height, scale: capture.scale) != nil {
                add("Scale Down to 1x") { [weak self] in self?.scaleToOneX() }
            }
        }
        add("Quick Look", key: " ", modifiers: []) { [weak self] in self?.perform(.quickLook, keepOpen: false) }
        add("Show in Finder") { [weak self] in self?.showInFinder() }
        menu.addItem(.separator())
        add("Move to Trash", enabled: trashableURL != nil) { [weak self] in self?.moveToTrash() }
        menu.addItem(.separator())
        let stacked = QuickAccessController.shared.count > 1
        if stacked {
            add("Save All") { [weak self] in self?.panel?.onSaveAll?() }
        }
        add(stacked ? "Hide All" : "Hide") { QuickAccessController.shared.toggleHidden() }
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

    /// Runs a context menu item by title, the way choosing it would; nil when the menu has no such item.
    func debugMenuItem(_ title: String) -> NSMenuItem? {
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
        return menu(for: event)?.items.first { $0.title == title }
    }
    #endif

    private func updateAccessibilityActions() {
        var actions = [
            NSAccessibilityCustomAction(name: "Copy") { [weak self] in self?.perform(.copy, keepOpen: false); return true },
            NSAccessibilityCustomAction(name: "Save") { [weak self] in self?.perform(.save, keepOpen: false); return true },
            NSAccessibilityCustomAction(name: "Upload and Copy Link") { [weak self] in self?.upload(); return true },
        ]
        if capture.isVideo {
            actions.append(NSAccessibilityCustomAction(name: "Edit Video") { [weak self] in self?.perform(.annotate, keepOpen: false); return true })
        } else {
            actions.append(NSAccessibilityCustomAction(name: "Annotate") { [weak self] in self?.perform(.annotate, keepOpen: false); return true })
            actions.append(NSAccessibilityCustomAction(name: "Pin to Screen") { [weak self] in self?.perform(.pin, keepOpen: false); return true })
            actions.append(NSAccessibilityCustomAction(name: "Copy Text") { [weak self] in self?.perform(.copyText, keepOpen: true); return true })
        }
        actions.append(NSAccessibilityCustomAction(name: "Close") { [weak self] in self?.perform(.close, keepOpen: false); return true })
        setAccessibilityCustomActions(actions)
    }

    // MARK: Upload

    /// Uploads the capture and copies its link; the card closes once that's done.
    func upload() {
        guard !isBusy else { return }
        UploadController.shared.upload(card: self, dismissWhenDone: true)
    }

    func beginUpload() {
        isUploading = true
        progressCover.setTitle("Uploading", cancelHelp: "Cancel Upload")
        progressCover.progress = 0
        progressCover.isHidden = false
        durationBadge.isHidden = true
        refreshControls(animated: false)
    }

    func showUploadProgress(_ value: Double) {
        guard isUploading else { return }
        progressCover.progress = value
    }

    func endUpload() {
        isUploading = false
        progressCover.isHidden = true
        durationBadge.isHidden = durationBadge.text.isEmpty
        refreshControls(animated: true)
    }

    #if DEBUG
    var debugProgressShown: (title: String, progress: Double)? {
        progressCover.isHidden ? nil : (progressCover.debugTitle, progressCover.progress)
    }
    #endif

    // MARK: GIF conversion

    func showProgress(_ value: Double) {
        isConverting = true
        progressCover.setTitle("Converting to GIF", cancelHelp: "Cancel Conversion")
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
        setCaption("GIF", detail: videoLength)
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
