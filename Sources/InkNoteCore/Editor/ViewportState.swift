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
