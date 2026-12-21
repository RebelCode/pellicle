/// One action a capture shortcut asks for in place of the after-capture settings.
public enum AfterCaptureAction: String, CaseIterable, Sendable {
    case copy, save, annotate, pin, upload
}

/// The after-capture settings for one kind of capture. Recordings ignore annotate and pin.
public struct AfterCaptureChoices: Equatable, Sendable {
    public var showQuickAccess: Bool
    public var copy: Bool
    public var save: Bool
    public var annotate: Bool
    public var pin: Bool
    /// Upload to the person's own storage and copy the link.
    public var upload: Bool

    public init(showQuickAccess: Bool = false, copy: Bool = false, save: Bool = false, annotate: Bool = false, pin: Bool = false, upload: Bool = false) {
        self.showQuickAccess = showQuickAccess
        self.copy = copy
        self.save = save
        self.annotate = annotate
        self.pin = pin
        self.upload = upload
    }

    /// True when the capture would go nowhere: no thumbnail, no copy, no file, no editor, no pin and no upload.
    public var keepsNothing: Bool {
        !showQuickAccess && !copy && !save && !annotate && !pin && !upload
    }
}

/// What happens to a finished capture.
public struct AfterCapturePlan: Equatable, Sendable {
    public var showQuickAccess = false
    public var copy = false
    public var save = false
    public var annotate = false
    public var pin = false
    public var upload = false

    /// The after-capture settings, or only `override` when the capture asked for one action.
    /// Recordings never open the editor or a pin.
    public init(showQuickAccess: Bool, copy: Bool, save: Bool, annotate: Bool, override: AfterCaptureAction? = nil, isVideo: Bool = false) {
        if let override {
            switch override {
            case .copy: self.copy = true
            case .save: self.save = true
            case .annotate: self.annotate = !isVideo
            case .pin: self.pin = !isVideo
            case .upload: self.upload = true
            }
        } else {
            self.showQuickAccess = showQuickAccess
            self.copy = copy
            self.save = save
            self.annotate = annotate && !isVideo
        }
    }

    /// The screenshot or the recording settings, whichever fits the capture, or only `override` when the
    /// capture asked for one action. Recordings never open the editor or a pin.
    public init(screenshot: AfterCaptureChoices, recording: AfterCaptureChoices, override: AfterCaptureAction? = nil, isVideo: Bool) {
        if let override {
            self = AfterCapturePlan(showQuickAccess: false, copy: false, save: false, annotate: false, override: override, isVideo: isVideo)
            return
        }
        let choices = isVideo ? recording : screenshot
        self.showQuickAccess = choices.showQuickAccess
        self.copy = choices.copy
        self.save = choices.save
        self.annotate = choices.annotate && !isVideo
        self.pin = choices.pin && !isVideo
        self.upload = choices.upload
    }

    public init(showQuickAccess: Bool = false, copy: Bool = false, save: Bool = false, annotate: Bool = false, pin: Bool = false) {
        self.showQuickAccess = showQuickAccess
        self.copy = copy
        self.save = save
        self.annotate = annotate
        self.pin = pin
    }

    public init(showQuickAccess: Bool = false, copy: Bool = false, save: Bool = false, annotate: Bool = false, pin: Bool = false, upload: Bool) {
        self.init(showQuickAccess: showQuickAccess, copy: copy, save: save, annotate: annotate, pin: pin)
        self.upload = upload
    }
}
