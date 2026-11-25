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

/// Khoảng từ đỉnh cửa sổ tới đáy thanh tab hệ thống (0 khi thanh tab ẩn) — `RootView` truyền xuống cho các thanh trên cùng.
private struct TabBarInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var tabBarInset: CGFloat {
        get { self[TabBarInsetKey.self] }
        set { self[TabBarInsetKey.self] = newValue }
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
            lastInset = -1   // cửa sổ mới (hoặc gắn lại) → báo lề trên cho @State mới dù giá trị trùng lần trước
            guard let window else { return }
            window.backgroundColor = Theme.NS.canvasBackground
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Các cửa sổ InkNote gộp chung thành tab hệ thống (⌘T, kéo tab ra/gộp lại).
            window.tabbingIdentifier = "InkNote.main"
            window.tabbingMode = .automatic
            WindowTabs.adoptIfRequested(window)
            // Đo bố cục nút của hệ thống trước khi ta dời nút lần đầu (dùng lại khi thanh tab hiện).
            TrafficLights.captureSystemLayout(from: window)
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
/// Yêu cầu hết hạn sau `requestLifetime` (vd. không ai đáp lệnh vì đang mở sheet) → không bao giờ gộp nhầm một cửa sổ
/// mở sau đó vì lý do khác (Dock, ⌘N…).
@MainActor
enum WindowTabs {
    private struct Request {
        let id: UUID
        weak var host: NSWindow?
    }

    private static var pending: Request?
    private static let requestLifetime: TimeInterval = 1

    static func openNewTab() {
        // Đang mở sheet thì cửa sổ key là sheet → lấy cửa sổ cha của nó.
        guard let key = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let host = key.sheetParent ?? key
        let id = UUID()
        pending = Request(id: id, host: host)
        guard NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil) else {
            pending = nil   // không ai đáp lệnh
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + requestLifetime) {
            MainActor.assumeIsolated { if pending?.id == id { pending = nil } }
        }
    }

