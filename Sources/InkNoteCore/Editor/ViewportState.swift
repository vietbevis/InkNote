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

/// Vị trí nhìn của sổ (trang + độ lệch trong trang + thu phóng) — canvas lưu khi bị thu hồi (tab bị ẩn)
/// và khôi phục khi dựng lại, để người dùng quay lại đúng chỗ đang xem.
public struct NotebookViewPosition: Equatable, Sendable {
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
}
