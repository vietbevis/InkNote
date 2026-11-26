import AppKit
import SwiftUI

/// Trạng thái mà view của một tab cần biết về chỗ nó đang được hiện: có phải tab đang chọn không, còn dựng nội dung
/// không, đang nằm trong cửa sổ nào.
@MainActor
final class TabViewContext: ObservableObject {
    @Published var isSelected = false
    /// `false` → `TabHostRoot` không dựng gì (SwiftUI gỡ canvas và mọi view bên trong).
    @Published var isLive = true
    weak var window: NSWindow? { willSet { objectWillChange.send() } }
}

/// View của một tab, sống cùng tab (kể cả khi tab chuyển sang cửa sổ khác): một `NSHostingView` riêng, chỉ ẩn/hiện
/// khi đổi tab chứ không dựng lại, nên canvas, vị trí cuộn và độ phóng được giữ nguyên.
@MainActor
final class TabViewHost {
    let context: TabViewContext
    let hostingView: NSHostingView<TabHostRoot>

    init(tab: TabModel, manager: WindowManager) {
        #if DEBUG
        ViewBuildProbe.hosts += 1
        #endif
        let context = TabViewContext()
        self.context = context
        hostingView = NSHostingView(rootView: TabHostRoot(tab: tab, manager: manager, context: context))
        hostingView.sizingOptions = []   // lớp tab đặt khung; không ghim kích thước cửa sổ theo nội dung
        hostingView.autoresizingMask = [.width, .height]
    }

    /// Đặt view vào lớp tab của `window` (chuyển từ cửa sổ khác nếu cần), lấp kín lớp đó.
    func attach(to layer: NSView, in window: NSWindow) {
        if hostingView.superview !== layer { layer.addSubview(hostingView) }
        hostingView.frame = layer.bounds
        if context.window !== window { context.window = window }
    }

    func show() {
        hostingView.isHidden = false
        if !context.isSelected { context.isSelected = true }
    }

    func hide() {
        hostingView.isHidden = true
        if context.isSelected { context.isSelected = false }
    }

    /// Đóng tab: gỡ nội dung (canvas tháo xuống) rồi gỡ view khỏi cửa sổ.
    func tearDown() {
        context.isLive = false
        hostingView.removeFromSuperview()
    }
}

/// Gốc SwiftUI của view một tab: nội dung tab cùng các đối tượng môi trường mà cửa sổ trước đây cấp.
struct TabHostRoot: View {
    let tab: TabModel
    let manager: WindowManager
    @ObservedObject var context: TabViewContext

    var body: some View {
        if context.isLive {
            TabContentView(tab: tab)
                .environmentObject(manager)
                .environmentObject(manager.library)
                .tint(Theme.accent)
                .environment(\.hostWindow, context.window)
        }
    }
}
