import AppKit
import SwiftUI

/// Vùng trống kéo được cửa sổ (cửa sổ dùng `.hiddenTitleBar`, thanh trên cùng tự vẽ).
/// Nhấp đúp = phóng to/thu nhỏ cửa sổ theo cài đặt hệ thống. Hoạt động trên macOS 14 (không cần WindowDragGesture).
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { window.performMiniaturize(nil) } else if action != "None" { window.performZoom(nil) }
                return
            }
            window.performDrag(with: event)
        }
    }
}

/// Cấu hình cửa sổ chính một lần: nền, gộp tab hệ thống, và căn giữa ba nút đèn giao thông theo chiều cao thanh trên cùng.
/// Báo lên `onTabBarInsetChange` khoảng từ đỉnh cửa sổ tới đáy thanh tab (0 khi thanh tab ẩn) để đẩy thanh trên cùng xuống.
struct WindowConfigurator: NSViewRepresentable {
    var onTabBarInsetChange: (CGFloat) -> Void = { _ in }

    func makeNSView(context: Context) -> Probe {
        let p = Probe()
        p.onTabBarInsetChange = onTabBarInsetChange
        return p
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.onTabBarInsetChange = onTabBarInsetChange
    }

    final class Probe: NSView {
        var onTabBarInsetChange: (CGFloat) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []
        private var titleObservation: NSKeyValueObservation?
        /// KVO trên nhóm tab hiện tại (thanh tab hiện/ẩn, số tab). Nhóm đổi khi kéo tab ra/gộp vào → gắn lại.
        private var tabObservations: [NSKeyValueObservation] = []
        private weak var observedTabGroup: NSWindowTabGroup?
        private var lastInset: CGFloat = -1

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            tabObservations = []
            observedTabGroup = nil
            guard let window else { return }
            window.backgroundColor = Theme.NS.canvasBackground
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Các cửa sổ InkNote gộp chung thành tab hệ thống (⌘T, kéo tab ra/gộp lại).
            window.tabbingIdentifier = "InkNote.main"
            window.tabbingMode = .automatic
            WindowTabs.adoptIfRequested(window)
            TrafficLights.layout(in: window)
            observeTabGroup(of: window)
            refreshTabBarInset()
            // Không tự đặt con trỏ vào ô tìm kiếm khi mở cửa sổ.
            DispatchQueue.main.async { [weak window] in window?.makeFirstResponder(nil) }
            // AppKit tự đặt lại khung vùng chứa nút khi bố cục lại thanh tiêu đề → theo dõi và đặt lại.
            var watched: [NSView] = [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
            if let container = window.standardWindowButton(.closeButton)?.superview?.superview { watched.append(container) }
            for view in watched {
                view.postsFrameChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak window] _ in
                    MainActor.assumeIsolated { if let window { TrafficLights.layoutSoon(in: window) } }
                })
            }
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                                              NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] n in
                    guard let w = n.object as? NSWindow else { return }
                    MainActor.assumeIsolated {
                        TrafficLights.layoutSoon(in: w)
                        // Kéo tab ra/gộp tab đổi nhóm tab của cửa sổ → gắn lại KVO, cập nhật lề trên.
                        self?.observeTabGroup(of: w)
                        self?.refreshTabBarInsetSoon()
                    }
                })
            }
            // Đổi tiêu đề cửa sổ (mở sổ khác) làm AppKit bố cục lại các nút.
            // Đặt lại ngay (đồng bộ, trước khi vẽ khung kế tiếp) rồi đặt lại lần nữa sau lượt bố cục của AppKit.
            titleObservation = window.observe(\.title, options: [.new]) { w, _ in
                MainActor.assumeIsolated { TrafficLights.layout(in: w) }
                DispatchQueue.main.async { MainActor.assumeIsolated { TrafficLights.layoutSoon(in: w) } }
            }
        }

        /// Theo dõi nhóm tab của cửa sổ: thanh tab hiện/ẩn và danh sách tab.
        private func observeTabGroup(of window: NSWindow) {
            guard let group = window.tabGroup, group !== observedTabGroup else { return }
            observedTabGroup = group
            let changed: (NSWindowTabGroup) -> Void = { [weak self, weak window] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let window else { return }
                        // Nhóm cũ có thể đã bị bỏ (tab vừa kéo ra) → gắn lại nhóm hiện tại.
                        self.observeTabGroup(of: window)
                        TrafficLights.layoutSoon(in: window)
                        self.refreshTabBarInsetSoon()
                    }
                }
            }
            tabObservations = [
                group.observe(\.isTabBarVisible, options: [.new]) { g, _ in changed(g) },
                group.observe(\.windows, options: [.new]) { g, _ in changed(g) },
            ]
        }

        /// Báo lề trên mới nếu khác lần trước.
        private func refreshTabBarInset() {
            guard let window else { return }
            let inset = TrafficLights.tabBarInset(in: window)
            guard inset != lastInset else { return }
            lastInset = inset
            onTabBarInsetChange(inset)
        }

        /// Đo ngay và đo lại sau lượt bố cục thanh tiêu đề của AppKit (thanh tab hiện ra có hoạt ảnh/bố cục trễ).
        private func refreshTabBarInsetSoon() {
            refreshTabBarInset()
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.refreshTabBarInset() } }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// Mở tab mới: SwiftUI đáp `newWindowForTab:` bằng một cửa sổ mới của `WindowGroup`, nhưng không tự gộp nó thành tab
/// (`tabbingMode = .automatic` chỉ tự gộp khi người dùng chọn "Ưu tiên tab: Luôn luôn" hoặc ở toàn màn hình).
/// → nhớ cửa sổ đang mở lệnh, rồi khi cửa sổ mới gắn `WindowConfigurator` thì gộp nó vào nhóm tab của cửa sổ đó.
@MainActor
enum WindowTabs {
    private static weak var host: NSWindow?

