#if DEBUG || INKNOTE_PROBE
import CoreGraphics
import Foundation

/// Chỉ có trong bản debug (hoặc build với `-Xswiftc -DINKNOTE_PROBE`): ghi thời gian chờ/render của
/// `PDFRenderService` để đo hiệu năng cuộn (xem `ScrollBench` trong app). Tắt mặc định, chi phí gần như bằng 0.
public enum RenderProbe {
    public struct Event: Sendable {
        public let priority: RenderPriority
        public let bucket: CGFloat
        /// Từ lúc xếp hàng tới lúc bắt đầu render.
        public let waitMs: Double
        /// Thời gian render thật (mở trang + vẽ vào bitmap).
        public let renderMs: Double
        public let pixels: Int
        public let at: Double
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var events: [Event] = []
    nonisolated(unsafe) private static var on = false

    public static var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); on = newValue; lock.unlock() }
    }

    public static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    static func record(priority: RenderPriority, bucket: CGFloat, enqueued: Double, started: Double, finished: Double, pixels: Int) {
        lock.lock(); defer { lock.unlock() }
        guard on else { return }
        events.append(Event(priority: priority, bucket: bucket, waitMs: started - enqueued,
                            renderMs: finished - started, pixels: pixels, at: finished))
    }

    public static func drain() -> [Event] {
        lock.lock(); defer { lock.unlock() }
        let e = events; events = []; return e
    }
}
#endif
