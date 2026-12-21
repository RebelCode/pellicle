import CoreGraphics
import Recording
import Testing

struct KeystrokeLayoutTests {
    private let area = CGRect(x: 100, y: 50, width: 960, height: 600)
    private let pill = CGSize(width: 200, height: 60)

    @Test func sizeScalesOnTopOfTheAreaFit() {
        #expect(KeystrokeLayout.scale(areaWidth: 960, size: .medium) == 1)
        #expect(KeystrokeLayout.scale(areaWidth: 960, size: .large) == 1.3)
        #expect(abs(KeystrokeLayout.scale(areaWidth: 300, size: .small) - 0.62 * 0.78) < 0.0001)
    }

    @Test func bandSitsAtTheChosenEdge() {
        let bottom = KeystrokeLayout.band(in: area, scale: 1, position: .bottomRight)
        #expect(bottom.minY == area.minY && bottom.height == 132)
        let top = KeystrokeLayout.band(in: area, scale: 1, position: .top)
        #expect(top.maxY == area.maxY && top.height == 132)
    }

    @Test func bandNeverOutgrowsTheArea() {
        let short = CGRect(x: 0, y: 0, width: 960, height: 90)
        #expect(KeystrokeLayout.band(in: short, scale: 1.3, position: .bottom).height == 90)
    }

    @Test func pillFollowsThePosition() {
        let band = CGRect(x: 0, y: 0, width: 960, height: 132)
        let centre = KeystrokeLayout.origin(pill: pill, in: band, position: .bottom, edge: 26, inset: 16)
        #expect(centre == CGPoint(x: 380, y: 26))
        let left = KeystrokeLayout.origin(pill: pill, in: band, position: .bottomLeft, edge: 26, inset: 16)
        #expect(left.x == 16)
        let right = KeystrokeLayout.origin(pill: pill, in: band, position: .topRight, edge: 26, inset: 16)
        #expect(right.x == CGFloat(744))
        #expect(right.y == CGFloat(46))
    }

    @Test func everyPositionKeepsThePillInsideTheBand() {
        let band = CGRect(x: 40, y: 500, width: 700, height: 132)
        for position in KeystrokePosition.allCases {
            let origin = KeystrokeLayout.origin(pill: pill, in: band, position: position, edge: 20, inset: 16)
            #expect(band.contains(CGRect(origin: origin, size: pill)), "\(position)")
        }
    }
}