    /// Gọi khi một cửa sổ mới vừa nhận `WindowConfigurator` (đã có `tabbingIdentifier`).
    static func adoptIfRequested(_ window: NSWindow) {
        guard let request = pending else { return }
        guard let host = request.host, host !== window else { return }
        pending = nil
        guard host.tabbingIdentifier == window.tabbingIdentifier else { return }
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
    /// Với `fullSizeContentView`, `contentLayoutRect` chừa phần thanh tiêu đề + thanh tab ở trên. AppKit tính nó theo
    /// mô hình thanh tiêu đề của riêng nó, không theo khung vùng chứa nút mà `layout` đổi (đã đo: đặt vùng chứa cao 90 pt,
    /// `contentLayoutRect` không đổi) → không có vòng lặp đo ↔ bố cục.
    static func tabBarInset(in window: NSWindow) -> CGFloat {
        guard isTabBarVisible(in: window) else { return 0 }
        return max(0, (window.frame.height - window.contentLayoutRect.maxY).rounded())
    }

    /// Bố cục hàng tiêu đề do chính hệ thống đặt: đọc từ cửa sổ đầu tiên trước khi ta dời nút, không tự đoán số.
    private struct SystemTitleRow {
        var height: CGFloat
        /// x của nút đóng / thu nhỏ / phóng to.
        var buttonX: [CGFloat]
        /// Khoảng từ đỉnh hàng tiêu đề tới đỉnh nút.
        var buttonTop: CGFloat
    }

    private static var systemRow: SystemTitleRow?
    /// Các cửa sổ ta đã dời nút (khung của chúng không còn là bố cục hệ thống, không đo từ đó).
    private static let adjusted = NSHashTable<NSWindow>.weakObjects()
    private static let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    /// Ghi lại bố cục hàng tiêu đề của hệ thống từ một cửa sổ chưa bị ta chỉnh (một lần cho cả app).
    static func captureSystemLayout(from window: NSWindow) {
        guard systemRow == nil, !adjusted.contains(window), !window.styleMask.contains(.fullScreen),
              !isTabBarVisible(in: window),
              let container = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
        let buttons = buttonTypes.compactMap { window.standardWindowButton($0) }
        let height = container.frame.height
        guard buttons.count == buttonTypes.count, height > 0,
              buttons.allSatisfy({ $0.frame.width > 0 && $0.frame.maxY <= height }) else { return }
        systemRow = SystemTitleRow(height: height, buttonX: buttons.map(\.frame.minX),
                                   buttonTop: height - buttons[0].frame.maxY)
    }

    static func layout(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let container = close.superview?.superview else { return }
        if isTabBarVisible(in: window) {
            layoutWithTabBar(in: window, container: container, titlebar: close.superview)
        } else {
            layoutTopBar(in: window, container: container)
        }
    }

    /// Thanh tab ẩn: căn giữa ba nút theo thanh trên cùng 48 pt.
    private static func layoutTopBar(in window: NSWindow, container: NSView) {
        let height = Theme.Chrome.topBarHeight
        setFrame(of: container, height: height, in: window)
        for (i, type) in buttonTypes.enumerated() {
            guard let b = window.standardWindowButton(type) else { continue }
            let y = ((height - b.frame.height) / 2).rounded()
            move(b, to: NSPoint(x: 18 + CGFloat(i) * 20, y: y))
        }
    }

    /// Thanh tab hiện: trả ba nút về chỗ hệ thống (hàng tiêu đề phía trên thanh tab), vùng chứa phủ hàng tiêu đề + thanh tab.
    /// Phải đặt tường minh: cửa sổ đang ở khung 48 pt mà được gộp thành tab (Window ▸ Gộp tất cả cửa sổ) giữ nguyên chỗ
    /// cũ, AppKit không tự bố cục lại. Chưa đo được bố cục hệ thống → không đụng gì, để AppKit tự lo.
    private static func layoutWithTabBar(in window: NSWindow, container: NSView, titlebar: NSView?) {
        guard let row = systemRow else { return }
        let height = tabBarInset(in: window)
        guard height > row.height else { return }
        setFrame(of: container, height: height, in: window)
        if let titlebar { pinTabBarRow(in: titlebar) }
        for (i, type) in buttonTypes.enumerated() where i < row.buttonX.count {
            guard let b = window.standardWindowButton(type) else { continue }
            move(b, to: NSPoint(x: row.buttonX[i], y: height - row.buttonTop - b.frame.height))
        }
    }

    /// Cửa sổ ở khung 48 pt được gộp thành tab: AppKit đặt hàng thanh tab tính từ đỉnh theo khung cũ (lệch xuống 8 pt,
    /// che mép trên nội dung) rồi giữ độ lệch. Chỉ chỉnh đúng hàng con trực tiếp của thanh tiêu đề có chứa `NSTabBar`
    /// (nhận ra chắc chắn theo lớp); không tìm thấy lớp/hàng đó → không làm gì.
    private static func pinTabBarRow(in titlebar: NSView) {
        guard let tabBarClass = NSClassFromString("NSTabBar") else { return }
        func containsTabBar(_ v: NSView, depth: Int) -> Bool {
            v.isKind(of: tabBarClass) || (depth > 0 && v.subviews.contains { containsTabBar($0, depth: depth - 1) })
        }
        let rows = titlebar.subviews.filter { containsTabBar($0, depth: 4) }
        guard rows.count == 1, let row = rows.first, row.frame.minY != 0 else { return }
        row.setFrameOrigin(NSPoint(x: row.frame.minX, y: 0))
    }

    private static func setFrame(of container: NSView, height: CGFloat, in window: NSWindow) {
        adjusted.add(window)
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }
    }

    private static func move(_ button: NSView, to origin: NSPoint) {
        if button.frame.origin != origin { button.setFrameOrigin(origin) }
    }
}
