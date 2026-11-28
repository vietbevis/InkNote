import Combine
import CoreGraphics
import Foundation

/// Mức thu phóng hiện tại — đổi theo từng bước pinch nên tách khỏi `NotebookEditor`:
/// chỉ ZoomPill quan sát nó, phần còn lại của chrome không vẽ lại.
@MainActor
public final class ViewportState: ObservableObject {
    @Published public var zoom: CGFloat = 1
    public init() {}
}

/// Trang đang xem (đổi khi cuộn qua trang). Chỉ PagePill / PageSidebar quan sát.
@MainActor
public final class PageCursor: ObservableObject {
    @Published public var index = 0
    public init() {}
}

/// Trạng thái lưu của sổ (hiện ở thanh trên cùng).
public enum SaveState: Equatable, Sendable { case saved, unsaved, saving, failed }

/// Trạng thái lưu nằm ở đối tượng nhỏ riêng: chỉ chỉ báo ở thanh trên cùng quan sát, đổi trạng thái
/// không làm cả EditorView dựng lại. Chỉ gán khi giá trị đổi (markDirty chạy ở mỗi nét vẽ).
@MainActor
public final class SaveStatus: ObservableObject {
    @Published public private(set) var state: SaveState = .saved
    public init() {}
    func set(_ new: SaveState) { if state != new { state = new } }
}

/// Vị trí nhìn của sổ (trang + độ lệch trong trang + thu phóng) — canvas ghi lại khi cuộn/phóng và khi bị thu hồi,
/// lưu ở `view.json` (xem `ViewPositionFile`) và khôi phục khi dựng lại, để người dùng quay lại đúng chỗ đang xem
/// kể cả sau khi đóng tab hoặc thoát app.
public struct NotebookViewPosition: Equatable, Codable, Sendable {
    public var pageIndex: Int, offsetInPage: CGFloat, originX: CGFloat, magnification: CGFloat

    public init(pageIndex: Int, offsetInPage: CGFloat, originX: CGFloat, magnification: CGFloat) {
        self.pageIndex = pageIndex
        self.offsetInPage = offsetInPage
        self.originX = originX
        self.magnification = magnification
    }

    /// pageIndex = layout.pageIndex(atY: origin.y); offsetInPage = origin.y - frames[pageIndex].minY (có thể âm khi ở khe giữa hai trang).
    public init(layout: PageLayout, visibleOrigin: CGPoint, magnification: CGFloat) {
        let i = layout.pageIndex(atY: visibleOrigin.y)
        self.init(pageIndex: i,
                  offsetInPage: layout.frames.indices.contains(i) ? visibleOrigin.y - layout.frames[i].minY : visibleOrigin.y,
                  originX: visibleOrigin.x, magnification: magnification)
    }

    /// pageIndex bị kẹp vào các khung hiện có; layout rỗng → .zero.
    public func visibleOrigin(in layout: PageLayout) -> CGPoint {
        guard !layout.frames.isEmpty else { return .zero }
        let i = min(max(pageIndex, 0), layout.frames.count - 1)
        return CGPoint(x: originX, y: layout.frames[i].minY + offsetInPage)
    }

    /// nil nếu có số không hữu hạn hoặc thu phóng ≤ 0 (file hỏng); pageIndex âm → 0.
    public var sanitized: NotebookViewPosition? {
        guard offsetInPage.isFinite, originX.isFinite, magnification.isFinite, magnification > 0 else { return nil }
        return NotebookViewPosition(pageIndex: max(pageIndex, 0), offsetInPage: offsetInPage,
                                    originX: originX, magnification: magnification)
    }
}

/// Vị trí nhìn của sổ tay lưu riêng trong `view.json` của thư mục sổ (nhỏ, ghi nguyên tử): cuộn/phóng không đụng
/// tới `notebook.json` và không đánh dấu sổ chưa lưu.
public enum ViewPositionFile {
    public static let name = "view.json"

    /// nil nếu không có file hoặc file hỏng; giá trị được làm sạch.
    public static func read(from folder: URL) -> NotebookViewPosition? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
              let pos = try? JSONDecoder().decode(NotebookViewPosition.self, from: data) else { return nil }
        return pos.sanitized
    }

    public static func write(_ position: NotebookViewPosition, to folder: URL) throws {
        guard let pos = position.sanitized else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(pos).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}
