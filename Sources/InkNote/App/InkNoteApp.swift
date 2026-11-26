import AppKit
import InkNoteCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Cần khi chạy trực tiếp bằng `swift run` (chưa đóng gói .app).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        SnapshotDriver.applyAppearance()
        #endif
        // Khởi động: một cửa sổ, một tab thư viện.
        let manager = WindowManager.shared
        manager.newWindow()
        #if DEBUG
        SnapshotDriver.runIfRequested(manager: manager)
        MenuProbe.runIfRequested(manager: manager)
        #endif
        #if DEBUG || INKNOTE_PROBE
        ScrollBench.runIfRequested(manager: manager)
        BoardPanBench.runIfRequested(manager: manager)
        #endif
    }

    /// Tạm thời (Task 11 thay bằng `applicationShouldTerminate` lưu từng tab): chốt mọi sổ còn mở.
    func applicationWillTerminate(_ notification: Notification) {
        WindowManager.shared.flushAllEditors()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct InkNoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // `InkNote --generate-samples <thư mục>`: tạo thư viện mẫu (sổ PDF 300 trang, sổ kẻ dòng, bảng trắng ~50k nét) rồi thoát.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--generate-samples") {
            guard args.indices.contains(i + 1) else {
                FileHandle.standardError.write(Data("Cách dùng: InkNote --generate-samples <thư mục>\n".utf8))
                exit(2)
            }
            let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true)
            do {
                let ids = try SampleLibrary.generate(at: dir)
                print("Đã tạo \(ids.count) sổ mẫu trong \(dir.path)")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Tạo thư viện mẫu thất bại: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// Không còn `WindowGroup`: cửa sổ do `WindowManager` tạo (AppKit). Cảnh `Settings` rỗng chỉ để gắn menu lệnh.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { InkNoteCommands(manager: WindowManager.shared) }
    }
}

/// Menu lệnh nhắm vào tab đang chọn của cửa sổ đang ở trước (`manager.activeTab` / `activeEditor`).
struct InkNoteCommands: Commands {
    @ObservedObject var manager: WindowManager

    private var editor: NotebookEditor? { manager.activeEditor }
    /// Lệnh cần sổ: chỉ bật khi tab đang chọn mở sổ và không bận nhập/xuất.
    private var notebookDisabled: Bool { manager.activeEditor == nil || (manager.activeTab?.isBusy ?? false) }
    private var libraryBusy: Bool { manager.libraryBusy != nil }

    /// Tab đích của lệnh luôn bật: không có cửa sổ nào thì mở cửa sổ mới trước.
    private func commandTab() -> TabModel? { manager.activeTab ?? manager.ensureFront().selectedTab }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {}

        CommandGroup(replacing: .newItem) {
            Button("Sổ tay mới…") { manager.requestNewNotebook() }
                .keyboardShortcut("n")
                .disabled(libraryBusy)
            Button("Bảng trắng mới") { if let tab = commandTab() { manager.newWhiteboard(from: tab) } }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(libraryBusy)
        }
        // (M4) Trong lúc nhập/xuất chạy nền: khoá tạo mới, nhập/xuất, lệnh trang và việc rời trình soạn.

        CommandGroup(replacing: .undoRedo) {
            Button("Hoàn tác") { performUndo(redo: false) }
                .keyboardShortcut("z")
            Button("Làm lại") { performUndo(redo: true) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandMenu("Trang") {
            Group {
                Button("Thêm trang mới") { editor?.addPage() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Nhân bản trang hiện tại") {
                    if let e = editor { e.duplicatePage(at: e.currentPageIndex) }
                }
                Button("Xoá trang hiện tại") {
                    if let e = editor { e.deletePage(at: e.currentPageIndex) }
                }
            }
            .disabled((editor?.notebook.isWhiteboard ?? true) || notebookDisabled)
            Divider()
            Button("Chèn ảnh…") { editor?.insertImagesWithPanel() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(notebookDisabled)
            Button("Nhập PDF / Word / tài liệu…") {
                if let e = editor { e.importDocumentsWithPanel() } else if let tab = commandTab() { manager.importDocument(from: tab) }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(editor != nil ? notebookDisabled : libraryBusy)
            Divider()
            Group {
                Button("Xuất PDF…") { editor?.exportPDFWithPanel() }
                    .keyboardShortcut("e")
                Button("Xuất trang hiện tại thành PNG…") { editor?.exportCurrentPagePNG() }
            }
            .disabled(notebookDisabled)
            Divider()
            Button("Về thư viện") { if let tab = manager.activeTab { manager.backToLibrary(tab) } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(notebookDisabled)
        }

        CommandMenu("Thu phóng") {
            Group {
                Button("Phóng to") { editor?.commands.send(.zoomIn) }
                    .keyboardShortcut("=")
                Button("Thu nhỏ") { editor?.commands.send(.zoomOut) }
                    .keyboardShortcut("-")
                Button("Vừa chiều rộng") { editor?.commands.send(.fitWidth) }
                    .keyboardShortcut("0")
                Button("Kích thước thật (100%)") { editor?.commands.send(.actualSize) }
                    .keyboardShortcut("1")
            }
            .disabled(notebookDisabled)
        }
    }

    /// Khi đang gõ chữ thì ⌘Z hoàn tác trong ô chữ, còn lại hoàn tác trên trang của tab đang chọn.
    @MainActor
    private func performUndo(redo: Bool) {
        if let tv = manager.front?.window.firstResponder as? NSTextView, let um = tv.undoManager {
            if redo { um.redo() } else { um.undo() }
            return
        }
        guard !notebookDisabled else { return }
        if redo { editor?.redo() } else { editor?.undo() }
    }
}
