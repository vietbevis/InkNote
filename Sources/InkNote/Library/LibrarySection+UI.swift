import InkNoteCore
import SwiftUI

/// Chuỗi hiển thị (tiếng Việt) và biểu tượng cho mục thư viện / cách sắp xếp.
extension LibrarySection {
    /// Các mục duyệt sổ (thanh bên liệt kê chúng, rồi một đường kẻ, rồi mới tới "Đã xoá gần đây").
    static let browsing: [LibrarySection] = [.all, .notebooks, .whiteboards, .recent]

    var title: String {
        switch self {
        case .all: return "Tất cả"
        case .notebooks: return "Sổ tay"
        case .whiteboards: return "Bảng trắng"
        case .recent: return "Gần đây"
        case .trash: return "Đã xoá gần đây"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .notebooks: return "book.closed"
        case .whiteboards: return "scribble.variable"
        case .recent: return "clock"
        case .trash: return "trash"
        }
    }

    func subtitle(count: Int) -> String {
        switch self {
        case .all: return count == 0 ? "Chưa có mục nào" : "\(count) mục"
        case .notebooks: return "\(count) sổ tay"
        case .whiteboards: return "\(count) bảng trắng"
        case .recent: return "\(count) mục sửa trong 7 ngày qua"
        case .trash: return count == 0 ? "Trống" : "\(count) mục · tự xoá sau 30 ngày"
        }
    }
}

extension LibrarySort {
    var title: String {
        switch self {
        case .modified: return "Mới sửa"
        case .title: return "Tên A–Z"
        }
    }
}

/// "2 giờ trước", "hôm qua"… (formatter dùng chung, không tạo trong body).
enum RelativeDate {
    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.unitsStyle = .full
        f.dateTimeStyle = .named
        return f
    }()

    @MainActor static func string(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "vừa xong" }
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
