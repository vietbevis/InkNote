import Foundation

/// Gom việc tính lại kiểu chữ trộn (`mixedStyle`) cho thanh tuỳ chọn khi đang soạn hộp chữ.
///
/// - Chỉ đổi vùng chọn (bôi đen, bấm chuột, phím mũi tên): đẩy ngay — thanh tuỳ chọn phản hồi tức thì.
/// - Đang gõ (chữ vừa đổi): mỗi phím vừa đổi chữ vừa dời con trỏ; cả hai chỉ hẹn lại một lần tính sau khi
///   ngừng gõ `delay` giây, để không quét lại các đoạn kiểu và làm SwiftUI vẽ lại thanh công cụ mỗi phím.
/// - Áp kiểu từ thanh tuỳ chọn: `flush()` đẩy ngay và huỷ lần hẹn còn treo.
@MainActor
public final class EditingStyleSync {
    private let delay: TimeInterval
    private let clock: () -> TimeInterval
    private let push: () -> Void
    private var lastTextChange: TimeInterval?
    private var pending = false
    private var debouncer: Debouncer!

    public init(delay: TimeInterval = 0.15,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                schedule: ((TimeInterval, @escaping () -> Void) -> Void)? = nil,
                push: @escaping () -> Void) {
        self.delay = delay; self.clock = clock; self.push = push
        let fire: () -> Void = { [weak self] in MainActor.assumeIsolated { self?.firePending() } }
        // Mặc định: hẹn giờ trên main queue của Debouncer.
        debouncer = schedule.map { Debouncer(delay: delay, clock: clock, schedule: $0, action: fire) }
            ?? Debouncer(delay: delay, clock: clock, action: fire)
    }

    private var isTyping: Bool {
        guard let lastTextChange else { return false }
        return clock() - lastTextChange < delay
    }

    public func textChanged() {
        lastTextChange = clock()
        defer_()
    }

    public func selectionChanged() {
        if isTyping || pending { defer_() } else { push() }
    }

    /// Đẩy ngay (sau khi áp kiểu, bắt đầu/kết thúc soạn).
    public func flush() {
        pending = false
        push()
    }

    private func defer_() {
        pending = true
        debouncer.trigger()
    }

    private func firePending() {
        guard pending else { return }
        pending = false
        push()
    }
}
