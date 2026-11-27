import AppKit
import InkNoteCore

/// Hẹn giờ "giữ yên để nắn hình" dùng chung cho trang và bảng trắng. Chỉ hoạt động giữa `begin()` (nhấn chuột bằng bút)
/// và `cancel()` (nhả chuột, đổi công cụ, thu hồi / gỡ view): sau `cancel()` không bao giờ tự hẹn lại trong cùng một nét.
@MainActor
final class HoldSnapTimer {
    private var timer: Timer?
    private var scheduledToken = -1
    private var armed = false
    private let invalidate: (CGRect?) -> Void

    /// `invalidate` nhận vùng bẩn mà `holdElapsed` trả về (cùng cách view xử lý vùng bẩn của `dragged`).
    init(invalidate: @escaping (CGRect?) -> Void) { self.invalidate = invalidate }

    /// Gọi khi bắt đầu một nét bút (trước `interaction.down`).
    func begin() {
        cancel()
        armed = true
    }

    /// Gọi sau `down` và mỗi `dragged`: hẹn lại khi `holdToken` đổi.
    func afterEvent(_ interaction: CanvasInteraction) {
        let token = interaction.holdToken
        guard armed, token != scheduledToken else { return }
        timer?.invalidate()
        scheduledToken = token
        let t = Timer(timeInterval: CanvasInteraction.holdDelay, repeats: false) { [weak self, weak interaction] _ in
            MainActor.assumeIsolated {
                guard let self, self.armed else { return }
                self.timer = nil
                self.invalidate(interaction?.holdElapsed(token: token))
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        scheduledToken = -1
        armed = false
    }
}
