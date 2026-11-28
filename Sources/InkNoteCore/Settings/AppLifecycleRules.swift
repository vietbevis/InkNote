/// Luật thoát app khi đóng cửa sổ cuối cùng.
public enum AppLifecycleRules {
    /// App thoát chỉ khi không có gì giữ nó chạy: không bật "không thoát", lớp vẽ tắt và không sẵn sàng khi đăng nhập.
    public static func shouldQuitAfterLastWindowClosed(keepRunning: Bool, overlayOn: Bool, overlayReadyAtLogin: Bool) -> Bool {
        !(keepRunning || overlayOn || overlayReadyAtLogin)
    }
}
