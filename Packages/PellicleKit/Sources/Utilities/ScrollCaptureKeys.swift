/// The keys a scrolling capture answers while its bar is up, whichever app is in front.
public enum ScrollCaptureKey: Sendable {
    case confirm
    case cancel
}

public enum ScrollCaptureStage: Sendable {
    case ready
    case capturing
    case autoScrolling
    case finishing
}

public enum ScrollCaptureCommand: Equatable, Sendable {
    case start
    case done
    case cancel

    /// Return starts a capture that's ready and finishes one under way; Escape cancels until it's saving.
    public init?(key: ScrollCaptureKey, stage: ScrollCaptureStage) {
        switch (key, stage) {
        case (_, .finishing): return nil
        case (.cancel, _): self = .cancel
        case (.confirm, .ready): self = .start
        case (.confirm, .capturing), (.confirm, .autoScrolling): self = .done
        }
    }
}
