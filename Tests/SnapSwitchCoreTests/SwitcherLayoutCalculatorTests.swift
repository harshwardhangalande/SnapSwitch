import CoreGraphics
import Testing
@testable import SnapSwitchCore

@Suite("SwitcherLayoutCalculator")
struct SwitcherLayoutCalculatorTests {
    @Test("Default config enables live window previews and quick-tap grace delay")
    func defaultDisplayModeIsThumbnails() {
        #expect(SwitcherConfig.default.displayMode == .thumbnails)
        #expect(SwitcherConfig.default.apparitionDelayMs == 120)
    }

    @Test("Variable-aspect grid packs rows cleanly and centers the final row")
    func variableAspectGridAndCenteredLastRow() {
        let bounds: [CGRect] = [
            CGRect(x: 0, y: 0, width: 620, height: 600),   // narrow square-ish
            CGRect(x: 0, y: 0, width: 740, height: 620),
            CGRect(x: 0, y: 0, width: 920, height: 500),   // wide
            CGRect(x: 0, y: 0, width: 1440, height: 900),  // fullscreen 16:10
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: 0, width: 1440, height: 900)   // wraps to row 1 centered
        ]
        let geom = SwitcherLayoutCalculator.calculate(
            windowBounds: bounds,
            displayMode: .thumbnails,
            maxPanelWidth: 1260,
            showFooter: false
        )
        #expect(geom.itemFrames.count == 7)
        #expect(geom.itemFrames[0].width < geom.itemFrames[3].width)
        // Item 6 is on row 1 and horizontally centered within documentSize.width.
        #expect(geom.itemFrames[6].minY > geom.itemFrames[0].maxY)
        let centerDelta = abs(geom.itemFrames[6].midX - geom.documentSize.width / 2.0)
        #expect(centerDelta <= 2.0)
    }

    @Test("2D arrow navigation moves up/down by closest horizontal center and left/right sequentially")
    func directionalNavigation2D() {
        // Row 0: 6 items; Row 1: 1 centered item (index 6)
        let bounds = Array(repeating: CGRect(x: 0, y: 0, width: 1440, height: 900), count: 7)
        let geom = SwitcherLayoutCalculator.calculate(
            windowBounds: bounds,
            displayMode: .thumbnails,
            maxPanelWidth: 1260,
            showFooter: false
        )

        #expect(SwitcherLayoutCalculator.nextIndex(from: 0, direction: .right, frames: geom.itemFrames, displayMode: .thumbnails) == 1)
        #expect(SwitcherLayoutCalculator.nextIndex(from: 0, direction: .left, frames: geom.itemFrames, displayMode: .thumbnails) == 6)
        #expect(SwitcherLayoutCalculator.nextIndex(from: 2, direction: .down, frames: geom.itemFrames, displayMode: .thumbnails) == 6)
        let backUp = SwitcherLayoutCalculator.nextIndex(from: 6, direction: .up, frames: geom.itemFrames, displayMode: .thumbnails)
        #expect(backUp == 2 || backUp == 3)
    }

    @Test("Footer reserves space cleanly without overlapping scroll area")
    func footerGeometry() {
        let geom = SwitcherLayoutCalculator.calculate(
            windowBounds: [CGRect(x: 0, y: 0, width: 1440, height: 900)],
            displayMode: .thumbnails,
            maxPanelWidth: 1260,
            showFooter: true
        )
        #expect(geom.footerFrame != nil)
        if let footer = geom.footerFrame {
            #expect(geom.scrollFrame.minY > footer.maxY)
        }
    }
}
