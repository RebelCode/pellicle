/// One action a capture shortcut asks for in place of the after-capture settings.
public enum AfterCaptureAction: String, CaseIterable, Sendable {
    case copy, save, annotate, pin
}

/// What happens to a finished capture.
public struct AfterCapturePlan: Equatable, Sendable {
    public var showQuickAccess = false
    public var copy = false
    public var save = false
    public var annotate = false
    public var pin = false

    /// The after-capture settings, or only `override` when the capture asked for one action.
    /// Recordings never open the editor or a pin.
    public init(showQuickAccess: Bool, copy: Bool, save: Bool, annotate: Bool, override: AfterCaptureAction? = nil, isVideo: Bool = false) {
        if let override {
            switch override {
            case .copy: self.copy = true
            case .save: self.save = true
            case .annotate: self.annotate = !isVideo
            case .pin: self.pin = !isVideo
            }
        } else {
            self.showQuickAccess = showQuickAccess
            self.copy = copy
            self.save = save
            self.annotate = annotate && !isVideo
        }
    }

    public init(showQuickAccess: Bool = false, copy: Bool = false, save: Bool = false, annotate: Bool = false, pin: Bool = false) {
        self.showQuickAccess = showQuickAccess
        self.copy = copy
        self.save = save
        self.annotate = annotate
        self.pin = pin
    }
}
