import AppKit
import SwiftUI

/// Ô tìm kiếm bo tròn: kính lúp, chữ gợi ý, nút xoá. Esc xoá nội dung.
struct SearchField: View {
    @Binding var text: String
    var prompt: String = "Tìm kiếm"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.body)
                .focused($focused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Xoá tìm kiếm")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Capsule(style: .continuous).fill(Theme.surface))
        .overlay(Capsule(style: .continuous)
            .strokeBorder(focused ? Theme.accent.opacity(0.7) : Theme.hairline, lineWidth: focused ? 1.5 : 1))
    }
}

/// Nhóm lựa chọn dạng viên thuốc (thay cho Picker segmented mặc định).
struct SegmentedPills<T: Hashable>: View {
    @Binding var selection: T
    let options: [(value: T, title: String)]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button {
                    withAnimation(Theme.animation(reduceMotion)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                        .foregroundStyle(isOn ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background {
                            if isOn {
                                Capsule(style: .continuous)
                                    .fill(Theme.surfaceElevated)
                                    .themeShadow(.soft)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(Theme.hover))
    }
}

/// Nền NSVisualEffectView (vật liệu thanh bên mờ xuyên cửa sổ).
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .followsWindowActiveState
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blending
    }
}

/// Menu thả xuống có nhãn dạng viên thuốc (Menu mặc định của macOS không nhận ButtonStyle tuỳ biến,
/// nên phần nền/viền được vẽ quanh menu kiểu borderless).
struct PillMenu<Label: View, Content: View>: View {
    var accent = false
    @ViewBuilder var content: Content
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        Menu { content } label: { label }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule(style: .continuous).fill(background))
            .overlay {
                if !accent { Capsule(style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1) }
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }

    private var background: Color {
        if accent { return Theme.accent }
        return hovering ? Theme.hover : Theme.surface
    }
}
