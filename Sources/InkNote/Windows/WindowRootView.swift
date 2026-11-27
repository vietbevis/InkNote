import AppKit
import InkNoteCore
import SwiftUI

/// Cửa sổ chứa view (thay cho việc dò `NSApp.windows` / `NSApp.keyWindow`). Giữ yếu để không giữ cửa sổ sống.
private struct HostWindowKey: EnvironmentKey {
    struct Box { weak var window: NSWindow? }
    static let defaultValue = Box()
}

extension EnvironmentValues {
    var hostWindow: NSWindow? {
        get { self[HostWindowKey.self].window }
        set { self[HostWindowKey.self] = HostWindowKey.Box(window: newValue) }
    }
}

/// Phần SwiftUI của một cửa sổ, phủ lên lớp tab (`InkWindowController.tabLayer`: view của mọi tab, chỉ tab đang chọn
/// hiện, lấp cả cửa sổ): thanh tab 36 pt trên cùng (nền nội dung kéo dài lên sau thanh tab, lộ ra ở chỗ khoét của tab
/// đang chọn) và ảnh chụp nội dung khi cửa sổ chạy theo con trỏ.
struct WindowRootView: View {
    @ObservedObject var controller: InkWindowController

    var body: some View {
        ZStack(alignment: .top) {
            if let snapshot = controller.floatingSnapshot {
                FloatingSnapshotView(image: snapshot, libraryBand: controller.selectedTab?.editor == nil)
            }
            TabBarView(controller: controller)
                .frame(height: Theme.Chrome.tabBarHeight)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea(.container, edges: .top)   // tràn viền dưới thanh tiêu đề ẩn
        .frame(minWidth: InkWindowController.minContentSize.width, minHeight: InkWindowController.minContentSize.height)
    }
}

/// `NSHostingView` của `WindowRootView`, nằm trên lớp tab: chỉ nhận chuột ở dải thanh tab, phần còn lại để xuyên
/// xuống view của tab đang chọn bên dưới.
final class WindowChromeHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        let band = Theme.Chrome.tabBarHeight
        let inTabBar = isFlipped ? p.y < band : p.y > bounds.height - band
        return inTabBar ? super.hitTest(point) : nil
    }

    #if DEBUG
    /// Cursor rect SwiftUI thêm vào view này (toạ độ của view), để cảnh `keep` kiểm tra không có rect nào phủ xuống tab.
    private(set) var debugCursorRects: [NSRect] = []
    override func resetCursorRects() {
        debugCursorRects = []
        super.resetCursorRects()
    }
    override func addCursorRect(_ rect: NSRect, cursor object: NSCursor) {
        debugCursorRects.append(rect)
        super.addCursorRect(rect, cursor: object)
    }
    #endif
}

#if DEBUG
/// Để cảnh `keep` đọc cursor rect của `WindowChromeHostingView` (lớp generic, không ép kiểu trực tiếp được).
@MainActor
protocol CursorRectRecording: NSView {
    var debugCursorRects: [NSRect] { get }
}

extension WindowChromeHostingView: CursorRectRecording {}
#endif

/// Nội dung cửa sổ đang chạy theo con trỏ khi kéo tab: ảnh chụp nội dung (bên dưới thanh tab) thay cho view thật, để
/// kéo mượt với sổ nặng. Dải 36 pt sau thanh tab giả nền của nội dung kéo dài lên: thư viện → thanh bên mờ 220 pt +
/// nền canvas, sổ/bảng trắng → nền chrome.
private struct FloatingSnapshotView: View {
    let image: NSImage
    let libraryBand: Bool

