import XCTest
@testable import InkNoteCore

final class TabBarGeometryTests: XCTestCase {
    private func g(_ w: CGFloat, _ n: Int) -> TabBarGeometry {
        TabBarGeometry(barWidth: w, leadingInset: 78, slots: n)
    }

    func testThreeTabsAt1280UseMaxWidth() {
        let geo = g(1280, 3)
        XCTAssertEqual(geo.tabWidth, 220)
        XCTAssertFalse(geo.overflows)
    }

    func testEightTabsAt1280ShareEvenly() {
        XCTAssertEqual(g(1280, 8).tabWidth, 145.25, accuracy: 0.001)
    }

    func testTenTabsAt1280Overflow() {
        let geo = g(1280, 10)
        XCTAssertTrue(geo.overflows)
        XCTAssertEqual(geo.tabWidth, 120)
        XCTAssertEqual(geo.viewportWidth, 1194)
        XCTAssertEqual(geo.contentWidth, 1232)
    }

    func testMinimumWindowWidth() {
        XCTAssertFalse(g(980, 7).overflows)
        XCTAssertEqual(g(980, 7).tabWidth, 123.14, accuracy: 0.01)
        XCTAssertTrue(g(980, 8).overflows)
    }

    func testFullScreenInset() {
        XCTAssertEqual(TabBarGeometry.leadingInset(isFullScreen: true, trafficLightInset: 78), 54)
        XCTAssertEqual(TabBarGeometry.leadingInset(isFullScreen: false, trafficLightInset: 78), 120)
    }

    func testOverflowUsesWholeBarWidth() {
        XCTAssertEqual(g(1280, 10).viewportWidth, 1280 - 78 - TabBarGeometry.trailingPadding)
    }

    func testSearchButtonInsetNarrowsTabs() {
        let inset = TabBarGeometry.leadingInset(isFullScreen: false, trafficLightInset: 78)
        XCTAssertEqual(TabBarGeometry(barWidth: 1280, leadingInset: inset, slots: 8).tabWidth, 140, accuracy: 0.001)
    }

    func testZeroSlotsAndTinyWidthAreSafe() {
        let zero = g(1280, 0)
        XCTAssertEqual(zero.tabWidth, 220)
        XCTAssertEqual(zero.insertionIndex(centerX: 100, scrollOffset: 0), 0)
        let tiny = g(50, 1)
        XCTAssertTrue(tiny.overflows)
        XCTAssertEqual(tiny.viewportWidth, 0)
        XCTAssertEqual(tiny.contentWidth, 152)
        XCTAssertEqual(tiny.clampedOffset(500), 152)
        XCTAssertTrue(tiny.tabWidth.isFinite && tiny.viewportWidth.isFinite && tiny.contentWidth.isFinite)
        XCTAssertTrue(tiny.slotX(0).isFinite)
    }

    func testInsertionIndexStartMiddleEnd() {
        let geo = g(1280, 3)
        XCTAssertEqual(geo.insertionIndex(centerX: -40, scrollOffset: 0), 0)
        XCTAssertEqual(geo.insertionIndex(centerX: 10, scrollOffset: 0), 0)
        XCTAssertEqual(geo.insertionIndex(centerX: 330, scrollOffset: 0), 1)
        XCTAssertEqual(geo.insertionIndex(centerX: 659, scrollOffset: 0), 2)
        XCTAssertEqual(geo.insertionIndex(centerX: 5000, scrollOffset: 0), 2)
    }

    func testInsertionIndexWithScroll() {
        let geo = g(1280, 10)
        XCTAssertEqual(geo.insertionIndex(centerX: 10, scrollOffset: 70), 0)
        XCTAssertEqual(geo.insertionIndex(centerX: 100, scrollOffset: 70), 1)
    }

    func testRevealAndClampOffset() {
        let geo = g(1280, 10)
        XCTAssertEqual(geo.revealOffset(for: 9, current: 0), 6)
        XCTAssertEqual(geo.revealOffset(for: 0, current: 70), 0)
        XCTAssertEqual(geo.clampedOffset(500), 38)
        XCTAssertEqual(geo.clampedOffset(-5), 0)
    }

    func testDetachThreshold() {
        XCTAssertFalse(TabBarGeometry.isOutsideBar(cursorY: 676, barMinY: 700, barMaxY: 736))
        XCTAssertTrue(TabBarGeometry.isOutsideBar(cursorY: 675, barMinY: 700, barMaxY: 736))
        XCTAssertTrue(TabBarGeometry.isOutsideBar(cursorY: 761, barMinY: 700, barMaxY: 736))
        XCTAssertFalse(TabBarGeometry.isOutsideBar(cursorY: 718, barMinY: 700, barMaxY: 736))
    }

    func testFloatingWindowOrigin() {
        let o = TabBarGeometry.floatingWindowOrigin(cursor: CGPoint(x: 500, y: 700), grabInTab: CGPoint(x: 30, y: 18),
                                                    tabMinXInWindow: 78, windowSize: CGSize(width: 1200, height: 800))
        XCTAssertEqual(o, CGPoint(x: 392, y: -82))
    }

    func testFloatingWindowSizeKeepsSourceSizeUnlessFullScreen() {
        let standard = CGSize(width: 1200, height: 808)
        let normal = TabBarGeometry.floatingWindowSize(source: CGSize(width: 1000, height: 700), sourceIsFullScreen: false,
                                                       standard: standard, visible: CGSize(width: 1440, height: 875))
        XCTAssertEqual(normal, CGSize(width: 1000, height: 700))
        let full = TabBarGeometry.floatingWindowSize(source: CGSize(width: 1440, height: 900), sourceIsFullScreen: true,
                                                     standard: standard, visible: CGSize(width: 1440, height: 875))
        XCTAssertEqual(full, standard)
        let small = TabBarGeometry.floatingWindowSize(source: CGSize(width: 1024, height: 768), sourceIsFullScreen: true,
                                                      standard: standard, visible: CGSize(width: 1024, height: 743))
        XCTAssertEqual(small, CGSize(width: 1024, height: 743))
    }

