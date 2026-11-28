import AppKit

/// Việc chạy nền của app (thanh menu, mở khi đăng nhập). Hiện mới có mở Cài đặt.
@MainActor
enum BackgroundMode {
    static func openSettings() { WindowManager.shared.showSettings() }
}
