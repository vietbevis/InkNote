import AppKit
import InkNoteCore
import SwiftUI

/// Bề mặt nổi: material + viền mảnh + bóng nổi, bo góc (mặc định dạng viên thuốc).
struct FloatingPanel<Content: View>: View {
    var radius: CGFloat = Theme.Radius.pill
    var padding: EdgeInsets = EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(radius, 400), style: .continuous)
        content
            .padding(padding)
            .background(.regularMaterial, in: shape)
            .background(Theme.surface.opacity(0.75), in: shape)
            .hairlineBorder(shape)
            .themeShadow(.float)
    }
}

/// Nút biểu tượng tròn 32 pt: nền khi hover, chọn = nền accent + glyph trắng, nhấn thu nhỏ 0.94.
struct IconButton: View {
    let symbol: String
    var selected = false
    var role: ButtonRole? = nil
    var size: CGFloat = 32
    let help: String
    let action: () -> Void

    init(symbol: String, selected: Bool = false, role: ButtonRole? = nil, size: CGFloat = 32,
         help: String, action: @escaping () -> Void) {
        self.symbol = symbol; self.selected = selected; self.role = role; self.size = size
        self.help = help; self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .medium))
                .frame(width: size, height: size)
        }
        .buttonStyle(IconButtonStyle(selected: selected, destructive: role == .destructive, size: size))
        .help(help)
        .accessibilityLabel(help)
    }
}

struct IconButtonStyle: ButtonStyle {
    var selected = false
    var destructive = false
    var size: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, selected: selected, destructive: destructive, size: size)
    }

    private struct IconButtonBody: View {
        let configuration: Configuration
        let selected: Bool
        let destructive: Bool
        let size: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .background(Circle().fill(background))
                .contentShape(Circle())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hovering = $0 && isEnabled }
                .opacity(isEnabled ? 1 : 0.35)
        }

        private var foreground: Color {
            if selected { return Theme.onAccent }
            return destructive ? Theme.danger : Theme.textPrimary
        }

        private var background: Color {
            if selected { return Theme.accent }
            if configuration.isPressed { return Theme.hover.opacity(1.6) }
            return hovering ? Theme.hover : .clear
        }
    }
}

/// Nút viên thuốc có chữ (và biểu tượng tuỳ chọn).
struct PillButton: View {
    enum Kind { case accent, plain, subtle, danger }
    let title: String
    var symbol: String? = nil
    var kind: Kind = .plain
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(title).font(.system(size: 13, weight: .medium))
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 30)
        }
        .buttonStyle(PillButtonStyle(kind: kind))
    }
}

struct PillButtonStyle: ButtonStyle {
    var kind: PillButton.Kind = .plain

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let kind: PillButton.Kind
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .background(Capsule().fill(background))
                .hairlineBorder(Capsule(), kind == .plain ? Theme.hairline : .clear)
                .brightness(kind == .accent && hovering ? 0.05 : 0)
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hovering = $0 && isEnabled }
                .opacity(isEnabled ? 1 : 0.4)
        }

        private var foreground: Color {
            switch kind {
            case .accent: return Theme.onAccent
            case .danger: return Theme.danger
            case .plain, .subtle: return Theme.textPrimary
            }
        }

        private var background: Color {
            switch kind {
            case .accent: return Theme.accent
            case .plain: return hovering ? Theme.hover : Theme.surface
            case .subtle, .danger: return hovering ? Theme.hover : .clear
            }
        }
    }
}

/// Ô màu tròn 20 pt; vòng accent khi được chọn, viền mảnh cho màu sáng.
struct ColorSwatch: View {
    let color: Color
    var selected = false
    var help: String = "Chọn màu"
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    /// Màu gần nền tối (độ sáng thấp) → viền sáng 0.6 alpha, dày 1.5 pt để vẫn thấy ô màu.
    private var nearDarkBackground: Bool {
        guard colorScheme == .dark, let c = NSColor(color).usingColorSpace(.sRGB) else { return false }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent < 0.3
    }

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 20, height: 20)
                .hairlineBorder(Circle(), nearDarkBackground ? Color.white.opacity(0.6) : Theme.swatchBorder,
                                width: nearDarkBackground ? 1.5 : 1)
                .padding(3)
                .hairlineBorder(Circle(), selected ? Theme.accent : .clear, width: 2)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Chấm thể hiện độ dày nét thật; nền accent nhạt khi được chọn.
struct WidthDot: View {
    let diameter: CGFloat
    let color: Color
    var selected = false
    let help: String
    let action: () -> Void

    /// Đường kính chấm cho một độ dày nét (dùng chung thanh tuỳ chọn và cửa sổ Cài đặt).
    static func diameter(forWidth w: CGFloat) -> CGFloat { WidthSlot.dotDiameter(forWidth: w) }

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: diameter, height: diameter)
                .frame(width: 28, height: 28)
                .background(Circle().fill(selected ? Theme.accentSoft : .clear))
                .hairlineBorder(Circle(), selected ? Theme.accent.opacity(0.5) : .clear)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Vạch ngăn dọc mảnh trong các thanh nổi.
struct PanelDivider: View {
    var height: CGFloat = 20
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1, height: height).padding(.horizontal, 4)
    }
}