    func testDisplaySlotDuringDrag() {
        XCTAssertEqual(TabBarGeometry.displaySlot(index: 0, dragged: 1, target: 3), 0)
        XCTAssertEqual(TabBarGeometry.displaySlot(index: 2, dragged: 1, target: 3), 1)
        XCTAssertEqual(TabBarGeometry.displaySlot(index: 3, dragged: 1, target: 3), 2)
        XCTAssertEqual(TabBarGeometry.displaySlot(index: 0, dragged: 2, target: 0), 1)
        XCTAssertEqual(TabBarGeometry.displaySlot(index: 1, dragged: 2, target: 0), 2)
        XCTAssertEqual(TabBarGeometry.displaySlot(index: 3, dragged: 2, target: 0), 3)
    }

    func testGapSlot() {
        XCTAssertEqual(TabBarGeometry.gapSlot(index: 0, gap: 1), 0)
        XCTAssertEqual(TabBarGeometry.gapSlot(index: 1, gap: 1), 2)
        XCTAssertEqual(TabBarGeometry.gapSlot(index: 3, gap: nil), 3)
    }

    func testFrozenWidthIsKeptWhileItFits() {
        let geo = TabBarGeometry(barWidth: 1000, leadingInset: 80, slots: 3, frozenTabWidth: 220)
        XCTAssertEqual(geo.tabWidth, 220)
        XCTAssertTrue(geo.isFrozen)
    }

    func testFrozenWidthIgnoredWhenItWouldOverflow() {
        let geo = TabBarGeometry(barWidth: 600, leadingInset: 80, slots: 3, frozenTabWidth: 220)
        let plain = TabBarGeometry(barWidth: 600, leadingInset: 80, slots: 3)
        XCTAssertFalse(geo.isFrozen)
        XCTAssertEqual(geo.tabWidth, plain.tabWidth)
    }

    func testXPositionsAccumulateFactors() {
        let geo = g(1280, 3)
        let w = geo.tabWidth
        XCTAssertEqual(geo.xPositions(widthFactors: [1, 0.5, 1]), [0, w, 1.5 * w])
        XCTAssertEqual(geo.contentWidth(widthFactors: [1, 0.5, 1]), 2.5 * w + TabBarGeometry.plusButtonWidth)
    }

    func testAllFullFactorsMatchSlotX() {
        let geo = g(1280, 5)
        XCTAssertEqual(geo.xPositions(widthFactors: Array(repeating: 1, count: 5)), (0..<5).map(geo.slotX))
    }

    func testZeroFactorTabTakesNoSpace() {
        let geo = g(1280, 3)
        let w = geo.tabWidth
        XCTAssertEqual(geo.xPositions(widthFactors: [1, 0, 1]), [0, w, w])
    }

    /// Bar 964...1000 (screen y up). The floating tab's band is the 36 pt under the floating window's top, `grabY`
    /// above the cursor.
    func testFloatingTabJoinsBarWhenItsBandOverlaps() {
        func joins(_ y: CGFloat, grab: CGFloat = 18) -> Bool {
            TabBarGeometry.floatingTabJoinsBar(cursorY: y, grabY: grab, barMinY: 964, barMaxY: 1000)
        }
        XCTAssertTrue(joins(980))    // cursor inside the bar
        XCTAssertTrue(joins(950))    // cursor below the bar, floating band 932...968 already overlaps it
        XCTAssertFalse(joins(940))   // band 922...958 still below
        XCTAssertTrue(joins(1010))   // from above: band 992...1028 overlaps
        XCTAssertFalse(joins(1020))  // band 1002...1038 still above
    }

    func testFloatingTabDoesNotJoinWhereItWouldDetachAgain() {
        // Grabbed low in the tab: the band overlaps at 935, but there the cursor is past `detachDistance` below the bar.
        XCTAssertTrue(TabBarGeometry.isOutsideBar(cursorY: 935, barMinY: 964, barMaxY: 1000))
        XCTAssertFalse(TabBarGeometry.floatingTabJoinsBar(cursorY: 935, grabY: 32, barMinY: 964, barMaxY: 1000))
        XCTAssertTrue(TabBarGeometry.floatingTabJoinsBar(cursorY: 941, grabY: 32, barMinY: 964, barMaxY: 1000))
    }

    func testTabLeavesBarSidewaysPastDetachDistance() {
        // Bar spans x 500...1500 (the window frame); the tab detaches only more than `detachDistance` past either side.
        XCTAssertFalse(TabBarGeometry.isOutsideBarSideways(cursorX: 1000, barMinX: 500, barMaxX: 1500))
        XCTAssertFalse(TabBarGeometry.isOutsideBarSideways(cursorX: 480, barMinX: 500, barMaxX: 1500))
        XCTAssertFalse(TabBarGeometry.isOutsideBarSideways(cursorX: 1520, barMinX: 500, barMaxX: 1500))
        XCTAssertTrue(TabBarGeometry.isOutsideBarSideways(cursorX: 475, barMinX: 500, barMaxX: 1500))
        XCTAssertTrue(TabBarGeometry.isOutsideBarSideways(cursorX: 1525, barMinX: 500, barMaxX: 1500))
    }
}
