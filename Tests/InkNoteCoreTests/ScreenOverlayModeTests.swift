import XCTest
@testable import InkNoteCore

final class ScreenOverlayModeTests: XCTestCase {
    func testRailItemCurrent() {
        XCTAssertEqual(RailItem.current(tool: .pen, penStyle: .pencil), .pen(.pencil))
        XCTAssertEqual(RailItem.current(tool: .highlighter, penStyle: .fountain), .highlighter)
        XCTAssertEqual(RailItem.current(tool: .lasso, penStyle: .pencil), .tool(.lasso))
    }

    func testToggleRestoresLastDrawItem() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.ballpoint))
        XCTAssertEqual(m.mode, .off)
        XCTAssertEqual(m.toggle(current: .pen(.ballpoint)), .pen(.ballpoint))
        XCTAssertEqual(m.mode, .draw)
        m.toolChanged(to: .pen(.pencil))
        XCTAssertEqual(m.toggle(current: .pen(.pencil)), .tool(.hand))
        XCTAssertEqual(m.mode, .useComputer)
        m.toolChanged(to: .tool(.hand))
        XCTAssertEqual(m.mode, .useComputer)
        XCTAssertEqual(m.toggle(current: .tool(.hand)), .pen(.pencil))
        XCTAssertEqual(m.mode, .draw)
    }

    func testTurnOnFromOffNeverStartsInHand() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.fountain))
        _ = m.toggle(current: .pen(.fountain))
        m.toolChanged(to: .tool(.hand))
        m.turnOff()
        XCTAssertEqual(m.mode, .off)
        XCTAssertEqual(m.toggle(current: .tool(.hand)), .pen(.fountain))
        XCTAssertEqual(m.mode, .draw)
    }

    func testSelectingToolSwitchesMode() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.ballpoint))
        _ = m.toggle(current: .pen(.ballpoint))
        _ = m.toggle(current: .pen(.ballpoint))
        XCTAssertEqual(m.mode, .useComputer)
        m.toolChanged(to: .tool(.lasso))
        XCTAssertEqual(m.mode, .draw)
        XCTAssertEqual(m.lastDrawItem, .tool(.lasso))
    }

    func testToolChangesIgnoredWhileOff() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.ballpoint))
        m.toolChanged(to: .tool(.lasso))
        m.toolChanged(to: .tool(.hand))
        XCTAssertEqual(m.mode, .off)
        XCTAssertEqual(m.lastDrawItem, .pen(.ballpoint))
    }

    func testRequestSameModeIsNoOp() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.ballpoint))
        XCTAssertEqual(m.request(.draw, current: .pen(.ballpoint)), .pen(.ballpoint))
        XCTAssertNil(m.request(.draw, current: .pen(.ballpoint)))
        XCTAssertEqual(m.mode, .draw)
        XCTAssertEqual(m.request(.useComputer, current: .pen(.ballpoint)), .tool(.hand))
        XCTAssertNil(m.request(.useComputer, current: .tool(.hand)))
        XCTAssertEqual(m.mode, .useComputer)
    }

    func testRequestOffTurnsOff() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.ballpoint))
        _ = m.toggle(current: .pen(.ballpoint))
        XCTAssertNil(m.request(.off, current: .pen(.ballpoint)))
        XCTAssertEqual(m.mode, .off)
    }

    func testRequestUseComputerFromOff() {
        var m = ScreenOverlayModeMachine(lastDrawItem: .pen(.pencil))
        XCTAssertEqual(m.request(.useComputer, current: .pen(.ballpoint)), .tool(.hand))
        XCTAssertEqual(m.mode, .useComputer)
        XCTAssertEqual(m.lastDrawItem, .pen(.pencil))
        XCTAssertFalse(m.acceptsMouse)
        XCTAssertTrue(m.panelsVisible)
    }

    func testInitWithHandFallsBackToBallpoint() {
        let m = ScreenOverlayModeMachine(lastDrawItem: .tool(.hand))
        XCTAssertEqual(m.lastDrawItem, .pen(.ballpoint))
    }

    func testHotKeyModifiers() {
        XCTAssertEqual(ScreenOverlayHotKey.carbonModifiers, 0x1000 | 0x0800)
        XCTAssertEqual(ScreenOverlayHotKey.keyCode, 2)
        XCTAssertEqual(ScreenOverlayHotKey.display, "⌃⌥D")
    }
}
