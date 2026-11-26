import AppKit
import Combine
import InkNoteCore
import SwiftUI

/// Cửa sổ của InkNote (biết controller của nó, để tìm cửa sổ InkNote trong `NSApp.orderedWindows`).
final class InkWindow: NSWindow {
    weak var controller: InkWindowController?
}

/// Một cửa sổ: dải tab có thứ tự + tab đang chọn, nội dung SwiftUI trong `NSHostingView`.
@MainActor
final class InkWindowController: NSObject, ObservableObject, NSWindowDelegate {
    static let minContentSize = NSSize(width: 980, height: 640)

    let id = UUID()
    let window: InkWindow
    unowned let manager: WindowManager
    /// Đổi tab đang chọn → theo dõi tiêu đề của tab mới (trong `didSet`: `$strip` phát trong willSet, lúc đó
    /// `selectedTab` còn là tab cũ).
    @Published private(set) var strip: TabStrip {
        didSet { if strip.selected != oldValue.selected { watchTitle(of: selectedTab) } }
    }
    @Published private(set) var isFullScreen = false
    /// Độ lệch cuộn của thanh tab (Task 7).
    @Published var scrollOffset: CGFloat = 0
    /// Cập nhật trước `strip` khi thêm tab và sau `strip` khi bớt tab, để `strip.selected` luôn có trong đây.
    private(set) var tabs: [UUID: TabModel]
    private var titleWatch: AnyCancellable?

    var selectedTab: TabModel? { strip.selected.flatMap { tabs[$0] } }
    var orderedTabs: [TabModel] { strip.ids.compactMap { tabs[$0] } }

    init(manager: WindowManager, tabs: [TabModel], frame: NSRect) {
        let tabs = tabs.isEmpty ? [TabModel()] : tabs
        self.manager = manager
        self.tabs = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        strip = TabStrip(ids: tabs.map(\.id), selected: tabs.first?.id)
        window = InkWindow(contentRect: frame,
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        super.init()
        window.controller = self
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = Self.minContentSize
        window.title = "InkNote"
        window.delegate = self

        let root = WindowRootView(controller: self)
            .environmentObject(manager)
            .environmentObject(manager.library)
            .tint(Theme.accent)
            .environment(\.hostWindow, window)
            .background { WindowConfigurator() }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.minSize]   // không ghim kích thước cửa sổ theo nội dung
        window.contentView = host
        window.setFrame(frame, display: false)

        watchTitle(of: selectedTab)
    }

    // MARK: - Tab

    func select(_ tabID: UUID) {
        guard tabs[tabID] != nil else { return }
        strip.select(tabID)
    }

    func insertTab(_ tab: TabModel, at index: Int, select: Bool = true) {
        tabs[tab.id] = tab
        strip.insert(tab.id, at: index, select: select)
    }

    func insertTabAfterSelected(_ tab: TabModel, select: Bool = true) {
        tabs[tab.id] = tab
        strip.insertAfterSelected(tab.id, select: select)
    }

    /// Gỡ tab khỏi cửa sổ mà không lưu và không đụng tới bảng sổ đang mở (để chuyển tab sang cửa sổ khác).
    func takeTab(_ tabID: UUID) -> TabModel? {
        guard let tab = tabs[tabID] else { return nil }
        strip.remove(tabID)
        tabs[tabID] = nil
        return tab
    }

    /// Đóng tab (lưu, gỡ khỏi bảng sổ đang mở, đóng cửa sổ khi hết tab). Task 8 viết phần thân.
    @discardableResult
    func closeTab(_ tabID: UUID, force: Bool = false) -> Bool { false }

    /// "Đóng không lưu" sau khi đóng cửa sổ thất bại ở tab `tabID`. Task 11 viết phần thân.
    func closeWindowDiscardingUnsaved(_ tabID: UUID) {}

    /// "Đóng không lưu" sau khi thoát app thất bại ở tab `tabID`. Task 11 viết phần thân.
    func quitDiscardingUnsaved(_ tabID: UUID) {}

    // MARK: - Tiêu đề cửa sổ

    /// Tab thư viện → "InkNote", còn lại → tên tab.
    private func watchTitle(of tab: TabModel?) {
        guard let tab else { titleWatch = nil; return }
        titleWatch = tab.$title
            .combineLatest(tab.$content.map { if case .library = $0 { return true } else { return false } })
            .map { title, isLibrary in isLibrary ? "InkNote" : title }
            .removeDuplicates()
            // `$title`/`$content` phát trong willSet: đặt tiêu đề (và bố cục lại cửa sổ) ở lượt kế tiếp, không ép
            // SwiftUI dựng lại giữa chừng với giá trị cũ.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.setWindowTitle($0) }
    }

    /// Đổi tiêu đề rồi bố cục lại thanh tiêu đề + ba nút đèn giao thông ngay trong cùng lượt runloop.
    private func setWindowTitle(_ title: String) {
        guard window.title != title else { return }
        window.title = title
        window.standardWindowButton(.closeButton)?.superview?.superview?.superview?.layoutSubtreeIfNeeded()
        TrafficLights.layout(in: window)
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeMain(_ notification: Notification) {
        manager.windowDidBecomeMain(self)
    }

    func windowWillEnterFullScreen(_ notification: Notification) { isFullScreen = true }
    func windowWillExitFullScreen(_ notification: Notification) { isFullScreen = false }

    func windowWillClose(_ notification: Notification) {
        // Tạm thời (Task 11 thay bằng closeAllTabs): view canvas bị thu hồi sau đây → chốt mọi sổ khi các host còn sống.
        for tab in orderedTabs {
            if tab.editor?.flushAll() == false { NSLog("InkNote: lưu sổ khi đóng cửa sổ thất bại") }
            manager.registry.releaseAll(tab: tab.id)
        }
        manager.windowWillClose(self)
        // Nội dung SwiftUI giữ controller (vòng tham chiếu) → gỡ sau khi cửa sổ đóng xong.
        DispatchQueue.main.async { [window] in
            window.delegate = nil
            window.contentView = nil
        }
    }
}
