import AppKit
import InkNoteCore
import SwiftUI

/// Hệ thống thiết kế của InkNote: màu ngữ nghĩa (tự đổi sáng/tối), khoảng cách, bo góc, bóng, font.
/// Màu được định nghĩa một lần bằng NSColor động (`Theme.NS`) để cả AppKit (canvas) lẫn SwiftUI dùng chung.
enum Theme {
    // MARK: Màu SwiftUI
    static let accent = Color(nsColor: NS.accent)
    static let accentSoft = Color(nsColor: NS.accentSoft)
    static let onAccent = Color.white
    static let canvasBackground = Color(nsColor: NS.canvasBackground)
    static let surface = Color(nsColor: NS.surface)
    static let surfaceElevated = Color(nsColor: NS.surfaceElevated)
    static let chrome = Color(nsColor: NS.chrome)
    static let sidebar = Color(nsColor: NS.sidebar)
    /// Nền thanh tab: chìm hơn `chrome`, `sidebar` và `canvasBackground` một bậc.
    static let tabBar = Color(nsColor: NS.tabBar)
    /// Nền tab không được chọn khi rê chuột: sáng nhẹ lên trên nền chìm của thanh tab.
    static let tabHover = Color(nsColor: NS.tabHover)
    /// Viền mảnh: màu đục (đen/trắng) + opacity của SwiftUI — màu NSColor động có alpha vẽ viền (stroke) không đúng.
    static let hairline = Color(nsColor: NS.contrast).opacity(0.09)
    static let hover = Color(nsColor: NS.hover)
    /// Viền ô màu: thấy được cả màu mực tối trên nền tối.
    static let swatchBorder = Color(nsColor: NS.dynamic(light: NSColor.black.withAlphaComponent(0.14),
                                                        dark: NSColor.white.withAlphaComponent(0.32)))
    static let textPrimary = Color(nsColor: NS.textPrimary)
    static let textSecondary = Color(nsColor: NS.textSecondary)
    static let textTertiary = Color(nsColor: NS.textTertiary)
    static let danger = Color(nsColor: NS.danger)

    /// Bản NSColor (động theo giao diện sáng/tối) cho AppKit.
    enum NS {
        static let accent = dynamic(light: hex(0x4F46E5), dark: hex(0x818CF8))
        static let accentSoft = dynamic(light: hex(0x4F46E5, 0.12), dark: hex(0x818CF8, 0.18))
        static let canvasBackground = dynamic(light: hex(0xEEECE7), dark: hex(0x1B1B1F))
        static let surface = dynamic(light: hex(0xFFFFFF), dark: hex(0x26262B))
        static let surfaceElevated = dynamic(light: hex(0xFFFFFF), dark: hex(0x303036))
        /// Thanh trên cùng (đặc, hơi ấm) và thanh bên.
        static let chrome = dynamic(light: hex(0xF8F7F4), dark: hex(0x222227))
        static let sidebar = dynamic(light: hex(0xE6E3DC), dark: hex(0x17171A))
        static let tabBar = dynamic(light: hex(0xDFDCD5), dark: hex(0x131316))
        static let tabHover = dynamic(light: NSColor.white.withAlphaComponent(0.45), dark: NSColor.white.withAlphaComponent(0.06))
        static let hairline = dynamic(light: NSColor.black.withAlphaComponent(0.08), dark: NSColor.white.withAlphaComponent(0.10))
        static let contrast = dynamic(light: .black, dark: .white)
        static let hover = dynamic(light: NSColor.black.withAlphaComponent(0.06), dark: NSColor.white.withAlphaComponent(0.08))
        static let textPrimary = dynamic(light: hex(0x1C1B20), dark: hex(0xF2F2F5))
        static let textSecondary = dynamic(light: hex(0x6B6A72), dark: hex(0xA3A3AD))
        static let textTertiary = dynamic(light: hex(0x9D9BA3), dark: hex(0x70707A))
        static let danger = dynamic(light: hex(0xDC2626), dark: hex(0xF87171))
        /// Bóng dưới trang giấy trong canvas sổ tay.
        static let pageShadow = dynamic(light: NSColor.black.withAlphaComponent(0.12), dark: NSColor.black.withAlphaComponent(0.4))

        static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }

        static func hex(_ v: UInt32, _ alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                    green: CGFloat((v >> 8) & 0xFF) / 255,
                    blue: CGFloat(v & 0xFF) / 255,
                    alpha: alpha)
        }
    }

    // MARK: Kích thước
    enum Space {
        static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
    }

    enum Radius {
        static let sm: CGFloat = 8, md: CGFloat = 12, lg: CGFloat = 16, pill: CGFloat = 999
    }

    /// Chiều cao thanh tab (cũng là vùng căn giữa ba nút đèn giao thông), thanh trên cùng của trình soạn, và chỗ
    /// chừa cho đèn giao thông ở đầu thanh tab.
    enum Chrome {
        static let tabBarHeight: CGFloat = TabBarGeometry.height
        static let topBarHeight: CGFloat = 48
        /// Mép phải của ba nút đèn giao thông (18 + 2 × 20 + 14, `TrafficLights.layoutTopBar`); ⌄ Tìm tab nằm ngay sau.
        static let trafficLightInset: CGFloat = 72
    }

    // MARK: Font
    enum Fonts {
        static let largeTitle = Font.system(size: 26, weight: .bold, design: .rounded)
        static let title = Font.system(.title2, design: .rounded).weight(.semibold)
        static let headline = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 13)
        static let caption = Font.system(size: 11)
        static let number = Font.system(size: 12, weight: .medium, design: .rounded).monospacedDigit()
    }

    // MARK: Chuyển động (tôn trọng Reduce Motion)
    static func animation(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
    }
}

// MARK: - Bóng đổ

enum ThemeShadow {
    /// y2 blur8 8% — thẻ, nút nổi nhẹ.
    case soft
    /// y8 blur24 14% — bảng nổi (palette, pill).
    case float
    /// Thẻ đang hover.
    case lifted
}

extension View {
    func themeShadow(_ kind: ThemeShadow) -> some View {
        switch kind {
        case .soft: return shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        case .float: return shadow(color: .black.opacity(0.14), radius: 12, y: 8)
        case .lifted: return shadow(color: .black.opacity(0.16), radius: 10, y: 6)
        }
    }

    /// Đường viền mảnh theo hình dạng (dùng cho bề mặt nổi).
    func hairlineBorder<S: InsettableShape>(_ shape: S, _ color: Color = Theme.hairline, width: CGFloat = 1) -> some View {
        overlay(RingShape(base: shape, width: width).fill(color, style: FillStyle(eoFill: true)).allowsHitTesting(false))
    }
}

/// Viền vẽ bằng phép tô (vành giữa hình và hình thu vào `width`), thay cho `strokeBorder`:
/// cho nét mảnh đều và hiển thị đúng cả khi chụp bằng `cacheDisplay`.
struct RingShape<S: InsettableShape>: Shape {
    let base: S
    var width: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        var p = base.path(in: rect)
        p.addPath(base.inset(by: width).path(in: rect))
        return p
    }
}
