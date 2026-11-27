import Foundation
import InkNoteCore

/// Bỏ view của các tab nền (cả app): rảnh quá `retention.idleLimit`, quá `retention.maxLiveViews` view, hoặc khi hệ
/// thống báo áp lực bộ nhớ. Tab đang chọn ở mỗi cửa sổ và tab bận không bao giờ bị bỏ; bỏ view không đóng editor,
/// không lưu, không đụng tới bảng sổ đang mở. Chọn lại tab thì view được dựng lại.
@MainActor
final class TabViewKeeper {
    unowned let manager: WindowManager
    /// Cảnh DEBUG đổi giới hạn (vd. `idleLimit: 1`).
    var retention = TabViewRetention()
    var now: () -> Date = Date.init

    private let pressureSource: DispatchSourceMemoryPressure
    private var timer: Timer?
    private var evaluationScheduled = false

    init(manager: WindowManager) {
        self.manager = manager
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressureSource = source
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.discardForMemoryPressure() }
        }
        source.resume()
    }

    deinit {
        pressureSource.cancel()
        timer?.invalidate()
    }

    /// Gom các lần gọi: một `evaluate()` ở lượt kế tiếp của hàng đợi chính.
    func scheduleEvaluation() {
        guard !evaluationScheduled else { return }
        evaluationScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.evaluationScheduled = false
                self.evaluate()
            }
        }
    }

    /// Bỏ view của tab rảnh lâu / vượt giới hạn, rồi hẹn lần kiểm tra kế (lúc tab nền cũ nhất hết hạn rảnh).
    func evaluate() {
        timer?.invalidate()
        timer = nil
        let date = now()
        for id in retention.discards(among: entries, now: date) { discardView(of: id) }
        guard let next = retention.nextCheck(among: entries, now: date) else { return }
        let timer = Timer(fire: max(next, now()), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        timer.tolerance = retention.idleLimit / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Áp lực bộ nhớ: bỏ view của mọi tab nền.
    func discardForMemoryPressure() {
        for id in retention.pressureDiscards(among: entries) { discardView(of: id) }
    }

    /// Số tab đang giữ view (view có và không đang bị bỏ).
    var liveCount: Int { entries.count }

    private func discardView(of tabID: UUID) {
        manager.controller(containing: tabID)?.discardView(of: tabID)
    }

    /// Các tab đang giữ view, theo thứ tự cửa sổ rồi thứ tự trên dải.
    private var entries: [TabViewRetention.Entry] {
        manager.windows.flatMap { c in
            c.orderedTabs.compactMap { tab -> TabViewRetention.Entry? in
                guard let view = tab.view, !view.isDiscarding else { return nil }
                return TabViewRetention.Entry(id: tab.id, isSelected: c.strip.selected == tab.id,
                                              isBusy: tab.isBusy, lastViewed: tab.lastViewed)
            }
        }
    }
}
