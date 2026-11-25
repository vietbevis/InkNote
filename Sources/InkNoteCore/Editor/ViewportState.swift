import Combine
import CoreGraphics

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
