import InkNoteCore
import SwiftUI

/// Một tab trong thanh tab: biểu tượng loại (hoặc vòng xoay khi đang mở / đang bận), tên một dòng, ô phụ 16×16 ở
/// cuối (✕ khi chọn hoặc rê chuột, không thì chấm trạng thái lưu). Tab đang chọn không có nền: nó là chỗ khoét
/// trên nền thanh (`TabBarBackground`), và xoá phần các tab khác nằm dưới nó trong dải (khi kéo, tab chọn trôi đè
/// lên tab bên cạnh; dải tab là một compositing group). Nhãn không nhận chuột để cú bấm tới `mouse` nằm dưới.
struct TabItemView: View {
    @ObservedObject var tab: TabModel
    let selected: Bool
    /// Bề rộng đang hiện (tab đang mọc / co: đi từ / về 0).
    let width: CGFloat
    /// `false`: tab đang co sau khi đóng / chuyển đi (bóng trên thanh): không nền rê chuột, không ô phụ.
    var interactive = true
    let onClose: () -> Void
    let mouse: TabMouseView
    @State private var hovering = false

    static let height = TabBarGeometry.height - TabBarGeometry.tabTopInset
    /// Phần cuối của tên mờ dần khi tên dài hơn chỗ của nó (như Chrome, không cắt "…").
    static let titleFadeWidth: CGFloat = 20
    private static let accessorySize: CGFloat = 16
    private static let accessoryTrailing: CGFloat = 8
    /// Mép trái nhỏ nhất của ô phụ: sau biểu tượng (lề 12 + 16).
    private static let accessoryMinX: CGFloat = 12 + 16 + 4

    private var showsClose: Bool { interactive && (selected || hovering) }

    private var isOpening: Bool {
        if case .opening = tab.content { return true }
        return false
    }

    /// Tên / loại đang hiện: tab đang đóng giữ tên và biểu tượng của sổ vừa đóng (`closingDisplay`).
    private var title: String { tab.closingDisplay?.title ?? tab.title }
    private var kind: TabModel.Kind { tab.closingDisplay?.kind ?? tab.kind }

    var body: some View {
        // Mọi phần xếp theo bề rộng đang hiện: tên không xếp lại khi bề rộng đổi (giữ cỡ tự nhiên, mờ dần ở mép phải
        // chỗ của nó), ✕ / chấm lưu nằm sát mép phải đang hiện, nên tab đang mọc có ✕ ngay từ đầu.
        ZStack(alignment: .leading) {
            mouseLayer
            if interactive && hovering && !selected {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.tabHover)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 3)
                    .allowsHitTesting(false)
            }
            // `minWidth: 0`: nội dung không làm tab rộng hơn bề rộng đang hiện (tab mọc từ 0 thì ✕ đi theo mép phải
            // ngay từ đầu, không nằm ngoài chỗ cắt tới cuối hoạt ảnh).
            label
                .padding(.leading, 12)
                .padding(.trailing, Self.accessoryTrailing + Self.accessorySize + 4)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
            // Luôn có mặt (không điều kiện theo bề rộng): view chèn giữa hoạt ảnh sẽ mờ dần vào và hiện muộn.
            accessory
                .frame(width: Self.accessorySize, height: Self.accessorySize)
                .padding(.trailing, Self.accessoryTrailing)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                // Tab còn hẹp (đang mọc / co): ô phụ không vẽ đè lên biểu tượng.
                .mask(alignment: .leading) { Color.black.padding(.leading, Self.accessoryMinX) }
        }
        // Đổi tab chọn (kể cả trong lượt có hoạt ảnh trượt, vd. bỏ `dragVisual`): đậm / màu / ✕ đổi ngay, không nội suy
        // chữ trong lúc tab trượt.
        .animation(nil, value: selected)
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
                    Image(systemName: kind.symbol)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .frame(width: 16, height: 16)
            FadingTitle(text: Text(title).font(selected ? Theme.Fonts.body.weight(.medium) : Theme.Fonts.body))
        }
        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
    }

    @ViewBuilder private var accessory: some View {
        if showsClose {
            TabCloseButton(action: onClose)
        } else if interactive, let editor = tab.editor {
            TabSaveDot(status: editor.saveStatus)
                .allowsHitTesting(false)
        }
    }
}

/// Tên tab một dòng ở cỡ tự nhiên (không xuống dòng, không "…"), cắt theo chỗ của nó; dài hơn chỗ thì
/// `TabItemView.titleFadeWidth` cuối mờ dần. Bề rộng chỗ đổi (tab mọc / co / trượt) chỉ dời mép mờ, chữ không xếp lại.
private struct FadingTitle: View {
    let text: Text
    @State private var naturalWidth: CGFloat = 0

    var body: some View {
        text
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .contentTransition(.identity)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { naturalWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { naturalWidth = proxy.size.width }
                }
            }
            // `minWidth: 0`: chỗ của tên không nở theo tên dài (khung co giãn không đặt min thì lấy cỡ của view con).
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .mask {
                GeometryReader { box in
                    let overflows = naturalWidth > box.size.width + 0.5
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, overflows ? .clear : .black],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: min(TabItemView.titleFadeWidth, box.size.width))
                    }
                }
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
