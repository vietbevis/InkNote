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

    // MARK: Mở khi đăng nhập

    private func isLogin(prop: UInt32? = nil, args: [String] = ["InkNote"], env: [String: String] = [:],
                         allowFake: Bool = false) -> Bool {
        AppLifecycleRules.isLoginLaunch(appleEventPropData: prop, arguments: args, environment: env,
                                        allowFakeOverride: allowFake)
    }

    func testLoginLaunchFromAppleEvent() {
        XCTAssertEqual(AppLifecycleRules.launchedAsLoginItem, 0x6C67_6974)   // 'lgit'
        XCTAssertTrue(isLogin(prop: 0x6C67_6974))
        XCTAssertFalse(isLogin(prop: 0x7376_6974))   // 'svit' (service item)
        XCTAssertFalse(isLogin(prop: 0))
        XCTAssertFalse(isLogin(prop: nil))
    }

    func testLoginLaunchFromArgument() {
        XCTAssertEqual(AppLifecycleRules.loginLaunchArgument, "--login-launch")
        XCTAssertTrue(isLogin(args: ["InkNote", "--login-launch"]))
        XCTAssertFalse(isLogin(args: ["InkNote", "--generate-samples", "/tmp/x"]))
        XCTAssertFalse(isLogin(args: []))
    }

    func testFakeOverrideOnlyWhenAllowed() {
        let fake = ["INKNOTE_FAKE_LOGIN_LAUNCH": "1"]
        XCTAssertTrue(isLogin(env: fake, allowFake: true))
        XCTAssertFalse(isLogin(env: fake, allowFake: false))
        XCTAssertFalse(isLogin(env: ["INKNOTE_FAKE_LOGIN_LAUNCH": "0"], allowFake: true))
        XCTAssertFalse(isLogin(env: ["INKNOTE_FAKE_LOGIN_LAUNCH": ""], allowFake: true))
        XCTAssertFalse(isLogin(env: [:], allowFake: true))
    }

    func testLaunchModeTable() {
        for login in [false, true] {
            for window in [false, true] {
                for overlay in [false, true] {
                    let mode = AppLifecycleRules.launchMode(isLoginLaunch: login, openWindowAtLogin: window,
                                                            overlayReadyAtLogin: overlay)
                    let expected: LaunchMode = login && !window && overlay ? .background : .normal
                    XCTAssertEqual(mode, expected, "login=\(login) window=\(window) overlay=\(overlay)")
                }
            }
        }
    }

    func testShouldRegisterLoginItem() {
        XCTAssertFalse(AppLifecycleRules.shouldRegisterLoginItem(openWindowAtLogin: false, overlayReadyAtLogin: false))
        XCTAssertTrue(AppLifecycleRules.shouldRegisterLoginItem(openWindowAtLogin: true, overlayReadyAtLogin: false))
        XCTAssertTrue(AppLifecycleRules.shouldRegisterLoginItem(openWindowAtLogin: false, overlayReadyAtLogin: true))
        XCTAssertTrue(AppLifecycleRules.shouldRegisterLoginItem(openWindowAtLogin: true, overlayReadyAtLogin: true))
    }

    func testReconcileClearsFlagsWhenNotRegistered() {
        for status in [LoginItemStatus.notRegistered, .notFound] {
            let r = AppLifecycleRules.reconcile(openWindowAtLogin: true, overlayReadyAtLogin: true, status: status)
            XCTAssertFalse(r.openWindowAtLogin, "\(status)")
            XCTAssertFalse(r.overlayReadyAtLogin, "\(status)")
        }
        for status in [LoginItemStatus.enabled, .requiresApproval] {
            for window in [false, true] {
                for overlay in [false, true] {
                    let r = AppLifecycleRules.reconcile(openWindowAtLogin: window, overlayReadyAtLogin: overlay,
                                                        status: status)
                    XCTAssertEqual(r.openWindowAtLogin, window, "\(status)")
                    XCTAssertEqual(r.overlayReadyAtLogin, overlay, "\(status)")
                }
            }
        }
    }
}
