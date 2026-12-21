import Annotation
import Foundation
import Testing

struct PresetRelocationTests {
    @Test func pictureBackgroundsMoveIntoTheNewFolderAndTheRestStay() {
        var picture = BeautifyStyle()
        picture.background = .image(URL(fileURLWithPath: "/Volumes/Data/someone/Library/Application Support/Pellicle/Backgrounds/abc.png"))
        var solid = BeautifyStyle()
        solid.background = .solid(RGBAColor(hex: 0xFF0000))
        var library = BeautifyPresetLibrary()
        let first = library.save(picture, named: "Picture")
        library.save(solid, named: "Solid")
        let folder = URL(fileURLWithPath: "/Volumes/Data/other/Library/Application Support/Pellicle/Backgrounds", isDirectory: true)
        let moved = library.relocatingPictures(to: folder)
        #expect(moved.presets.count == 2)
        #expect(moved.defaultID == first.id)
        #expect(moved.presets[0].style.background == .image(folder.appendingPathComponent("abc.png")))
        #expect(moved.presets[1].style == library.presets[1].style)
        #expect(moved.presets.map(\.name) == ["Picture", "Solid"])
    }
}
