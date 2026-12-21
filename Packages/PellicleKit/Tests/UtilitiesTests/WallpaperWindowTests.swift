import CoreGraphics
import Testing
import Utilities

struct WallpaperWindowTests {
    private let icon = -2_147_483_603
    private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func picksThePictureAboveTheBackstop() {
        let windows = [
            WallpaperWindow.Candidate(id: 1, layer: -2_147_483_626, frame: display),
            WallpaperWindow.Candidate(id: 2, layer: -2_147_483_624, frame: display),
            WallpaperWindow.Candidate(id: 3, layer: icon, frame: display),
            WallpaperWindow.Candidate(id: 4, layer: -2_147_483_601, frame: CGRect(x: 20, y: 40, width: 180, height: 180)),
            WallpaperWindow.Candidate(id: 5, layer: 0, frame: display),
        ]
        #expect(WallpaperWindow.pick(windows, displayFrame: display, iconLayer: icon) == 2)
    }

    @Test func skipsHiddenAndPartialWindowsAndOtherDisplays() {
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let windows = [
            WallpaperWindow.Candidate(id: 1, layer: -2_147_483_624, frame: display, isOnScreen: false),
            WallpaperWindow.Candidate(id: 2, layer: -2_147_483_624, frame: CGRect(x: 0, y: 0, width: 1512, height: 83)),
            WallpaperWindow.Candidate(id: 3, layer: -2_147_483_624, frame: second),
            WallpaperWindow.Candidate(id: 4, layer: -2_147_483_626, frame: display),
        ]
        #expect(WallpaperWindow.pick(windows, displayFrame: display, iconLayer: icon) == 4)
        #expect(WallpaperWindow.pick(windows, displayFrame: second, iconLayer: icon) == 3)
    }

    @Test func nothingMatchingIsNil() {
        #expect(WallpaperWindow.pick([], displayFrame: display, iconLayer: icon) == nil)
        let icons = [WallpaperWindow.Candidate(id: 9, layer: icon, frame: display)]
        #expect(WallpaperWindow.pick(icons, displayFrame: display, iconLayer: icon) == nil)
    }
}
