import AppKit
import Combine
import InkNoteCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Cần khi chạy trực tiếp bằng `swift run` (chưa đóng gói .app).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        SnapshotDriver.applyAppearance()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class AppState: ObservableObject {
    @Published var editor: NotebookEditor? = nil
    @Published var showNewNotebookSheet = false
    @Published var errorMessage: String? = nil
    /// Thông báo khi thư viện đang nhập tài liệu thành sổ mới (nil = rảnh).
    @Published var libraryBusyMessage: String? = nil
    /// Editor đang nhập/xuất (gương của `editor.busyMessage`, để menu lệnh tự cập nhật).
    @Published private(set) var editorBusy = false
    private var busyCancellable: AnyCancellable?
    private var terminateObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?

    init() {
        // Đóng cửa sổ (⌘W, nút đỏ): SwiftUI thu hồi các view canvas (bỏ nhập chữ dở, camera chưa ghi) trước willTerminate.
        // willClose được gửi khi các host còn sống → chốt mọi thứ ở đây.
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let w = note.object as? NSWindow, w.canBecomeMain, !(w is NSPanel) else { return }   // bỏ qua panel/sheet
                if self?.editor?.flushAll() == false { NSLog("InkNote: lưu sổ khi đóng cửa sổ thất bại") }
            }
        }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.editor?.endAllTextEditing()
                self?.editor?.saveNow(sync: true)
            }
        }
    }

    /// Mở sổ: đóng editor đang mở (kết thúc nhập chữ + lưu đồng bộ), rồi đọc/giải mã sổ ở nền với lớp phủ bận.
    func open(_ id: UUID, library: LibraryStore) {
        Task { await openAsync(id, library: library) }
    }

    func openAsync(_ id: UUID, library: LibraryStore) async {
        if editor != nil { closeEditor(library: library) }
        libraryBusyMessage = "Đang mở sổ tay…"
        defer { libraryBusyMessage = nil }
        do {
            let e = try await NotebookEditor.open(id: id, library: library)
            editor = e
            busyCancellable = e.$busyMessage.map { $0 != nil }.removeDuplicates()
                .sink { [weak self] in self?.editorBusy = $0 }
        } catch {
            errorMessage = "Không mở được sổ tay: \(error.localizedDescription)"
        }
    }

    /// Chạy một tác vụ thư viện nền (đổi tên, nhân bản…) với lớp phủ bận.
    func runLibraryTask(_ message: String, _ work: @escaping @MainActor () async -> Void) {
        guard libraryBusyMessage == nil else { return }
        libraryBusyMessage = message
        Task {
            await work()
            libraryBusyMessage = nil
        }
    }

    func newWhiteboard(library: LibraryStore) {
        if editor != nil { closeEditor(library: library) }
        do {
            open(try library.createWhiteboard(title: "Bảng trắng mới"), library: library)
        } catch {
            errorMessage = "Không tạo được bảng trắng: \(error.localizedDescription)"
        }
    }

    /// Nhập một file PDF / Word / … thành sổ tay mới rồi mở nó (chạy nền, có lớp phủ bận).
    func importAsNotebook(library: LibraryStore) {
        guard libraryBusyMessage == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentImporter.allowedTypes
        panel.allowsMultipleSelection = false
        panel.message = "Chọn file PDF, Word (.docx/.doc), RTF, TXT/MD hoặc ảnh"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        libraryBusyMessage = "Đang nhập tài liệu…"
        Task {
            defer { libraryBusyMessage = nil }
            do {
                let id = try await library.createNotebook(fromDocument: url)
                await openAsync(id, library: library)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Đang có tác vụ nhập/xuất chạy nền → khoá các lệnh nhập/xuất/trang (M4).
    var isBusy: Bool { editorBusy || libraryBusyMessage != nil }

    func closeEditor(library: LibraryStore) {
        guard let e = editor else { return }
        if !e.close() {
            errorMessage = "Không lưu được “\(e.notebook.title)”. Kiểm tra dung lượng đĩa hoặc quyền ghi, các thay đổi gần nhất có thể bị mất."
        }
        busyCancellable = nil
        editorBusy = false
        editor = nil
        library.reload()
    }
}

@main
struct InkNoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var library = LibraryStore()
    @StateObject private var state = AppState()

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

    var body: some Scene {
        WindowGroup("InkNote") {
            RootView()
                .environmentObject(library)
                .environmentObject(state)
                .frame(minWidth: 980, minHeight: 640)
                .tint(Theme.accent)
                #if DEBUG
                .task { SnapshotDriver.runIfRequested(state: state, library: library) }
                #endif
                #if DEBUG || INKNOTE_PROBE
                .task { ScrollBench.runIfRequested(state: state, library: library) }
                .task { BoardPanBench.runIfRequested(state: state, library: library) }
                #endif
        }
        .windowStyle(.hiddenTitleBar)
        .commands { InkNoteCommands(state: state, library: library) }
    }
}

struct InkNoteCommands: Commands {
    @ObservedObject var state: AppState
    let library: LibraryStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Sổ tay mới…") {
                state.closeEditor(library: library)
                state.showNewNotebookSheet = true
            }
            .keyboardShortcut("n")
            .disabled(state.isBusy)
            Button("Bảng trắng mới") { state.newWhiteboard(library: library) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(state.isBusy)
            // TẠM (Task 1): thử thanh tab hệ thống. Task 4 thay bằng lệnh tab thật.
            Button("Tab mới") { WindowTabs.openNewTab() }
                .keyboardShortcut("t")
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
                Button("Thêm trang mới") { state.editor?.addPage() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Nhân bản trang hiện tại") {
                    if let e = state.editor { e.duplicatePage(at: e.currentPageIndex) }
                }
                Button("Xoá trang hiện tại") {
                    if let e = state.editor { e.deletePage(at: e.currentPageIndex) }
                }
            }
            .disabled((state.editor?.notebook.isWhiteboard ?? true) || state.isBusy)
            Divider()
            Button("Chèn ảnh…") { state.editor?.insertImagesWithPanel() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(state.editor == nil || state.isBusy)
            Button("Nhập PDF / Word / tài liệu…") {
                if let e = state.editor { e.importDocumentsWithPanel() } else { state.importAsNotebook(library: library) }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(state.isBusy)
            Divider()
            Group {
                Button("Xuất PDF…") { state.editor?.exportPDFWithPanel() }
                    .keyboardShortcut("e")
                Button("Xuất trang hiện tại thành PNG…") { state.editor?.exportCurrentPagePNG() }
            }
            .disabled(state.editor == nil || state.isBusy)
            Divider()
            Button("Về thư viện") { state.closeEditor(library: library) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(state.editor == nil || state.isBusy)
        }

        CommandMenu("Thu phóng") {
            Button("Phóng to") { state.editor?.commands.send(.zoomIn) }
                .keyboardShortcut("=")
            Button("Thu nhỏ") { state.editor?.commands.send(.zoomOut) }
                .keyboardShortcut("-")
            Button("Vừa chiều rộng") { state.editor?.commands.send(.fitWidth) }
                .keyboardShortcut("0")
            Button("Kích thước thật (100%)") { state.editor?.commands.send(.actualSize) }
                .keyboardShortcut("1")
        }
    }

    /// Khi đang gõ chữ thì ⌘Z hoàn tác trong ô chữ, còn lại hoàn tác trên trang.
    @MainActor
    private func performUndo(redo: Bool) {
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, let um = tv.undoManager {
            if redo { um.redo() } else { um.undo() }
            return
        }
        if redo { state.editor?.redo() } else { state.editor?.undo() }
    }
}
