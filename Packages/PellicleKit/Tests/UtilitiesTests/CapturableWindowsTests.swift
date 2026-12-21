import Testing
@testable import Utilities

struct CapturableWindowsTests {
    @Test func windowsPanelsAndMenusAreCapturable() {
        #expect(CapturableWindows.kind(layer: 0) == .window)
        #expect(CapturableWindows.kind(layer: 3) == .panel)
        #expect(CapturableWindows.kind(layer: 8) == .panel)
        #expect(CapturableWindows.kind(layer: 101) == .menu)
    }

    @Test func systemLayersAreNot() {
        for layer in [-2147483603, -1, 20, 24, 25, 102, 200, 1000, 2147483630] {
            #expect(CapturableWindows.kind(layer: layer) == nil, "layer \(layer)")
        }
    }

    private let finder: Int32 = 10, center: Int32 = 20, other: Int32 = 30
    private var windows: [CapturableWindows.Window] {
        [
            .init(id: 1, owner: finder, layer: -2147483603), // desktop icons
            .init(id: 2, owner: finder, layer: 0), // a Finder window
            .init(id: 3, owner: center, layer: -2147483601), // a desktop widget
            .init(id: 4, owner: center, layer: 23), // a notification banner
            .init(id: 5, owner: other, layer: 0),
        ]
    }

    @Test func nothingHiddenExcludesNothing() {
        let exclusion = CapturableWindows.exclusion(windows: windows, finder: finder, notificationCenter: center, hideDesktop: false, hideNotifications: false)
        #expect(exclusion == CapturableWindows.Exclusion())
    }

    @Test func hidingTheDesktopTakesIconsAndWidgetsKeepingWindowsAndBanners() {
        let exclusion = CapturableWindows.exclusion(windows: windows, finder: finder, notificationCenter: center, hideDesktop: true, hideNotifications: false)
        #expect(exclusion.apps == [finder, center])
        #expect(exclusion.keptWindows == [2, 4])
    }

    @Test func hidingNotificationsKeepsTheWidgets() {
        let exclusion = CapturableWindows.exclusion(windows: windows, finder: finder, notificationCenter: center, hideDesktop: false, hideNotifications: true)
        #expect(exclusion.apps == [center])
        #expect(exclusion.keptWindows == [3])
    }

    @Test func hidingBothKeepsOnlyFinderWindows() {
        let exclusion = CapturableWindows.exclusion(windows: windows, finder: finder, notificationCenter: center, hideDesktop: true, hideNotifications: true)
        #expect(exclusion.apps == [finder, center])
        #expect(exclusion.keptWindows == [2])
    }

    @Test func aMissingProcessIsSkipped() {
        let exclusion = CapturableWindows.exclusion(windows: windows, finder: nil, notificationCenter: nil, hideDesktop: true, hideNotifications: true)
        #expect(exclusion == CapturableWindows.Exclusion())
    }
}
