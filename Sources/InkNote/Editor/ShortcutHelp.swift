import InkNoteCore
import SwiftUI

/// Nút "?" mở popover liệt kê phím tắt (thay cho dòng chữ ở thanh trạng thái cũ).
struct ShortcutHelpButton: View {
    let board: Bool
    @State private var shown = false
    @Environment(\.tabIsSelected) private var isSelected

    var body: some View {
        IconButton(symbol: "questionmark", selected: shown, help: "Phím tắt") { shown.toggle() }
            .popover(isPresented: $shown.whenSelected(isSelected), arrowEdge: .bottom) { ShortcutHelp(board: board) }
    }
}

struct ShortcutHelp: View {
    let board: Bool

    private var groups: [(String, [(String, String)])] {
        var nav: [(String, String)] = [
            ("Space", "Giữ để cuộn bằng bất kỳ công cụ nào"),
            ("⌘ =  /  ⌘ −", "Phóng to / thu nhỏ"),
            ("⌘ 0", board ? "Vừa nội dung" : "Vừa chiều rộng"),
            ("⌘ 1", "Kích thước thật (100%)"),
        ]
        if board { nav.append(("⌘ + cuộn, chụm", "Phóng quanh con trỏ")) }
        var doc: [(String, String)] = [
            ("⌘ V", "Dán ảnh / chữ"),
            ("⇧ ⌘ I", "Chèn ảnh"),
            ("⇧ ⌘ O", "Nhập PDF / Word"),
            ("⌘ E", "Xuất PDF"),
            ("⇧ ⌘ L", "Về thư viện"),
        ]
        if !board { doc.insert(("⇧ ⌘ N", "Thêm trang mới"), at: 0) }
        return [
            ("Công cụ", [("P", "Bút (kiểu đang dùng)"),
                         ("B", PenStyle.ballpoint.title), ("C", PenStyle.pencil.title),
                         ("M", PenStyle.fountain.title), ("N", PenStyle.dashed.title),
                         ("H", "Bút dạ quang (giữ ⇧ để kẻ thẳng)"), ("S", "Hình"), ("E", "Tẩy"),
                         ("L", "Chọn (lasso)"), ("T", "Chữ"), ("G", "Cuộn")]),
            ("Chỉnh sửa", [("⌘ Z  /  ⇧ ⌘ Z", "Hoàn tác / làm lại"), ("⌘ D", "Nhân bản vùng chọn"),
                           ("⌫", "Xoá vùng chọn"), ("Esc", "Bỏ chọn")]),
            ("Chữ (khi đang soạn)", [("⌘ B", "Đậm"), ("⌘ I", "Nghiêng"), ("⌘ U", "Gạch chân")]),
            ("Xem", nav),
            (board ? "Bảng" : "Sổ tay", doc),
            ("Tab và cửa sổ", [
                ("⌘ T", "Tab mới"),
                ("⌃ ⌘ N", "Cửa sổ mới"),
                ("⌘ W", "Đóng tab"),
                ("⇧ ⌘ W", "Đóng cửa sổ"),
                ("⌃ Tab  /  ⌃ ⇧ Tab", "Tab kế / tab trước"),
                ("⇧ ⌘ ]  /  ⇧ ⌘ [", "Tab kế / tab trước"),
                ("⌃ 1 … ⌃ 8,  ⌃ 9", "Tab thứ 1…8, tab cuối"),
            ]),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Phím tắt").font(Theme.Fonts.title).foregroundStyle(Theme.textPrimary)
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) { group(groups[0]); group(groups[1]); group(groups[2]) }
                VStack(alignment: .leading, spacing: 14) { group(groups[3]); group(groups[4]); group(groups[5]) }
            }
        }
        .padding(20)
        .frame(width: 600, alignment: .leading)
    }

    private func group(_ g: (String, [(String, String)])) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(g.0.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.textTertiary)
            ForEach(g.1, id: \.0) { key, text in
                HStack(spacing: 10) {
                    Text(key)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 26, minHeight: 20)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.hover))
                        .fixedSize()
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
