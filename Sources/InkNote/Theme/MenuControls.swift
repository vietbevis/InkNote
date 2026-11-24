import AppKit
import SwiftUI

/// Menu thả xuống dạng nút biểu tượng tròn 32 pt (nền khi hover).
struct IconMenu<Content: View>: View {
    let symbol: String
    let help: String
    @ViewBuilder var content: Content
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu { content } label: {
            Image(systemName: symbol)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(Theme.textPrimary)
        .foregroundStyle(Theme.textPrimary)
        .frame(width: 32, height: 32)
        .background(Circle().fill(hovering ? Theme.hover : .clear))
        .contentShape(Circle())
        .onHover { hovering = $0 && isEnabled }
        .opacity(isEnabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Viên thuốc bật/tắt (thay checkbox): nền accent nhạt + chữ accent khi bật.
struct TogglePill: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool
    var help: String = ""
    @State private var hovering = false

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "checkmark" : symbol).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .lineLimit(1)
            .foregroundStyle(isOn ? Theme.accent : Theme.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(isOn ? Theme.accentSoft : (hovering ? Theme.hover : .clear)))
            .hairlineBorder(Capsule(), isOn ? .clear : Theme.hairline)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Ô màu tuỳ chọn: vòng cầu vồng (hoặc màu hiện tại nếu không thuộc bảng màu); bấm mở bảng màu hệ thống.
struct CustomColorButton: View {
    /// Màu hiện tại nếu nó không nằm trong bảng màu có sẵn (nil = đang dùng màu có sẵn).
    let custom: NSColor?
    let onPick: (NSColor) -> Void

    var body: some View {
        Button {
            ColorPanelBridge.shared.open(initial: custom ?? .black, onPick: onPick)
        } label: {
            ZStack {
                Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                if let custom { Circle().fill(Color(nsColor: custom)).padding(4) }
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .hairlineBorder(Circle(), custom != nil ? Theme.accent : .clear, width: 2)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Màu tuỳ chọn…")
        .accessibilityLabel("Màu tuỳ chọn")
    }
}

/// Cầu nối tới NSColorPanel dùng chung: giao màu đã chọn cho closure hiện hành.
@MainActor
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    private var onPick: ((NSColor) -> Void)?

    func open(initial: NSColor, onPick: @escaping (NSColor) -> Void) {
        self.onPick = onPick
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.color = initial
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        onPick?(sender.color)
    }
}
