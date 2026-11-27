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

#if DEBUG
import CoreGraphics
import QuartzCore
import SwiftUI

/// Chỉ trong bản debug: ghi giá trị x nội suy từng khung hình của mỗi tab và của chỗ khoét tab đang chọn (cảnh
/// `tabanim` của `SnapshotDriver`). Khoá `"<id cửa sổ>:<id tab>"` và `"<id cửa sổ>:cutout"`; mẫu của chỗ khoét mang
/// khoá của tab đang chọn (`tag`) để so độ lệch giữa hai bên trong cùng khung hình.
@MainActor
enum TabAnimRecorder {
    struct Sample {
        let time: CFTimeInterval
        let value: CGFloat
        let tag: String?
    }

    struct Summary {
        /// Số khung hình (giá trị khác nhau liên tiếp) nhiều nhất của một khoá.
        var frames = 0
        /// Bước nhảy lớn nhất giữa hai khung liên tiếp của một khoá (pt), kể cả từ giá trị trước bước.
        var maxJump: CGFloat = 0
        /// |x chỗ khoét − x tab đang chọn| lớn nhất trong cùng khung hình.
        var cutoutLag: CGFloat = 0
        /// Bước nhảy lớn nhất của chỗ khoét khi tab đang chọn đổi (chuyển sang tab khác: nhảy theo, như Chrome; không
        /// tính vào `maxJump`).
        var cutoutSwitch: CGFloat = 0
        /// Số tab có x cuối khác x trước bước.
        var moved = 0
        /// x nhỏ nhất của các tab (toạ độ khung nhìn dải tab) trong bước; không có mẫu → `nil`.
        var minX: CGFloat?
    }

    static var isRecording = false
    private static var samples: [String: [Sample]] = [:]
    /// Giá trị mới nhất của mỗi khoá (giữ qua `reset`), và bản chụp của nó lúc `reset` (giá trị trước bước).
    private static var last: [String: Sample] = [:]
    private static var start: [String: Sample] = [:]

    static func record(_ key: String, _ value: CGFloat, tag: String? = nil) {
        guard isRecording else { return }
        if let prev = last[key], abs(prev.value - value) < 0.01, prev.tag == tag { return }
        let sample = Sample(time: CACurrentMediaTime(), value: value, tag: tag)
        samples[key, default: []].append(sample)
        last[key] = sample
    }

    /// View của khoá rời thanh (tab đã co xong, chuyển đi): lần sau nó hiện lại là view mới, không nối tiếp giá trị cũ.
    static func forget(_ key: String) {
        last[key] = nil
    }

    /// View của khoá đang trên thanh (đã ghi, chưa `forget`).
    static func isLive(_ key: String) -> Bool { last[key] != nil }

    static func reset() {
        samples = [:]
        start = last
    }

    /// Tổng kết các khoá của cửa sổ `window` (tiền tố khoá) từ lần `reset` gần nhất.
    static func summary(window: UUID) -> Summary {
        let prefix = window.uuidString + ":"
        let cutoutKey = prefix + "cutout"
        var s = Summary()
        for (key, list) in samples where key.hasPrefix(prefix) {
            s.frames = max(s.frames, list.count)
            if key != cutoutKey, let low = list.map(\.value).min() { s.minX = min(s.minX ?? low, low) }
            var prev = start[key]
            for sample in list {
                if let p = prev {
                    let jump = abs(sample.value - p.value)
                    if key == cutoutKey && sample.tag != p.tag {
                        s.cutoutSwitch = max(s.cutoutSwitch, jump)
                    } else {
                        s.maxJump = max(s.maxJump, jump)
                    }
                }
                prev = sample
            }
        }
        // Mỗi mẫu của chỗ khoét so với giá trị hiện hành của tab đang chọn lúc đó: mẫu của tab trong cùng lượt vẽ (cách
        // < 1,5 ms, dù vẽ trước hay sau chỗ khoét; hai lượt vẽ cách nhau ≥ 2,5 ms), không có thì mẫu mới nhất trước đó.
        for c in samples[cutoutKey] ?? [] {
            guard let tag = c.tag else { continue }
            let list = samples[tag] ?? []
            let sameFrame = list.min { abs($0.time - c.time) < abs($1.time - c.time) }.flatMap { abs($0.time - c.time) < 0.0015 ? $0 : nil }
            let tab = sameFrame ?? list.last { $0.time < c.time } ?? start[tag]
            if let tab { s.cutoutLag = max(s.cutoutLag, abs(c.value - tab.value)) }
        }
        for (key, before) in start where key.hasPrefix(prefix) && key != cutoutKey {
            if let after = last[key], abs(after.value - before.value) > 0.5 { s.moved += 1 }
        }
        return s
    }
}

/// Ghi x nội suy của view nó gắn vào mỗi khung hình (`TabAnimRecorder`); không đổi gì trên view.
struct TabAnimProbe: ViewModifier, Animatable {
    let key: String
    var x: CGFloat
    var tag: String?

    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func body(content: Content) -> some View {
        TabAnimRecorder.record(key, x, tag: tag)
        // Không trả thẳng `content`: SwiftUI coi modifier có `Body == Content` là không làm gì và không gọi `body`.
        return content.transformEffect(.identity)
    }
}
#endif
