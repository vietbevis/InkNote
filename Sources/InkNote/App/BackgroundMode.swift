import AppKit

/// Chạy nền: không cửa sổ, không Dock (`.accessory`), chỉ còn biểu tượng trên thanh menu.
@MainActor
enum BackgroundMode {
    static var isActive: Bool { NSApp.activationPolicy() == .accessory }

    static func enter() { NSApp.setActivationPolicy(.accessory) }

    static func leave() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Chỉ vào nền khi không còn cửa sổ InkNote nào (kể cả tab Cài đặt, vì nó nằm trong một cửa sổ).
    static func enterIfIdle() {
        guard WindowManager.shared.windows.isEmpty else { return }
        enter()
    }

    /// Mở lại InkNote từ nền: cửa sổ hiện có, hoặc cửa sổ mới.
    static func openInkNote() {
        leave()
        WindowManager.shared.ensureFront().window.makeKeyAndOrderFront(nil)
    }

    static func openSettings() {
        leave()
        WindowManager.shared.showSettings()
    }
}
