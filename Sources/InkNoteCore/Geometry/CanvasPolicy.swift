import Foundation

/// Kế hoạch dựng/thu hồi view trang: chỉ số cần tạo, cần giữ, cần thu hồi.
public struct ViewRecyclingPlan: Equatable, Sendable {
    public var create: [Int]
    public var keep: Set<Int>
    public var recycle: [Int]
}

/// Quyết định thuần (test được) cho `CanvasCoordinator`: trang bận không bao giờ bị thu hồi;
/// số view sống bị chặn trên `maxLive` (các trang gần `focus` nhất được ưu tiên).
public enum ViewRecyclingPolicy {
    public static func plan(visible: Range<Int>, busy: Set<Int>, current: Set<Int>,
                            focus: Int, maxLive: Int) -> ViewRecyclingPlan {
        var keep = busy
        let slots = max(maxLive - busy.count, 0)
        let wanted = visible.filter { !busy.contains($0) }
        if wanted.count <= slots {
            keep.formUnion(wanted)
        } else {
            keep.formUnion(wanted.sorted { (abs($0 - focus), $0) < (abs($1 - focus), $1) }.prefix(slots))
        }
        return ViewRecyclingPlan(create: keep.subtracting(current).sorted(), keep: keep,
                                 recycle: current.subtracting(keep).sorted())
    }
}

/// Debounce với đồng hồ và bộ hẹn giờ có thể thay thế (để test). Gọi `trigger()` mỗi lần có thay đổi;
/// `action` chạy đúng một lần sau `delay` giây không có thay đổi mới.
public final class Debouncer {
    private let delay: TimeInterval
    private let clock: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let action: () -> Void
    private var last: TimeInterval?
    private var armed = false

    public init(delay: TimeInterval,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { d, b in
                    DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: b)
                },
                action: @escaping () -> Void) {
        self.delay = delay; self.clock = clock; self.schedule = schedule; self.action = action
    }

    /// Đã yên đủ `delay` kể từ lần thay đổi cuối chưa.
    public var isIdle: Bool {
        guard let last else { return true }
        return clock() - last >= delay - 1e-9
    }

    public func trigger() {
        last = clock()
        guard !armed else { return }
        armed = true
        arm(delay)
    }

    private func arm(_ d: TimeInterval) {
        schedule(d) { [weak self] in self?.fire() }
    }

    private func fire() {
        guard let last else { armed = false; return }
        let idle = clock() - last
        if idle >= delay - 1e-9 {
            armed = false
            self.last = nil
            action()
        } else {
            arm(delay - idle)
        }
    }
}
