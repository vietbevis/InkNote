import InkNoteCore
import SwiftUI

/// Một tab trong thanh tab: biểu tượng loại (hoặc vòng xoay khi đang mở / đang bận), tên một dòng, ô phụ 16×16 ở
/// cuối (✕ khi chọn hoặc rê chuột, không thì chấm trạng thái lưu). Tab đang chọn không có nền: nó là chỗ khoét
/// trên nền thanh (`TabBarBackground`), và xoá phần các tab khác nằm dưới nó trong dải (khi kéo, tab chọn trôi đè
/// lên tab bên cạnh; dải tab là một compositing group). Nhãn không nhận chuột để cú bấm tới `mouse` nằm dưới.
struct TabItemView: View {
    @ObservedObject var tab: TabModel
    let selected: Bool
    /// Bề rộng đang hiện (tab đang mọc / co: nhỏ hơn `fullWidth`).
    let width: CGFloat
    /// Bề rộng đủ của tab, theo đó xếp nhãn và ✕; `nil` = `width`.
    var fullWidth: CGFloat? = nil
    let onClose: () -> Void
    let mouse: TabMouseView
    @State private var hovering = false

    static let height = TabBarGeometry.height - TabBarGeometry.tabTopInset

    private var showsClose: Bool { selected || hovering }

    private var isOpening: Bool {
        if case .opening = tab.content { return true }
        return false
    }

    var body: some View {
        // Nội dung xếp theo bề rộng đủ (`fullWidth`) rồi cắt theo bề rộng đang hiện: tab đang mọc / co lộ dần / khuất dần
        // từ mép phải, nhãn không xếp lại theo từng khung hình. Lớp chuột chỉ rộng bằng phần đang hiện.
        ZStack(alignment: .leading) {
            mouseLayer
            ZStack(alignment: .trailing) {
                if hovering && !selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.tabHover)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 3)
                        .allowsHitTesting(false)
                }
                label
                    .padding(.leading, 12)
                    .padding(.trailing, 8 + 16 + 4)
                    .allowsHitTesting(false)
                accessory
                    .frame(width: 16, height: 16)
                    .padding(.trailing, 8)
            }
            .frame(width: fullWidth ?? width, height: Self.height)
        }
        .frame(width: width, height: Self.height, alignment: .leading)
        .clipped()
        .background {
            if selected {
                SelectedTabShape(flare: 0).fill(.black).blendMode(.destinationOut).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// Lớp chuột của tab, nối thêm trạng thái rê của chính view này và tooltip tên đầy đủ.
    private var mouseLayer: TabMouseView {
        var m = mouse
        let outer = m.onHover
        m.onHover = { inside in
            hovering = inside
            outer(inside)
        }
        m.toolTip = tab.title
        return m
    }

    private var label: some View {
        HStack(spacing: 7) {
            Group {
                if isOpening || tab.isBusy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: tab.kind.symbol)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .frame(width: 16, height: 16)
            Text(tab.title)
                .font(selected ? Theme.Fonts.body.weight(.medium) : Theme.Fonts.body)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
    }

    @ViewBuilder private var accessory: some View {
        if showsClose {
            TabCloseButton(action: onClose)
        } else if let editor = tab.editor {
            TabSaveDot(status: editor.saveStatus)
                .allowsHitTesting(false)
        }
    }
}

/// ✕ của tab: chỉ biểu tượng, nền tròn nhẹ khi rê chuột.
private struct TabCloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 16, height: 16)
                .background(Circle().fill(hovering ? Theme.hover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Đóng tab (⌘W)")
        .accessibilityLabel("Đóng tab")
    }
}

/// Chấm trạng thái lưu của tab: • khi chưa lưu / đang lưu, đỏ khi lưu lỗi. Chỉ view này quan sát `SaveStatus`.
private struct TabSaveDot: View {
    @ObservedObject var status: SaveStatus

    var body: some View {
        switch status.state {
        case .saved:
            Color.clear
        case .unsaved, .saving:
            Circle().fill(Theme.textSecondary).frame(width: 6, height: 6)
                .accessibilityLabel("Chưa lưu")
        case .failed:
            Circle().fill(Theme.danger).frame(width: 6, height: 6)
                .accessibilityLabel("Lưu lỗi")
        }
    }
}
