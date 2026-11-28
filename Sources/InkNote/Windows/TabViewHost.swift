import AppKit
import Combine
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

private struct TabIsSelectedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// View đang nằm trong tab đang chọn của cửa sổ (`TabHostRoot` đặt theo `TabViewContext.isSelected`; ngoài view của
    /// tab: `true`). Tab nền không trình bày sheet, thông báo, hộp thoại hay popover nào.
    var tabIsSelected: Bool {
        get { self[TabIsSelectedKey.self] }
        set { self[TabIsSelectedKey.self] = newValue }
    }
}

extension Binding where Value == Bool {
    /// Cờ trình bày chỉ bật khi tab đang chọn (`get`: `wrappedValue && selected`). `set` chỉ chuyển tiếp khi tab đang
    /// chọn: trình bày bị tắt vì tab bị ẩn thì giá trị vẫn còn, chọn lại tab thì hiện lại.
    func whenSelected(_ selected: Bool) -> Binding<Bool> {
        Binding(get: { wrappedValue && selected },
                set: { if selected { wrappedValue = $0 } })
    }
}

/// View của một tab, sống cùng tab (kể cả khi tab chuyển sang cửa sổ khác): một `NSHostingView` riêng, chỉ ẩn/hiện
/// khi đổi tab chứ không dựng lại, nên canvas, vị trí cuộn và độ phóng được giữ nguyên.
@MainActor
final class TabViewHost {
    let context: TabViewContext
    let hostingView: NSHostingView<TabHostRoot>
    private weak var tab: TabModel?
    /// View trong tab giữ tiêu điểm bàn phím lúc tab bị ẩn; hiện lại thì trả tiêu điểm cho nó.
    private weak var focusedView: NSView?
    private var busyWatch: AnyCancellable?
    private var contentWatch: AnyCancellable?
    private var focusRequestWatch: AnyCancellable?

