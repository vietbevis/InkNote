#if DEBUG
/// Chỉ trong bản debug: đếm số lần dựng view của tab, để cảnh `keep` của `SnapshotDriver` kiểm tra rằng chuyển tab,
/// chuyển tab giữa các cửa sổ, đổi cửa sổ trước hay thu nhỏ cửa sổ không dựng lại gì.
/// `hosts`: `TabViewHost` mới; `canvases`: `makeNSView` của canvas sổ tay / bảng trắng; `bodies`: `TabContentView.body`;
/// `hiddenTileUpdates`: lần bảng trắng đang ẩn (tab nền) vẫn chạy cập nhật tile.
@MainActor
enum ViewBuildProbe {
    static var hosts = 0, canvases = 0, bodies = 0
    static var hiddenTileUpdates = 0

    static func reset() {
        hosts = 0
        canvases = 0
        bodies = 0
        hiddenTileUpdates = 0
    }
}
#endif
