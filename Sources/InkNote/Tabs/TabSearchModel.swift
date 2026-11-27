import Combine
import Foundation
import InkNoteCore

/// Trạng thái của Tìm tab (⌄ đầu thanh tab, ⇧⌘A) của một cửa sổ: truy vấn, hai danh sách (tab đang mở ở mọi cửa sổ,
/// tab đã đóng gần đây) và hàng đang chọn. Mở thì theo dõi tab / cửa sổ / danh sách đã đóng để tự làm mới; đóng thì
/// bỏ theo dõi.
@MainActor
final class TabSearchModel: ObservableObject {
    /// true → `refresh()`, query = "", highlight = first row (or nil).
    @Published var isOpen = false {
        didSet {
            guard isOpen != oldValue else { return }
            if isOpen { opened() } else { stopWatching() }
        }
    }
    /// Change → `refresh()`, highlight = first row (or nil).
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            refresh()
            highlightFirstRow()
        }
    }
    @Published var closedExpanded = true {
        didSet { if closedExpanded != oldValue { clampHighlight() } }
    }
    @Published private(set) var highlight: Int?
    @Published private(set) var openRows: [TabSearch.OpenItem] = []
    @Published private(set) var closedRows: [ClosedTab] = []
    #if DEBUG
    /// Khung chip ⌄ theo toạ độ cửa sổ, gốc trên-trái (chỉ để cảnh `tabsearch` đo). Không `@Published`.
    var debugChipFrame: CGRect = .zero
    #endif

    /// Controller sở hữu model (nên giữ yếu). Mọi theo dõi bị bỏ khi đóng (cửa sổ đóng → `isOpen = false`); một lượt
    /// ghi muộn (vd. `query` từ ô chữ của popover lúc đang đóng) sau khi controller đã mất thì không làm gì.
    private weak var controller: InkWindowController?
    private var watch: Set<AnyCancellable> = []
    /// `$strip` của mọi cửa sổ (nối lại khi danh sách cửa sổ đổi, trong `scheduleRefresh`).
    private var stripWatch: Set<AnyCancellable> = []
    private var watchedWindows: [ObjectIdentifier] = []
    private var refreshScheduled = false

    /// Holds `controller` weakly (the controller owns the model).
    init(controller: InkWindowController) {
        self.controller = controller
    }

    private var manager: WindowManager? { controller?.manager }

    /// Số hàng chọn được bằng phím: tab đang mở + tab đã đóng (khi mục đó mở).
    private var rowCount: Int { openRows.count + (closedExpanded ? closedRows.count : 0) }

    /// Ignored (stays closed) while `manager.drag.isActive`.
    func toggle() {
        guard let manager, !manager.drag.isActive else { return }
        isOpen.toggle()
    }

    func refresh() {
        guard let manager else { return }
        openRows = TabSearch.open(manager.openTabItems(now: Date()), query: query)
        closedRows = TabSearch.closed(manager.recentlyClosed.items, query: query)
    }

    /// Over openRows + (closedExpanded ? closedRows : []), with `TabSearch.movedHighlight`.
    func moveHighlight(_ delta: Int) {
        highlight = TabSearch.movedHighlight(highlight, by: delta, count: rowCount)
    }

    /// Rê chuột lên hàng `row` (chỉ số như `highlight`).
    func hover(row: Int) {
        if row >= 0, row < rowCount, highlight != row { highlight = row }
    }

    /// The highlighted open row → `activate`; a closed row → `reopen`.
    func activateHighlighted() {
        guard let h = highlight else { return }
        if h < openRows.count {
            activate(openTab: openRows[h].id)
        } else if closedExpanded, h - openRows.count < closedRows.count {
            reopen(closedRows[h - openRows.count])
        }
    }

    /// isOpen = false, then manager.reveal(tabID: id).
    func activate(openTab id: UUID) {
        isOpen = false
        manager?.reveal(tabID: id)
    }

    /// Đóng tab (ở bất kỳ cửa sổ nào) rồi làm mới; popover vẫn mở.
    func close(openTab id: UUID) {
        manager?.controller(containing: id)?.closeTabFromCommand(id)
        guard isOpen else { return }   // tab cuối của chính cửa sổ này: cửa sổ đã đóng
        refresh()
        clampHighlight()
    }

    /// isOpen = false, then manager.reopenClosed(item, in: controller).
    func reopen(_ item: ClosedTab) {
        isOpen = false
        guard let controller else { return }
        controller.manager.reopenClosed(item, in: controller)
    }

    // MARK: - Riêng

    private func opened() {
        query = ""
        refresh()
        highlightFirstRow()
        guard let manager else { return }
        manager.recentlyClosed.$items
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &watch)
        // Danh sách cửa sổ / cửa sổ trước đổi (cũng phát khi tab đang chọn của cửa sổ trước đổi tên).
        manager.menu.objectWillChange
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &watch)
        watchStrips()
    }

    private func watchStrips() {
        stripWatch = []
        guard let manager else { watchedWindows = []; return }
        watchedWindows = manager.windows.map(ObjectIdentifier.init)
        for c in manager.windows {
            c.$strip.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &stripWatch)
        }
    }

    private func stopWatching() {
        watch = []
        stripWatch = []
        watchedWindows = []
    }

    /// Gộp các thay đổi trong một lượt, làm mới ở lượt kế tiếp của hàng đợi chính (các `$…` phát trong willSet).
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshScheduled = false
                guard self.isOpen, let manager = self.manager else { return }
                if manager.windows.map(ObjectIdentifier.init) != self.watchedWindows { self.watchStrips() }
                self.refresh()
                self.clampHighlight()
            }
        }
    }

    private func highlightFirstRow() { highlight = rowCount > 0 ? 0 : nil }

    private func clampHighlight() {
        guard let h = highlight else { return }
        highlight = rowCount == 0 ? nil : min(h, rowCount - 1)
    }
}
