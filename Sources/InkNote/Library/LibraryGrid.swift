import InkNoteCore
import SwiftUI

/// Lưới thẻ thích ứng (190–240 pt).
struct LibraryGrid: View {
    let items: [NotebookMeta]
    let library: LibraryStore
    let actions: (NotebookMeta) -> CardActions

    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 240), spacing: 28, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 32) {
                ForEach(items) { nb in
                    NotebookCard(meta: nb,
                                 thumbnailURL: library.thumbnailURL(for: nb.id),
                                 version: library.thumbnailVersion,
                                 actions: actions(nb))
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
    }
}

/// Trạng thái trống cho từng mục (và khi tìm không thấy).
struct LibraryEmptyState: View {
    let section: LibrarySection
    let query: String
    let onNewNotebook: () -> Void
    let onNewWhiteboard: () -> Void
    let onImport: () -> Void
    let onClearSearch: () -> Void

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 14) {
            Illustration(symbol: searching ? "magnifyingglass" : section.symbol)
                .padding(.bottom, 6)
            Text(title)
                .font(Theme.Fonts.title)
                .foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HStack(spacing: 8) { buttons }
                .padding(.top, 6)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: -30)
    }

    private var title: String {
        if searching { return "Không tìm thấy “\(query.trimmingCharacters(in: .whitespaces))”" }
        switch section {
        case .all: return "Chưa có sổ tay nào"
        case .notebooks: return "Chưa có sổ tay"
        case .whiteboards: return "Chưa có bảng trắng"
        case .recent: return "Không có gì gần đây"
        }
    }

    private var message: String {
        if searching { return "Thử từ khoá khác — tìm kiếm không phân biệt dấu, ví dụ “giai tich”." }
        switch section {
        case .all: return "Tạo sổ tay để ghi chép, mở một bảng trắng vô hạn, hoặc nhập PDF / Word để viết chú thích lên đó."
        case .notebooks: return "Sổ tay có trang giấy kẻ dòng, ô vuông hoặc chấm. Bạn cũng có thể nhập PDF / Word thành sổ."
        case .whiteboards: return "Bảng trắng là không gian vẽ vô hạn để phác thảo ý tưởng, sơ đồ và ghi chú tự do."
        case .recent: return "Sổ tay và bảng trắng bạn sửa trong 7 ngày qua sẽ hiện ở đây."
        }
    }

    @ViewBuilder private var buttons: some View {
        if searching {
            PillButton(title: "Xoá tìm kiếm", symbol: "xmark", kind: .plain, action: onClearSearch)
        } else {
            switch section {
            case .all:
                PillButton(title: "Nhập PDF / Word…", symbol: "square.and.arrow.down", action: onImport)
                PillButton(title: "Bảng trắng mới", symbol: "scribble.variable", action: onNewWhiteboard)
                PillButton(title: "Sổ tay mới", symbol: "plus", kind: .accent, action: onNewNotebook)
            case .notebooks:
                PillButton(title: "Nhập PDF / Word…", symbol: "square.and.arrow.down", action: onImport)
                PillButton(title: "Sổ tay mới", symbol: "plus", kind: .accent, action: onNewNotebook)
            case .whiteboards:
                PillButton(title: "Bảng trắng mới", symbol: "plus", kind: .accent, action: onNewWhiteboard)
            case .recent:
                EmptyView()
            }
        }
    }
}

/// Minh hoạ ghép từ SF Symbols: vòng tròn accent nhạt, trang giấy nghiêng phía sau, biểu tượng chính.
private struct Illustration: View {
    let symbol: String
    var body: some View {
        ZStack {
            Circle().fill(Theme.accentSoft).frame(width: 112, height: 112)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surface)
                .frame(width: 50, height: 64)
                .rotationEffect(.degrees(-10))
                .offset(x: -14, y: 2)
                .themeShadow(.soft)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surfaceElevated)
                .frame(width: 54, height: 68)
                .rotationEffect(.degrees(6))
                .offset(x: 10, y: -2)
                .themeShadow(.soft)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .rotationEffect(.degrees(6))
                        .offset(x: 10, y: -2)
                }
        }
        .accessibilityHidden(true)
    }
}