    init(tab: TabModel, manager: WindowManager) {
        self.tab = tab
        #if DEBUG
        ViewBuildProbe.hosts += 1
        #endif
        let context = TabViewContext()
        self.context = context
        hostingView = NSHostingView(rootView: TabHostRoot(tab: tab, manager: manager, context: context))
        hostingView.sizingOptions = []   // lớp tab đặt khung; không ghim kích thước cửa sổ theo nội dung
        hostingView.autoresizingMask = [.width, .height]
        // Tab bận không bị bỏ và không được hẹn kiểm tra: hết bận thì xét lại (tab nền có thể đã rảnh quá giới hạn).
        busyWatch = tab.$isBusy.removeDuplicates().dropFirst().filter { !$0 }
            .sink { [weak manager] _ in manager?.tabViews.scheduleEvaluation() }
        // Sổ mở xong sau khi tab đã hiện (`.opening` → `.editor`): canvas xuất hiện muộn, cũng cần tiêu điểm.
        contentWatch = tab.$content.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.focusCanvasIfUnfocused() } }
        }
        // Ô chữ nổi (vd. số trang) kết thúc soạn → yêu cầu trả tiêu điểm cho canvas của chính sổ này.
        focusRequestWatch = NotificationCenter.default.publisher(for: .inkNoteFocusCanvasRequest)
            .sink { [weak self] note in
                guard let self, let editor = self.tab?.editor, note.object as AnyObject? === editor else { return }
                MainActor.assumeIsolated { self.focusCanvasIfUnfocused() }
            }
    }

    /// Đặt view vào lớp tab của `window` (chuyển từ cửa sổ khác nếu cần), lấp kín lớp đó.
    func attach(to layer: NSView, in window: NSWindow) {
        if hostingView.superview !== layer { layer.addSubview(hostingView) }
        hostingView.frame = layer.bounds
        if context.window !== window { context.window = window }
    }

    /// Hiện view; view giữ tiêu điểm lúc ẩn còn trong tab và còn nhận được → trả tiêu điểm cho nó.
    func show() {
        hostingView.isHidden = false
        if !context.isSelected { context.isSelected = true }
        if let view = focusedView, view.isDescendant(of: hostingView), view.acceptsFirstResponder {
            hostingView.window?.makeFirstResponder(view)
        } else {
            focusCanvasIfUnfocused()
        }
        focusedView = nil
    }

    /// Tab sổ đang hiện mà first responder là cửa sổ (hoặc không có) → trao tiêu điểm cho canvas (trang hiện tại /
    /// bảng trắng) để Sửa > Dán và ⌘V có đích. Không bao giờ lấy tiêu điểm của ô chữ / text view đang giữ nó.
    /// Canvas chưa được SwiftUI dựng → thử lại ở lượt runloop kế tiếp.
    func focusCanvasIfUnfocused(retries: Int = 8) {
        guard context.isSelected, let window = hostingView.window, !hostingView.isHidden, tab?.editor != nil else { return }
        if let r = window.firstResponder, r !== window { return }
        if let canvas = canvasToFocus(), canvas.acceptsFirstResponder {
            window.makeFirstResponder(canvas)
        } else if retries > 0 {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.focusCanvasIfUnfocused(retries: retries - 1) }
            }
        }
    }

    private func canvasToFocus() -> NSView? {
        var board: NSView?
        var pages: [PageCanvasView] = []
        func walk(_ v: NSView) {
            if v is WhiteboardView { board = v; return }
            if let p = v as? PageCanvasView { pages.append(p) }
            v.subviews.forEach(walk)
        }
        walk(hostingView)
        if let board { return board }
        let id = tab?.editor?.currentPage?.id
        return pages.first { $0.pageID == id } ?? pages.first
    }

    /// Ẩn view: chốt chữ đang soạn, đưa tiêu điểm bàn phím ra khỏi tab (nhớ view đang giữ nó), rồi ẩn — tab nền không
    /// nhận phím và không trình bày gì.
    func hide() {
        tab?.editor?.endAllTextEditing()
        if let window = hostingView.window, let owner = owningView(of: window.firstResponder),
           owner.isDescendant(of: hostingView) {
            focusedView = owner
            window.makeFirstResponder(nil)
        }
        hostingView.isHidden = true
        if context.isSelected { context.isSelected = false }
    }

    /// View sở hữu `responder`: chính nó nếu là view, field editor → ô chữ đang soạn (delegate của nó).
    private func owningView(of responder: NSResponder?) -> NSView? {
        if let text = responder as? NSTextView, text.isFieldEditor { return text.delegate as? NSView }
        return responder as? NSView
    }

    /// Đang bị bỏ (`discard`) và chưa gỡ khỏi cửa sổ; `revive` huỷ việc bỏ.
    private(set) var isDiscarding = false

    /// Bỏ view của tab nền: gỡ nội dung ngay (SwiftUI tháo canvas, canvas lưu vị trí xem khi còn trong cửa sổ); lượt
    /// kế tiếp của hàng đợi chính, nếu chưa được `revive`, gỡ view khỏi cửa sổ rồi gọi `onRemoved`.
    func discard(onRemoved: @escaping @MainActor () -> Void) {
        isDiscarding = true
        context.isLive = false
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isDiscarding else { return }
                self.hostingView.removeFromSuperview()
                onRemoved()
            }
        }
    }

    /// Huỷ việc bỏ đang chờ (tab được chọn lại trước khi view bị gỡ): dựng lại nội dung.
    func revive() {
        isDiscarding = false
        context.isLive = true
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
                .environment(\.tabIsSelected, context.isSelected)
        }
    }
}

extension Notification.Name {
    /// `object` = `NotebookEditor` cần trả tiêu điểm bàn phím về canvas (xem `TabViewHost.focusCanvasIfUnfocused`).
    static let inkNoteFocusCanvasRequest = Notification.Name("InkNoteFocusCanvasRequest")
}
