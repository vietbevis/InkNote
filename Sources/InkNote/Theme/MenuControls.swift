import AppKit
import SwiftUI

/// Đường chéo nét đứt (ảnh template, cùng nét với `DashedGlyph` của thanh dọc) cho nhãn menu: Path không vẽ được trong nhãn Menu AppKit.
private let dashedMenuImage: NSImage = {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 3, y: 3)); p.line(to: NSPoint(x: 15, y: 15))
        p.lineWidth = 2.2; p.lineCapStyle = .round
        p.setLineDash([2.5, 4], count: 2, phase: 0)
        NSColor.black.setStroke(); p.stroke()
        return true
    }
    img.isTemplate = true
    return img
}()

/// Menu thả xuống dạng nút biểu tượng tròn 32 pt (nền khi hover).
struct IconMenu<Content: View>: View {
    let symbol: String
    let help: String
    /// Vẽ nét đứt thay cho `symbol` (SF Symbol không có đường chéo đứt).
    var dashed = false
    @ViewBuilder var content: Content
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu { content } label: {
            if dashed { Image(nsImage: dashedMenuImage) } else { Image(systemName: symbol) }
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

/// Ô màu tuỳ chọn: vòng cầu vồng (hoặc màu hiện tại nếu không thuộc bảng màu); bấm mở bảng chọn màu trong ứng dụng (popover).
struct CustomColorButton: View {
    /// Màu hiện tại nếu nó không nằm trong bảng màu có sẵn (nil = đang dùng màu có sẵn).
    let custom: NSColor?
    /// Màu đang dùng (kể cả màu thuộc bảng màu): chỉ để popover mở ra từ đúng màu này; không ảnh hưởng ô "tuỳ chọn".
    var current: NSColor? = nil
    let onPick: (NSColor) -> Void
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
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
        // Popover nằm trong cửa sổ riêng nhưng không đổi first responder của cửa sổ chính, nên hộp chữ đang soạn
        // giữ nguyên vùng chọn; màu đi qua cùng `onPick` (→ `applyTextStyle`) như trước.
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ColorPickerPopover(initial: current ?? custom ?? .black, onPick: onPick)
        }
    }
}
