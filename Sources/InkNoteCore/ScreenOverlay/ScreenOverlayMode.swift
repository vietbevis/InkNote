import Foundation

/// Chế độ của lớp vẽ trên màn hình: tắt, Vẽ (nhận chuột) hoặc Dùng máy (chuột xuyên qua).
public enum ScreenOverlayMode: Equatable, Sendable { case off, draw, useComputer }

/// Máy trạng thái thuần túy: chọn Vẽ hay Dùng máy theo nút đang chọn trên thanh công cụ.
public struct ScreenOverlayModeMachine: Sendable {
    public private(set) var mode: ScreenOverlayMode = .off
    public private(set) var lastDrawItem: RailItem

    public init(lastDrawItem: RailItem) {
        self.lastDrawItem = lastDrawItem == .tool(.hand) ? .pen(.ballpoint) : lastDrawItem
    }

    /// Trả về nút mà bộ điều khiển phải chọn.
    public mutating func toggle(current: RailItem) -> RailItem {
        switch mode {
        case .off, .useComputer:
            mode = .draw
            return lastDrawItem
        case .draw:
            if current != .tool(.hand) { lastDrawItem = current }
            mode = .useComputer
            return .tool(.hand)
        }
    }

    public mutating func request(_ target: ScreenOverlayMode, current: RailItem) -> RailItem? {
        switch target {
        case .off:
            turnOff()
            return nil
        case .draw, .useComputer:
            if mode == target { return nil }
            if mode == .off {
                let item = toggle(current: current)
                if target == .draw { return item }
                mode = .useComputer
                return .tool(.hand)
            }
            return toggle(current: current)
        }
    }

    public mutating func toolChanged(to item: RailItem) {
        guard mode != .off else { return }
        if item == .tool(.hand) {
            mode = .useComputer
        } else {
            mode = .draw
            lastDrawItem = item
        }
    }

    public mutating func turnOff() { mode = .off }

    public var acceptsMouse: Bool { mode == .draw }
    public var panelsVisible: Bool { mode != .off }
}

/// Phím tắt toàn cục ⌃⌥D (đăng ký bằng Carbon, không cần quyền Trợ năng).
public enum ScreenOverlayHotKey {
    public static let keyCode: UInt32 = 2 // kVK_ANSI_D
    public static let carbonModifiers: UInt32 = 0x1800 // controlKey | optionKey
    public static let display = "⌃⌥D"
    public static let registrationFailedMessage = "Không đăng ký được phím tắt ⌃⌥D — có thể ứng dụng khác đang dùng."
}
