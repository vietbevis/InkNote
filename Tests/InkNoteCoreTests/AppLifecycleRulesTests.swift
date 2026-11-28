import XCTest
@testable import InkNoteCore

final class AppLifecycleRulesTests: XCTestCase {
    func testShouldQuitOnlyWhenNothingKeepsItRunning() {
        for keep in [false, true] {
            for overlay in [false, true] {
                for ready in [false, true] {
                    let quits = AppLifecycleRules.shouldQuitAfterLastWindowClosed(
                        keepRunning: keep, overlayOn: overlay, overlayReadyAtLogin: ready)
                    XCTAssertEqual(quits, !keep && !overlay && !ready, "keep=\(keep) overlay=\(overlay) ready=\(ready)")
                }
            }
        }
    }
}