    var body: some View {
        VStack(spacing: 0) {
            band.frame(height: Theme.Chrome.tabBarHeight)
            Image(nsImage: image)
                .resizable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var band: some View {
        if libraryBand {
            HStack(spacing: 0) {
                VisualEffectBackground(material: .sidebar).frame(width: 220)
                Theme.canvasBackground
            }
        } else {
            Theme.chrome
        }
    }
}

/// Nội dung một tab: thư viện / đang mở (thư viện + lớp phủ bận) / trình soạn. Giữ sheet và các thông báo của tab.
struct TabContentView: View {
    @ObservedObject var tab: TabModel
    @EnvironmentObject private var manager: WindowManager
    @Environment(\.hostWindow) private var hostWindow
    @Environment(\.tabIsSelected) private var isSelected

    var body: some View {
        #if DEBUG
        let _ = ViewBuildProbe.bodies += 1
        #endif
        Group {
            switch tab.content {
            case .library:
                LibraryView(tab: tab)
            case .opening:
                LibraryView(tab: tab)
                    .overlay { BusyOverlay(message: "Đang mở sổ tay…") }
            case .editor(let editor):
                EditorView(editor: editor) { manager.backToLibrary(tab) }
                    .id(editor.id)
            }
        }
        .ignoresSafeArea(.container, edges: .top)   // tràn viền dưới thanh tiêu đề ẩn
        .onChange(of: tab.editor?.id) {
            if let hostWindow { TrafficLights.layoutSoon(in: hostWindow) }
        }
        .background(Theme.canvasBackground)
        .sheet(isPresented: $tab.showNewNotebookSheet.whenSelected(isSelected)) {
            NewNotebookSheet { title, style, size, color in
                manager.createNotebook(title: title, style: style, size: size, color: color, from: tab)
            }
        }
        .alert("Có lỗi", isPresented: Binding(get: { tab.errorMessage != nil },
                                              set: { if !$0 { tab.errorMessage = nil } }).whenSelected(isSelected)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(tab.errorMessage ?? "")
        }
        .background {
            // Thông báo lưu lỗi khi đóng (gắn trên view riêng để không tranh với thông báo lỗi ở trên).
            Color.clear
                .alert("Có lỗi", isPresented: Binding(get: { tab.closeFailure != nil },
                                                      set: { if !$0 { tab.closeFailure = nil } }).whenSelected(isSelected),
                       presenting: tab.closeFailure) { failure in
                    Button("Đóng không lưu", role: .destructive) { discardAndRetry(failure.action) }
                    Button("OK", role: .cancel) {}
                } message: { failure in
                    Text(failure.message)
                }
        }
    }

    /// Lặp lại thao tác đóng đã thất bại, lần này không lưu (`force`). Chạy sau khi thông báo đã tắt hẳn (lúc nút được
    /// bấm, thông báo vẫn còn gắn trên cửa sổ: `performClose` bị bỏ qua khi còn sheet, còn `NSApp.terminate` vẫn chạy, nên
    /// chờ cho đóng tab/cửa sổ và thoát cùng một đường). Quá ~2 s vẫn còn sheet →
    /// bỏ, không làm gì (tab vẫn mở).
    private func discardAndRetry(_ action: TabModel.PendingClose) {
        afterSheetDismissed(on: hostWindow) { retry(action) }
    }

    private func retry(_ action: TabModel.PendingClose) {
        switch action {
        case .backToLibrary:
            manager.backToLibrary(tab, force: true)
        case .closeTab:
            manager.controller(containing: tab.id)?.closeTab(tab.id, force: true)
        case .closeWindow:
            manager.controller(containing: tab.id)?.closeWindowDiscardingUnsaved(tab.id)
        case .quit:
            manager.controller(containing: tab.id)?.quitDiscardingUnsaved(tab.id)
        }
    }
}

/// Chạy `body` khi `window` không còn sheet/alert nào (thử lại mỗi 50 ms); quá ~2 s vẫn còn sheet thì bỏ, không chạy.
@MainActor
private func afterSheetDismissed(on window: NSWindow?, attempt: Int = 0, _ body: @escaping @MainActor () -> Void) {
    guard window?.attachedSheet != nil else { body(); return }
    guard attempt < 40 else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        MainActor.assumeIsolated { afterSheetDismissed(on: window, attempt: attempt + 1, body) }
    }
}
