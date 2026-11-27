import AppKit
import SwiftUI

/// Vùng trống kéo được cửa sổ (cửa sổ có thanh tiêu đề trong suốt, thanh trên cùng là thanh tab tự vẽ).
/// Nhấp đúp = phóng to/thu nhỏ cửa sổ theo cài đặt hệ thống. Hoạt động trên macOS 14 (không cần WindowDragGesture).
/// `onScroll`: cuộn chuột/bàn di trên vùng trống (thanh tab dùng để cuộn dải tab); `nil` thì chuyển tiếp như thường.
struct WindowDragArea: NSViewRepresentable {
    var onScroll: ((CGFloat) -> Void)? = nil

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: DragView, context: Context) { nsView.onScroll = onScroll }

    final class DragView: NSView {
        var onScroll: ((CGFloat) -> Void)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func scrollWheel(with event: NSEvent) {
            if let onScroll { onScroll(event.tabBarScrollDelta) } else { super.scrollWheel(with: event) }
        }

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

/// Cấu hình cửa sổ chính một lần: nền, tắt tab hệ thống, và căn giữa ba nút đèn giao thông theo chiều cao thanh tab.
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
            // `titlebarAppearsTransparent`, `titleVisibility`, `tabbingMode`: do `InkWindowController.init` đặt.
            TrafficLights.layout(in: window)
            // Không tự đặt con trỏ vào ô tìm kiếm khi mở cửa sổ.
            // Chỉ bỏ con trỏ nếu ô chữ đã nhận tiêu điểm; không giật tiêu điểm khỏi canvas.
            DispatchQueue.main.async { [weak window] in
                if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
            }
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

/// Đặt lại vị trí ba nút đóng/thu nhỏ/phóng to sao cho tâm của chúng nằm giữa thanh tab 36 pt.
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
        (window as? InkWindow)?.controller?.trafficLightsDidLayout()
    }

    /// Căn giữa ba nút theo thanh tab 36 pt.
    private static func layoutTopBar(in window: NSWindow, container: NSView) {
        let height = Theme.Chrome.tabBarHeight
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