    static func openNewTab() {
        host = NSApp.keyWindow ?? NSApp.mainWindow
        NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil)
    }

    /// Gọi khi một cửa sổ mới vừa nhận `WindowConfigurator` (đã có `tabbingIdentifier`).
    static func adoptIfRequested(_ window: NSWindow) {
        guard let host, host !== window, host.tabbingIdentifier == window.tabbingIdentifier else { return }
        self.host = nil
        host.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Đặt tiêu đề cửa sổ (thay `.navigationTitle`): chỉ đổi khi tiêu đề đã chốt thật sự khác, và bố cục lại thanh tiêu đề
/// + ba nút đèn giao thông ngay trong cùng lượt runloop → không khung hình nào vẽ nút sai chỗ.
/// Khi view bị gỡ (về thư viện) trả tiêu đề về `restoreTitle`.
struct WindowTitle: NSViewRepresentable {
    let title: String
    var restoreTitle = "InkNote"

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.title = title
        v.restoreTitle = restoreTitle
        return v
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.restoreTitle = restoreTitle
        nsView.title = title
        nsView.apply()
    }

    static func dismantleNSView(_ nsView: Probe, coordinator: ()) {
        nsView.restore()
    }

    final class Probe: NSView {
        var title = ""
        var restoreTitle = "InkNote"
        private weak var lastWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { lastWindow = window }
            apply()
        }

        func apply() {
            guard let window else { return }
            setTitle(title, on: window)
        }

        func restore() {
            if let w = window ?? lastWindow { setTitle(restoreTitle, on: w) }
        }

        private func setTitle(_ t: String, on window: NSWindow) {
            guard window.title != t else { return }
            window.title = t
            // Ép AppKit bố cục lại thanh tiêu đề ngay, rồi đặt lại nút trong cùng lượt.
            window.standardWindowButton(.closeButton)?.superview?.superview?.superview?.layoutSubtreeIfNeeded()
            MainActor.assumeIsolated { TrafficLights.layout(in: window) }
        }
    }
}

