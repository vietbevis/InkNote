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

/// Cấu hình cửa sổ chính một lần: nền, tắt tab hệ thống, và căn giữa ba nút đèn giao thông theo chiều cao thanh trên cùng.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ nsView: Probe, context: Context) {}

    final class Probe: NSView {
        private var observers: [NSObjectProtocol] = []
        private var titleObservation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.backgroundColor = Theme.NS.canvasBackground
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Tab tự vẽ, không dùng tab hệ thống.
            window.tabbingMode = .disallowed
            TrafficLights.layout(in: window)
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
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { n in
                    guard let w = n.object as? NSWindow else { return }
                    MainActor.assumeIsolated { TrafficLights.layoutSoon(in: w) }
                })
            }
            // Đổi tiêu đề cửa sổ (mở sổ khác) làm AppKit bố cục lại các nút.
            // Đặt lại ngay (đồng bộ, trước khi vẽ khung kế tiếp) rồi đặt lại lần nữa sau lượt bố cục của AppKit.
            titleObservation = window.observe(\.title, options: [.new]) { w, _ in
                MainActor.assumeIsolated { TrafficLights.layout(in: w) }
                DispatchQueue.main.async { MainActor.assumeIsolated { TrafficLights.layoutSoon(in: w) } }
            }
        }


        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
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

    private static let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    static func layout(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let container = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
        layoutTopBar(in: window, container: container)
    }

    /// Căn giữa ba nút theo thanh trên cùng 48 pt.
    private static func layoutTopBar(in window: NSWindow, container: NSView) {
        let height = Theme.Chrome.topBarHeight
        setFrame(of: container, height: height, in: window)
        for (i, type) in buttonTypes.enumerated() {
            guard let b = window.standardWindowButton(type) else { continue }
            let y = ((height - b.frame.height) / 2).rounded()
            move(b, to: NSPoint(x: 18 + CGFloat(i) * 20, y: y))
        }
    }

    private static func setFrame(of container: NSView, height: CGFloat, in window: NSWindow) {
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }
    }

    private static func move(_ button: NSView, to origin: NSPoint) {
        if button.frame.origin != origin { button.setFrameOrigin(origin) }
    }
}
