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

/// Cấu hình cửa sổ chính một lần: nền, và căn giữa ba nút đèn giao thông theo chiều cao thanh trên cùng.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.backgroundColor = Theme.NS.canvasBackground
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            TrafficLights.layout(in: window)
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { n in
                    guard let w = n.object as? NSWindow else { return }
                    MainActor.assumeIsolated { TrafficLights.layout(in: w) }
                })
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// Đặt lại vị trí ba nút đóng/thu nhỏ/phóng to sao cho tâm của chúng nằm giữa thanh trên cùng 48 pt.
/// Cách làm giống Electron (`trafficLightPosition`): đổi chiều cao vùng chứa thanh tiêu đề, giữ toạ độ x của hệ thống.
@MainActor
enum TrafficLights {
    static func layout(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let container = close.superview?.superview else { return }
        let height = Theme.Chrome.topBarHeight
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (i, type) in buttons.enumerated() {
            guard let b = window.standardWindowButton(type) else { continue }
            let y = ((height - b.frame.height) / 2).rounded()
            let origin = NSPoint(x: 18 + CGFloat(i) * 20, y: y)
            if b.frame.origin != origin { b.setFrameOrigin(origin) }
        }
    }
}
