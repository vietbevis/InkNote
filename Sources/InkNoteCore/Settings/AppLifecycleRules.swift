/// Luật vòng đời app: thoát khi đóng cửa sổ cuối cùng, và mở lúc đăng nhập máy.
public enum AppLifecycleRules {
    /// App thoát chỉ khi không có gì giữ nó chạy: không bật "không thoát", lớp vẽ tắt và không sẵn sàng khi đăng nhập.
    public static func shouldQuitAfterLastWindowClosed(keepRunning: Bool, overlayOn: Bool, overlayReadyAtLogin: Bool) -> Bool {
        !(keepRunning || overlayOn || overlayReadyAtLogin)
    }
}

/// Trạng thái mục đăng nhập của InkNote (ánh xạ `SMAppService.Status`).
public enum LoginItemStatus: Equatable, Sendable { case enabled, notRegistered, requiresApproval, notFound }

/// Cách khởi động: có cửa sổ như thường, hay chạy nền (chỉ biểu tượng trên thanh menu).
public enum LaunchMode: Equatable { case normal, background }

extension AppLifecycleRules {
    /// `keyAELaunchedAsLogInItem` ('lgit'): giá trị `keyAEPropData` của sự kiện mở ứng dụng khi mở lúc đăng nhập.
    public static let launchedAsLoginItem: UInt32 = 0x6C67_6974
    /// Đối số dòng lệnh của tác tử đăng nhập dự phòng (launch agent), khi sự kiện mở không mang 'lgit'.
    public static let loginLaunchArgument = "--login-launch"
    /// Biến môi trường giả lập mở lúc đăng nhập (probe); chỉ có hiệu lực khi `allowFakeOverride`.
    public static let fakeLoginLaunchVariable = "INKNOTE_FAKE_LOGIN_LAUNCH"

    /// Mở lúc đăng nhập: sự kiện mở mang 'lgit', hoặc đối số `--login-launch`, hoặc (chỉ khi được phép) biến giả lập = "1".
    public static func isLoginLaunch(appleEventPropData: UInt32?, arguments: [String], environment: [String: String],
                                     allowFakeOverride: Bool) -> Bool {
        appleEventPropData == launchedAsLoginItem
            || arguments.dropFirst().contains(loginLaunchArgument)
            || (allowFakeOverride && environment[fakeLoginLaunchVariable] == "1")
    }

    /// Chạy nền chỉ khi mở lúc đăng nhập, không bật "Mở InkNote khi đăng nhập máy" mà bật "Sẵn sàng khi đăng nhập máy".
    public static func launchMode(isLoginLaunch: Bool, openWindowAtLogin: Bool, overlayReadyAtLogin: Bool) -> LaunchMode {
        isLoginLaunch && !openWindowAtLogin && overlayReadyAtLogin ? .background : .normal
    }

    /// Một mục đăng nhập dùng chung cho cả hai lựa chọn: đăng ký khi bật ít nhất một.
    public static func shouldRegisterLoginItem(openWindowAtLogin: Bool, overlayReadyAtLogin: Bool) -> Bool {
        openWindowAtLogin || overlayReadyAtLogin
    }

    /// Người dùng gỡ mục đăng nhập ở Cài đặt hệ thống (hoặc mục không còn) → tắt cả hai lựa chọn; còn lại giữ nguyên.
    public static func reconcile(openWindowAtLogin: Bool, overlayReadyAtLogin: Bool, status: LoginItemStatus)
        -> (openWindowAtLogin: Bool, overlayReadyAtLogin: Bool) {
        switch status {
        case .notRegistered, .notFound: (false, false)
        case .enabled, .requiresApproval: (openWindowAtLogin, overlayReadyAtLogin)
        }
    }
}
