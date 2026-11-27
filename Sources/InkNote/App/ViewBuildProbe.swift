#if DEBUG
import Darwin

/// Chỉ trong bản debug: đếm số lần dựng view của tab, để cảnh `keep` của `SnapshotDriver` kiểm tra rằng chuyển tab,
/// chuyển tab giữa các cửa sổ, đổi cửa sổ trước hay thu nhỏ cửa sổ không dựng lại gì.
/// `hosts`: `TabViewHost` mới; `canvases`: `makeNSView` của canvas sổ tay / bảng trắng; `bodies`: `TabContentView.body`;
/// `hiddenTileUpdates`: lần bảng trắng đang ẩn (tab nền) vẫn chạy cập nhật tile; `hiddenPageViews` / `hiddenPDFRenders`:
/// view trang dựng thêm / yêu cầu render nền PDF của canvas sổ tay đang ẩn.
@MainActor
enum ViewBuildProbe {
    static var hosts = 0, canvases = 0, bodies = 0
    static var hiddenTileUpdates = 0
    static var hiddenPageViews = 0, hiddenPDFRenders = 0

    static func reset() {
        hosts = 0
        canvases = 0
        bodies = 0
        hiddenTileUpdates = 0
        hiddenPageViews = 0
        hiddenPDFRenders = 0
    }

    /// Bộ nhớ của tiến trình (`phys_footprint`, như Activity Monitor), MiB; -1 nếu không đọc được.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint / 1_048_576)
    }
}
#endif
