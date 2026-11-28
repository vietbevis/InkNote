import AppKit
import InkNoteCore

/// Các màn hình đang nối, theo thứ tự `NSScreen.screens`, kèm khoá nhận dạng ổn định qua các lần khởi động.
enum ScreenDisplays {
    static func current() -> [(screen: NSScreen, display: ScreenDisplay)] {
        NSScreen.screens.map { ($0, ScreenDisplay(uuid: uuid(of: $0), frame: $0.frame)) }
    }

    /// UUID của màn hình (`CGDisplayCreateUUIDFromDisplayID`); không lấy được thì dùng số hiệu màn hình.
    static func uuid(of screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        guard let cf = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, cf) else { return "display-\(number)" }
        return string as String
    }
}
