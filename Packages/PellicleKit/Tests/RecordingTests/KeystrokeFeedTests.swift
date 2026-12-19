import Foundation
import Recording
import Testing

struct KeystrokeFeedTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func key(_ code: UInt16, _ base: String, _ typed: String? = nil, _ modifiers: KeyModifiers = []) -> Keystroke {
        Keystroke(keyCode: code, base: base, typed: typed, modifiers: modifiers)
    }

    @Test func capsFollowMenuOrder() {
        let press = key(21, "4", "$", [.command, .shift, .option, .control])
        #expect(press.caps == ["⌃", "⌥", "⇧", "⌘", "4"])
    }

    @Test func specialKeysHaveGlyphs() {
        #expect(key(36, "\r").caps == ["↩"])
        #expect(key(53, "\u{1B}").caps == ["esc"])
        #expect(key(123, "", nil, [.command]).caps == ["⌘", "←"])
        #expect(key(49, " ").caps == ["Space"])
        #expect(key(122, "").caps == ["F1"])
    }

    @Test func shortcutsModeHidesTyping() {
        var feed = KeystrokeFeed(mode: .shortcuts)
        let hidden1 = feed.receive(key(0, "a"), at: start)
        #expect(!hidden1)
        let hidden2 = feed.receive(key(0, "a", "A", [.shift]), at: start)
        #expect(!hidden2)
        let hidden3 = feed.receive(key(49, " "), at: start)
        #expect(!hidden3)
        #expect(feed.display == nil)
        let shown4 = feed.receive(key(1, "s", nil, [.command]), at: start)
        #expect(shown4)
        #expect(feed.display == .keys(["⌘", "S"], count: 1))
        let shown5 = feed.receive(key(36, "\r"), at: start)
        #expect(shown5)
        #expect(feed.display == .keys(["↩"], count: 1))
    }

    @Test func hiddenTypingBreaksARepeat() {
        var feed = KeystrokeFeed(mode: .shortcuts)
        let copy = key(8, "c", nil, [.command])
        feed.receive(copy, at: start)
        feed.receive(key(0, "a"), at: start.addingTimeInterval(0.3))
        feed.receive(copy, at: start.addingTimeInterval(0.6))
        #expect(feed.display == .keys(["⌘", "C"], count: 1))
    }

    @Test func keycapsKeepLettersThatGrowWhenUppercased() {
        #expect(key(27, "ß", nil, [.command]).caps == ["⌘", "ß"])
    }

    @Test func modifierKeysAloneShowNothing() {
        var feed = KeystrokeFeed(mode: .allKeys)
        let hidden6 = feed.receive(key(55, ""), at: start)
        #expect(!hidden6)
        #expect(feed.display == nil)
    }

    @Test func quickRepeatsCount() {
        var feed = KeystrokeFeed(mode: .shortcuts)
        let undo = key(6, "z", nil, [.command])
        feed.receive(undo, at: start)
        feed.receive(undo, at: start.addingTimeInterval(0.5))
        feed.receive(undo, at: start.addingTimeInterval(1.0))
        #expect(feed.display == .keys(["⌘", "Z"], count: 3))
        feed.receive(undo, at: start.addingTimeInterval(3.0))
        #expect(feed.display == .keys(["⌘", "Z"], count: 1))
    }

    @Test func typingBuildsARunOfText() {
        var feed = KeystrokeFeed(mode: .allKeys)
        feed.receive(key(4, "h", "H", [.shift]), at: start)
        feed.receive(key(34, "i"), at: start.addingTimeInterval(0.2))
        feed.receive(key(49, " "), at: start.addingTimeInterval(0.4))
        feed.receive(key(13, "w"), at: start.addingTimeInterval(0.6))
        #expect(feed.display == .text("Hi w"))
        feed.receive(key(51, ""), at: start.addingTimeInterval(0.8))
        #expect(feed.display == .text("Hi "))
    }

    @Test func deletingTheWholeRunShowsTheKey() {
        var feed = KeystrokeFeed(mode: .allKeys)
        feed.receive(key(0, "a"), at: start)
        feed.receive(key(51, ""), at: start.addingTimeInterval(0.1))
        #expect(feed.display == .keys(["⌫"], count: 1))
    }

    @Test func pausedTypingStartsAFreshRun() {
        var feed = KeystrokeFeed(mode: .allKeys)
        feed.receive(key(0, "a"), at: start)
        feed.receive(key(11, "b"), at: start.addingTimeInterval(5))
        #expect(feed.display == .text("b"))
    }

    @Test func shortcutEndsTheRun() {
        var feed = KeystrokeFeed(mode: .allKeys)
        feed.receive(key(0, "a"), at: start)
        feed.receive(key(1, "s", nil, [.command]), at: start.addingTimeInterval(0.1))
        feed.receive(key(11, "b"), at: start.addingTimeInterval(0.2))
        #expect(feed.display == .text("b"))
    }

    @Test func longRunsKeepTheEnd() {
        var feed = KeystrokeFeed(mode: .allKeys)
        for (index, letter) in "abcdefghijklmnopqrstuvwxyz0123".enumerated() {
            feed.receive(key(0, String(letter)), at: start.addingTimeInterval(Double(index) * 0.05))
        }
        guard case .text(let text) = feed.display else { Issue.record("expected text"); return }
        #expect(text.count == KeystrokeFeed.textLimit)
        #expect(text.hasPrefix("…"))
        #expect(text.hasSuffix("0123"))
    }

    @Test func secureInputShowsNothingAndClearsWhatWasShown() {
        for mode in KeystrokeFeed.Mode.allCases {
            var feed = KeystrokeFeed(mode: mode)
            feed.receive(key(1, "s", nil, [.command]), at: start)
            let typed = feed.receive(key(0, "a"), at: start.addingTimeInterval(0.1), secureInput: true)
            #expect(!typed)
            let option = feed.receive(key(0, "a", "å", [.option]), at: start.addingTimeInterval(0.2), secureInput: true)
            #expect(!option)
            #expect(feed.display == nil)
            let after = feed.receive(key(0, "a"), at: start.addingTimeInterval(0.3))
            #expect(after == (mode == .allKeys))
            if mode == .allKeys { #expect(feed.display == .text("a")) }
        }
    }

    @Test func spaceOnItsOwnIsAKey() {
        var feed = KeystrokeFeed(mode: .allKeys)
        feed.receive(key(49, " "), at: start)
        #expect(feed.display == .keys(["Space"], count: 1))
    }
}
