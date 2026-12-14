import CoreGraphics
import Testing

@testable import Tinycast

struct AltTabGridGeometryTests {
    private let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test(arguments: [AltTabAppearanceStyle.thumbnails, .titles, .appIcons])
    func panelFitsWithinVisibleScreenBounds(_ style: AltTabAppearanceStyle) {
        for count in [1, 5, 12, 40] {
            let layout = AltTabGridGeometry.layout(
                itemCount: count, style: style, visibleFrame: screenFrame, scale: 1)
            #expect(layout.panelSize.width <= screenFrame.width * 0.84 + 1)
            #expect(layout.panelSize.height <= screenFrame.height * 0.76 + 1)
            #expect(layout.columns >= 1)
            #expect(layout.rows >= 1)
        }
    }

    @Test func overflowingItemsEnableScrolling() {
        let layout = AltTabGridGeometry.layout(
            itemCount: 40, style: .thumbnails, visibleFrame: screenFrame, scale: 1)
        #expect(layout.needsScrolling)
    }

    @Test func titlesStyleAlwaysUsesSingleColumn() {
        let layout = AltTabGridGeometry.layout(
            itemCount: 8, style: .titles, visibleFrame: screenFrame, scale: 1)
        #expect(layout.columns == 1)
        #expect(layout.rows == 8)
    }

    @Test func scaleIncreasesItemDimensionsToWholePoints() {
        let standard = AltTabGridGeometry.layout(
            itemCount: 4, style: .thumbnails, visibleFrame: screenFrame, scale: 1)
        let large = AltTabGridGeometry.layout(
            itemCount: 4, style: .thumbnails, visibleFrame: screenFrame, scale: 1.25)

        #expect(large.itemSize.width > standard.itemSize.width)
        #expect(large.itemSize.height > standard.itemSize.height)
        #expect(large.itemSize.width == large.itemSize.width.rounded())
        #expect(large.itemSize.height == large.itemSize.height.rounded())
    }

    @Test func stepNavigates2DGridAndWrapsCleanly() {
        // 5 items in 3 columns: row 0 = [0, 1, 2], row 1 = [3, 4].
        #expect(AltTabGridGeometry.step(from: 0, direction: .next, count: 5, columns: 3) == 1)
        #expect(AltTabGridGeometry.step(from: 4, direction: .next, count: 5, columns: 3) == 0)
        #expect(AltTabGridGeometry.step(from: 0, direction: .previous, count: 5, columns: 3) == 4)
        #expect(AltTabGridGeometry.step(from: 1, direction: .down, count: 5, columns: 3) == 4)
        #expect(AltTabGridGeometry.step(from: 2, direction: .down, count: 5, columns: 3) == 2)
        #expect(AltTabGridGeometry.step(from: 1, direction: .up, count: 5, columns: 3) == 4)
        #expect(AltTabGridGeometry.step(from: 2, direction: .up, count: 5, columns: 3) == 2)
        #expect(AltTabGridGeometry.step(from: 4, direction: .up, count: 5, columns: 3) == 1)
    }
}
