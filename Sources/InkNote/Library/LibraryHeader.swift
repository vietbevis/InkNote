import InkNoteCore
import SwiftUI

/// Đầu trang thư viện: tiêu đề mục + số lượng, ô tìm kiếm, sắp xếp, nút "Mới".
struct LibraryHeader: View {
    let section: LibrarySection
    let count: Int
    @Binding var query: String
    @Binding var sort: LibrarySort
    let busy: Bool
    /// Đang đổi thư mục lưu sổ: nút "Vẽ trên màn hình" mờ.
    var overlayBlocked = false
    let onNewNotebook: () -> Void
    let onNewWhiteboard: () -> Void
    let onImport: () -> Void
    let canEmptyTrash: Bool
    let onEmptyTrash: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(section.title)
                    .font(Theme.Fonts.largeTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(section.subtitle(count: count))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            .layoutPriority(1)
            Spacer(minLength: 16)
            SearchField(text: $query, prompt: "Tìm theo tên")
                .frame(minWidth: 160, idealWidth: 240, maxWidth: 240)
            if section == .trash {
                // Thùng rác luôn xếp theo ngày xoá nên không có menu sắp xếp / "Mới".
                PillButton(title: "Dọn sạch", symbol: "trash", kind: .danger, action: onEmptyTrash)
                    .disabled(!canEmptyTrash || busy)
            } else {
                PillButton(title: "Vẽ trên màn hình", symbol: "pencil.and.scribble") { ScreenOverlayController.shared.toggle() }
                    .help("Vẽ trên màn hình (\(ScreenOverlayHotKey.display))")
                    .disabled(overlayBlocked)
                sortMenu
                newMenu
            }
        }
        .padding(.leading, 32)
        .padding(.trailing, 24)
        .padding(.top, Theme.Chrome.tabBarHeight + 18)
        .padding(.bottom, 18)
        .background { WindowDragArea() }
    }

    private var sortMenu: some View {
        PillMenu {
            Picker("Sắp xếp", selection: $sort) {
                ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(sort.title, systemImage: "arrow.up.arrow.down")
        }
        .help("Sắp xếp")
        .accessibilityLabel("Sắp xếp: \(sort.title)")
    }

    /// Nút chính: bấm = sổ tay mới; mũi tên = menu (sổ tay / bảng trắng / nhập tài liệu).
    private var newMenu: some View {
        HStack(spacing: 0) {
            Button(action: onNewNotebook) {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                    Text("Mới").font(.system(size: 13, weight: .semibold))
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Sổ tay mới (⌘N)")
            Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 16)
            Menu {
                Button("Sổ tay mới", systemImage: "book.closed", action: onNewNotebook)
                Button("Bảng trắng mới", systemImage: "scribble.variable", action: onNewWhiteboard)
                Divider()
                Button("Nhập PDF / Word…", systemImage: "square.and.arrow.down", action: onImport)
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .tint(.white)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .help("Tạo mới hoặc nhập tài liệu")
            .accessibilityLabel("Tạo mới hoặc nhập tài liệu")
        }
        .foregroundStyle(Theme.onAccent)
        .background(Capsule().fill(Theme.accent))
        .themeShadow(.soft)
        .disabled(busy)
    }
}