/// Đặt lại vị trí ba nút đóng/thu nhỏ/phóng to sao cho tâm của chúng nằm giữa thanh trên cùng 48 pt.
/// Cách làm giống Electron (`trafficLightPosition`): đổi chiều cao vùng chứa thanh tiêu đề, giữ toạ độ x của hệ thống.
@MainActor
enum TrafficLights {
    /// Đặt ngay và đặt lại ở vòng runloop kế tiếp (sau lượt bố cục của AppKit).
    static func layoutSoon(in window: NSWindow) {
        layout(in: window)
        DispatchQueue.main.async { [weak window] in
            MainActor.assumeIsolated { if let window { layout(in: window) } }
        }
    }

    /// Thanh tab hệ thống đang hiện (≥ 2 tab, hoặc người dùng bật "Hiện thanh tab").
    static func isTabBarVisible(in window: NSWindow) -> Bool {
        window.tabGroup?.isTabBarVisible ?? false
    }

    /// Khoảng từ đỉnh cửa sổ tới đáy thanh tab (0 khi thanh tab ẩn).
    /// Với `fullSizeContentView`, `contentLayoutRect` chừa phần thanh tiêu đề + thanh tab ở trên.
    static func tabBarInset(in window: NSWindow) -> CGFloat {
        guard isTabBarVisible(in: window) else { return 0 }
        return max(0, (window.frame.height - window.contentLayoutRect.maxY).rounded())
    }

    /// Chiều cao hàng tiêu đề chuẩn của hệ thống (28 pt trên macOS 14/15).
    private static let systemTitleRowHeight: CGFloat = {
        let content = NSRect(x: 0, y: 0, width: 100, height: 100)
        return NSWindow.frameRect(forContentRect: content, styleMask: [.titled]).height - content.height
    }()

    static func layout(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let container = close.superview?.superview else { return }
        // Thanh tab hiện: đèn về chỗ hệ thống (hàng tiêu đề phía trên thanh tab, x = 7/27/47), vùng chứa phủ
        // hàng tiêu đề + thanh tab. Phải đặt tường minh: cửa sổ vừa được gộp thành tab (Window ▸ Gộp tất cả cửa sổ)
        // vẫn giữ khung 48 pt cũ, AppKit không tự bố cục lại.
        // Thanh tab ẩn: căn giữa đèn theo thanh trên cùng 48 pt như cũ.
        let tabs = isTabBarVisible(in: window)
        let height = tabs ? tabBarInset(in: window) : Theme.Chrome.topBarHeight
        let rowHeight = tabs ? systemTitleRowHeight : height
        let left: CGFloat = tabs ? 7 : 18
        guard height >= rowHeight else { return }
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }
        // Cửa sổ đang ở khung 48 pt mà được gộp thành tab: AppKit đặt hàng thanh tab tính từ đỉnh theo khung cũ
        // (48 − 28 − 28 = −8) và giữ độ lệch đó → hàng thanh tab (rộng hết thanh tiêu đề, cao = phần dưới hàng tiêu đề)
        // phải nằm sát đáy vùng tiêu đề.
        if tabs, let titlebar = close.superview {
            for v in titlebar.subviews where v.frame.width == titlebar.bounds.width
                && v.frame.height == height - rowHeight && v.frame.minY != 0 {
                v.setFrameOrigin(NSPoint(x: v.frame.minX, y: 0))
            }
        }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (i, type) in buttons.enumerated() {
            guard let b = window.standardWindowButton(type) else { continue }
            let y = height - rowHeight + ((rowHeight - b.frame.height) / 2).rounded()
            let origin = NSPoint(x: left + CGFloat(i) * 20, y: y)
            if b.frame.origin != origin { b.setFrameOrigin(origin) }
        }
    }
}
