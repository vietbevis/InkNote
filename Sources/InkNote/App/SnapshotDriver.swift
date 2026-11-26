#if DEBUG
import AppKit
import InkNoteCore
import SwiftUI

/// Chỉ trong bản debug: tự chụp cửa sổ của chính app để kiểm tra giao diện (không cần quyền Ghi màn hình).
/// `INKNOTE_SNAPSHOT_DIR=<thư mục>` (+ `INKNOTE_LIBRARY_ROOT`, `INKNOTE_SNAPSHOT_APPEARANCE=dark|light`):
/// chạy lần lượt các cảnh rồi thoát. `INKNOTE_SNAPSHOT_ONLY=<cảnh>` chỉ chạy một cảnh:
/// - `main`: thư viện → sheet sổ mới → sổ tay đầu tiên (các công cụ, hộp chữ) → bảng trắng đầu tiên → thư viện;
/// - `tabs`: thanh tab (thư viện + sổ tay + bảng trắng, tab thư viện, tràn, toàn màn hình);
/// - `windows`: chuyển tab sang cửa sổ mới, mở lại sổ đang ở cửa sổ thu nhỏ (chỉ log `TABS …`);
/// - `lifecycle` (chỉ chạy khi chọn riêng): đóng cửa sổ / thoát app khi bận, khi lưu được, khi lưu lỗi (log `TABS`/`TERM`).
@MainActor
enum SnapshotDriver {
    static let dirVariable = "INKNOTE_SNAPSHOT_DIR"
    static let onlyVariable = "INKNOTE_SNAPSHOT_ONLY"
    private static var started = false
    private static weak var window: NSWindow?
    private static weak var manager: WindowManager?

    static var directory: URL? {
        guard let raw = ProcessInfo.processInfo.environment[dirVariable], !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Gọi sớm (applicationDidFinishLaunching): ép giao diện sáng/tối nếu được yêu cầu.
    static func applyAppearance() {
        guard directory != nil else { return }   // không có SNAPSHOT_DIR thì không đụng tới giao diện
        switch ProcessInfo.processInfo.environment["INKNOTE_SNAPSHOT_APPEARANCE"]?.lowercased() {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    /// Chạy trên tab đang chọn của cửa sổ đầu tiên.
    static func runIfRequested(manager: WindowManager) {
        guard let dir = directory, !started else { return }
        let library = manager.library
        Self.manager = manager
        // Tuyệt đối không chạy trên thư viện thật (~/Library/Application Support/InkNote): mở/đóng sổ sẽ ghi đè mtime, ảnh bìa.
        let root = ProcessInfo.processInfo.environment[LibraryStore.libraryRootVariable] ?? ""
        // (Biến đặt nhưng không dùng được → LibraryStore lùi về thư viện mặc định: cũng từ chối.)
        let usingRealLibrary = library.root.standardizedFileURL.path.contains("/Library/Application Support/InkNote")
        guard !root.trimmingCharacters(in: .whitespaces).isEmpty, !usingRealLibrary else {
            NSLog("snapshot: bỏ qua vì thiếu \(LibraryStore.libraryRootVariable) (không chụp trên thư viện thật)")
            return
        }
        started = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            let window = await waitForWindow()
            Self.window = window
            window?.setContentSize(NSSize(width: 1280, height: 800))
            window?.center()
            // Thư viện nạp đồng bộ trong init; chờ thêm cho ảnh bìa (đọc nền) và bố cục ổn định.
            try? await Task.sleep(for: .seconds(1.5))
            guard let tab = manager.windows.first?.selectedTab else {
                NSLog("snapshot: không có tab"); NSApp.terminate(nil); return
            }
            if shouldRun("main") { await mainScene(tab: tab, manager: manager, dir: dir) }
            if shouldRun("tabs") { await tabsScene(manager: manager, dir: dir) }
            if shouldRun("windows") { await windowsScene(manager: manager, dir: dir) }
            // `lifecycle` đóng mọi editor (`.terminateNow`): không nằm trong lượt chạy mặc định.
            if ProcessInfo.processInfo.environment[onlyVariable] == "lifecycle" { await lifecycleScene(manager: manager) }
            NSApp.terminate(nil)
        }
    }

    private static func shouldRun(_ scene: String) -> Bool {
        let only = ProcessInfo.processInfo.environment[onlyVariable] ?? ""
        return only.isEmpty || only == scene
    }

    /// Thư viện → sheet sổ mới → sổ tay đầu tiên → bảng trắng đầu tiên → về thư viện (trên `tab`).
    private static func mainScene(tab: TabModel, manager: WindowManager, dir: URL) async {
        let library = manager.library
        capture("library.png", dir: dir)
        tab.showNewNotebookSheet = true
        try? await Task.sleep(for: .seconds(1))
        if let sheet = Self.window?.attachedSheet { capture("sheet.png", dir: dir, window: sheet) }
        tab.showNewNotebookSheet = false
        try? await Task.sleep(for: .seconds(0.6))
        if let nb = library.notebooks.first(where: { $0.kind == .notebook }) {
            manager.open(nb.id, in: tab)
            try? await Task.sleep(for: .seconds(3))
            capture("notebook.png", dir: dir)
            // Thanh tuỳ chọn của từng công cụ (chỉ phần trên cùng là đáng xem).
            if let e = tab.editor {
                // Thanh công cụ của từng công cụ ở 1280 pt (một hàng nếu vừa) và 1024 pt (hai hàng / cuộn ngang).
                for (width, suffix) in [(CGFloat(1280), ""), (1024, "-1024")] {
                    Self.window?.setContentSize(NSSize(width: width, height: width == 1280 ? 800 : 768))
                    try? await Task.sleep(for: .seconds(0.8))
                    for t in [Tool.pen, .highlighter, .eraser, .lasso, .text, .hand] {
                        e.tool = t
                        try? await Task.sleep(for: .seconds(0.5))
                        capture("tool-\(t.rawValue)\(suffix).png", dir: dir)
                    }
                    e.tool = .pen
                    try? await Task.sleep(for: .seconds(0.5))
                    logToolbar("notebook \(Int(width))")
                    // Giữa lò xo bút → chữ (~0.22 s): viên tuỳ chọn đang giãn, nội dung đang mờ chéo.
                    e.tool = .text
                    try? await Task.sleep(for: .milliseconds(70))
                    capture("switch-mid\(suffix).png", dir: dir)
                    try? await Task.sleep(for: .seconds(0.5))
                    e.tool = .pen
                    try? await Task.sleep(for: .seconds(0.4))
                }
                Self.window?.setContentSize(NSSize(width: 1280, height: 800))
                try? await Task.sleep(for: .seconds(0.8))
                await captureTextEditing(e, prefix: "notebook", dir: dir)
                e.tool = .pen
            }
        }
        if let wb = library.notebooks.first(where: { $0.kind == .whiteboard }) {
            manager.backToLibrary(tab)
            manager.open(wb.id, in: tab)
            try? await Task.sleep(for: .seconds(4))
            capture("whiteboard.png", dir: dir)
            if let e = tab.editor {
                for t in [Tool.pen, .text] {
                    e.tool = t
                    try? await Task.sleep(for: .seconds(0.5))
                    capture("whiteboard-tool-\(t.rawValue).png", dir: dir)
                }
                e.tool = .pen
                try? await Task.sleep(for: .seconds(0.5))
                logToolbar("whiteboard 1280")
                await captureTextEditing(e, prefix: "whiteboard", dir: dir)
            }
        }
        manager.backToLibrary(tab)
        try? await Task.sleep(for: .seconds(0.8))
        capture("library-after.png", dir: dir)
    }

    /// Thanh tab: tab 1 thư viện, tab 2 sổ tay đầu tiên, tab 3 bảng trắng đầu tiên → `tabs.png` (chọn sổ tay) →
    /// `tabs-library.png` (chọn thư viện, sổ tay có •) → thêm 10 tab thư viện → `tabs-overflow.png` →
    /// `tabs-fullscreen.png`.
    private static func tabsScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first, let libraryTab = c.selectedTab else { emit("TABS no window"); return }
        let library = manager.library
        Self.window?.setContentSize(NSSize(width: 1280, height: 800))
        try? await Task.sleep(for: .seconds(0.5))

        func openInNewTab(_ kind: NotebookKind) async -> TabModel? {
            guard let meta = library.notebooks.first(where: { $0.kind == kind }) else { return nil }
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(meta.id, in: tab)
            for _ in 0..<60 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
            return tab
        }
        let notebookTab = await openInNewTab(.notebook)
        _ = await openInNewTab(.whiteboard)

        if let notebookTab { c.select(notebookTab.id) }
        try? await Task.sleep(for: .seconds(3))
        emit("TABS selected=\(c.selectedTab?.title ?? "none") count=\(c.strip.count)")
        capture("tabs.png", dir: dir)

        c.select(libraryTab.id)
        // Nét vẽ thêm ngay trước khi chụp: tự lưu sau 1,2 s sẽ xoá chấm •. Hoàn tác sau đó để sổ mẫu giữ nguyên.
        let editor = notebookTab?.editor
        if let editor, let page = editor.notebook.pages.first {
            let points = (0..<8).map { InkPoint(x: 120 + CGFloat($0) * 12, y: 140 + CGFloat($0 % 2) * 6, pressure: 0.5) }
            editor.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: points), to: page.id)
        }
        try? await Task.sleep(for: .seconds(0.6))
        emit("TABS dot-state=\(editor.map { "\($0.saveStatus.state)" } ?? "none")")
        capture("tabs-library.png", dir: dir)
        editor?.undo()

        for _ in 0..<10 { c.insertTabAfterSelected(TabModel()) }
        try? await Task.sleep(for: .seconds(0.8))
        let width = Self.window?.contentView?.bounds.width ?? 0
        let g = TabBarGeometry(barWidth: width,
                               leadingInset: TabBarGeometry.leadingInset(isFullScreen: c.isFullScreen,
                                                                         trafficLightInset: Theme.Chrome.trafficLightInset),
                               slots: c.strip.count)
        emit("TABS overflow=\(g.overflows) count=\(c.strip.count)")
        emit("TABS scrollOffset=\(Int(c.scrollOffset))")
        capture("tabs-overflow.png", dir: dir)

        Self.window?.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(2))
        emit("TABS fullscreen=\(c.isFullScreen)")
        capture("tabs-fullscreen.png", dir: dir)
        Self.window?.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(2))

        // Đóng 10 tab thư viện thêm, rồi phím tắt và đóng/mở lại sổ.
        for tab in c.orderedTabs.filter({ $0.isLibrary && $0.id != libraryTab.id }) { c.closeTab(tab.id) }
        try? await Task.sleep(for: .seconds(0.5))
        c.selectShortcut(9)
        emit("TABS shortcut9=\(c.selectedTab?.title ?? "none")")
        c.selectNeighbor(1)
        emit("TABS next=\(c.selectedTab?.title ?? "none")")
        if let notebookTab, let id = notebookTab.editor?.id {
            manager.open(id, in: libraryTab)
            try? await Task.sleep(for: .seconds(0.5))
            emit("TABS reopen count=\(c.strip.count) selected=\(c.selectedTab?.title ?? "none")")
            c.closeTab(notebookTab.id)
            try? await Task.sleep(for: .seconds(0.5))
            emit("TABS after-close count=\(c.strip.count) selected=\(c.selectedTab?.title ?? "none")")
        }
    }

    /// Sổ tay ở tab 2 (có một nét chưa lưu) → chuyển sang cửa sổ mới → thu nhỏ cửa sổ đó → mở lại cùng sổ ở cửa sổ mới
    /// phải đưa cửa sổ thu nhỏ lên thay vì tạo cửa sổ khác.
    private static func windowsScene(manager: WindowManager, dir: URL) async {
        guard let c1 = manager.windows.first,
              let meta = manager.library.notebooks.first(where: { $0.kind == .notebook }) else { emit("TABS windows no window"); return }
        let tab = TabModel()
        c1.insertTabAfterSelected(tab)
        manager.open(meta.id, in: tab)
        for _ in 0..<60 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let editor = tab.editor, let page = editor.notebook.pages.first else { emit("TABS windows open failed"); return }
        let points = (0..<8).map { InkPoint(x: 120 + CGFloat($0) * 12, y: 140 + CGFloat($0 % 2) * 6, pressure: 0.5) }
        editor.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: points), to: page.id)

        manager.moveTabToNewWindow(tab.id)
        try? await Task.sleep(for: .seconds(1))
        let w2 = manager.controller(containing: tab.id)
        emit("TABS windows=\(manager.windows.count) w1=\(c1.strip.count) w2=\(w2?.strip.count ?? 0) w2front=\(manager.front === w2 && w2 != nil)")
        emit("TABS undo-after-move=\(editor.canUndo)")

        w2?.window.miniaturize(nil)
        try? await Task.sleep(for: .seconds(1.5))
        manager.openInNewWindow(meta.id)
        try? await Task.sleep(for: .seconds(1.5))
        emit("TABS reveal windows=\(manager.windows.count) miniaturized=\(w2?.window.isMiniaturized ?? true)")

        // Cửa sổ 1 (tab thư viện chọn sẵn) chụp huy hiệu "Đang mở", rồi nhân bản sổ đang mở.
        if let lib = c1.orderedTabs.first(where: { $0.isLibrary }) { manager.reveal(tabID: lib.id) }
        try? await Task.sleep(for: .seconds(1))
        capture("library-open-badge.png", dir: dir, window: c1.window)
        let before = manager.library.notebooks.count
        if let lib = c1.orderedTabs.first(where: { $0.isLibrary }) {
            manager.runLibraryTask("Đang nhân bản…", from: lib) {
                let ok = await manager.library.duplicate(meta.id, flushing: manager.editor(for: meta.id))
                emit("TABS duplicate ok=\(ok) count-delta=\(manager.library.notebooks.count - before)")
            }
            for _ in 0..<50 where manager.libraryBusy != nil { try? await Task.sleep(for: .milliseconds(100)) }
        }

        editor.undo()   // sổ mẫu giữ nguyên
    }

    /// Đóng cửa sổ và thoát trên một sổ tay mới tạo (xoá ở cuối): (z) tab bận → đóng cửa sổ và thoát đều bị từ chối;
    /// (a) đóng cửa sổ lưu nét vừa vẽ; (a2) đóng cửa sổ khi lưu lỗi → bấm "Đóng không lưu" → cửa sổ đóng; (b) thoát khi
    /// lưu lỗi → huỷ, tab lỗi được chọn, có thông báo; (c) sửa quyền → thoát được, nét đã lưu. Mọi thông báo được tắt
    /// trước khi thoát (`NSApp.terminate` không chạy khi sheet đang mở).
    private static func lifecycleScene(manager: WindowManager) async {
        let library = manager.library
        guard let c1 = manager.windows.first,
              let id = try? library.createNotebook(title: "Vòng đời", style: .blank, size: .a4Portrait, paperColor: .white)
        else { emit("TABS lifecycle no window"); return }
        let folder = library.folder(for: id)
        defer { setPermissions(0o700, of: folder) }

        func openInNewWindow() async -> (InkWindowController, TabModel, NotebookEditor)? {
            let tab = TabModel()
            let c = manager.newWindow(tabs: [tab], cascadeFrom: c1)
            manager.open(id, in: tab)
            for _ in 0..<60 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let editor = tab.editor else { emit("TABS lifecycle open failed"); return nil }
            return (c, tab, editor)
        }
        func addStroke(_ editor: NotebookEditor) {
            guard let page = editor.notebook.pages.first else { return }
            let points = (0..<8).map { InkPoint(x: 120 + CGFloat($0) * 12, y: 140 + CGFloat($0 % 2) * 6, pressure: 0.5) }
            editor.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: points), to: page.id)
        }
        func strokesOnDisk() -> Int {
            library.reload()
            return (try? library.load(id))?.pages.reduce(0) { $0 + $1.strokes.count } ?? -1
        }
        func waitNoSheet(_ window: NSWindow) async {
            for _ in 0..<40 where window.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        func name(_ reply: NSApplication.TerminateReply) -> String {
            switch reply {
            case .terminateNow: return "terminateNow"
            case .terminateCancel: return "terminateCancel"
            case .terminateLater: return "terminateLater"
            @unknown default: return "unknown"
            }
        }

        // (z) Tab bận: đóng cửa sổ và thoát đều bị từ chối, không lưu/đóng gì.
        guard let (zc, zTab, zEditor) = await openInNewWindow() else { return }
        zEditor.busyMessage = "x"
        zc.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        emit("TABS busy-close windows=\(manager.windows.count) selected=\(zc.selectedTab?.title ?? "-")")
        emit("TERM busy=\(name(manager.shouldTerminate()))")
        try? await Task.sleep(for: .seconds(0.5))
        zTab.errorMessage = nil
        zEditor.busyMessage = nil
        await waitNoSheet(zc.window)
        zc.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))

        // (a) Đóng cửa sổ lưu nét vừa vẽ.
        guard let (ac, _, aEditor) = await openInNewWindow() else { return }
        addStroke(aEditor)
        ac.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        emit("TABS closed-window windows=\(manager.windows.count)")
        emit("TABS saved-strokes=\(strokesOnDisk())")

        // (a2) Đóng cửa sổ khi lưu lỗi → thông báo `.closeWindow` → bấm "Đóng không lưu" → cửa sổ đóng, nét bị bỏ.
        guard let (fc, fTab, fEditor) = await openInNewWindow() else { return }
        addStroke(fEditor)
        setPermissions(0o500, of: folder)
        fc.window.performClose(nil)
        try? await Task.sleep(for: .seconds(1))
        emit("TABS close-failed windows=\(manager.windows.count) failure=\(fTab.closeFailure?.action == .closeWindow)")
        let discard = fc.window.attachedSheet.flatMap { button(titled: "Đóng không lưu", in: $0.contentView) }
        discard?.performClick(nil)
        try? await Task.sleep(for: .seconds(1))
        emit("TABS discarded button=\(discard != nil) windows=\(manager.windows.count) closed=\(fEditor.isClosed)")
        setPermissions(0o700, of: folder)

        // (b) Thoát khi lưu lỗi: huỷ thoát, tab lỗi được chọn, có thông báo `.quit`.
        let bTab = TabModel()
        c1.insertTabAfterSelected(bTab)
        manager.open(id, in: bTab)
        for _ in 0..<60 where bTab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let bEditor = bTab.editor else { emit("TERM open failed"); return }
        addStroke(bEditor)
        setPermissions(0o500, of: folder)
        let first = manager.shouldTerminate()
        emit("TERM first=\(name(first)) selected=\(manager.front?.selectedTab?.title ?? "-") failure=\(bTab.closeFailure?.action == .quit)")
        try? await Task.sleep(for: .seconds(0.8))
        bTab.closeFailure = nil
        await waitNoSheet(c1.window)

        // (c) Sửa quyền → thoát được (đóng mọi editor), nét của (b) đã lưu.
        setPermissions(0o700, of: folder)
        emit("TERM second=\(name(manager.shouldTerminate())) closed=\(bEditor.isClosed)")
        emit("TERM saved-strokes=\(strokesOnDisk())")
        try? FileManager.default.removeItem(at: folder)
        library.reload()
    }

    private static func setPermissions(_ mode: Int, of url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private static func button(titled title: String, in root: NSView?) -> NSButton? {
        guard let root else { return nil }
        if let b = root as? NSButton, b.title == title { return b }
        for v in root.subviews { if let b = button(titled: title, in: v) { return b } }
        return nil
    }

    /// Dòng log cho grep (`print` + `fflush`, không dùng NSLog vì tiền tố của nó).
    private static func emit(_ line: String) {
        print(line)
        fflush(stdout)
    }

    /// Hộp chữ mẫu: đang soạn có bôi đen (viền đứt, lề trong, tay nắm, tô nền) → đã chốt (không được xê dịch)
    /// → chọn bằng lasso (viền + tay nắm cùng khung có lề).
    private static func captureTextEditing(_ e: NotebookEditor, prefix: String, dir: URL) async {
        guard let root = window?.contentView else { return }
        var views: [NSView] = []
        func walk(_ v: NSView) { if v is PageCanvasView || v is WhiteboardView { views.append(v) }; v.subviews.forEach(walk) }
        walk(root)
        for v in views {
            let pid = (v as? PageCanvasView)?.pageID ?? (v as? WhiteboardView)?.pageID
            guard let pid, let el = e.page(pid)?.elements.first(where: {
                if case .text(let t) = $0.content { return t.string.contains("biểu thức") }; return false }),
                  case .text(let tc) = el.content else { continue }
            e.tool = .text
            try? await Task.sleep(for: .seconds(0.4))
            let mid = CGPoint(x: el.frame.midX, y: el.frame.midY)
            let range = (tc.string as NSString).range(of: "biểu thức")
            if let c = v as? PageCanvasView {
                c.beginTextEditing(existing: el, at: mid)
                c.textView?.setSelectedRange(range)
            } else if let w = v as? WhiteboardView {
                w.beginTextEditing(existing: el, at: mid)
                w.editingTextView?.setSelectedRange(range)
            }
            try? await Task.sleep(for: .seconds(0.8))
            capture("\(prefix)-editing.png", dir: dir)
            (v as? PageCanvasHost)?.commitTextEditing()
            if ProcessInfo.processInfo.environment["INKNOTE_SNAPSHOT_HANDLE_DRAG"] == "1" {
                for z: CGFloat in (v is PageCanvasView ? [1, 0.5, 2] : [1, 2, 0.5]) {
                    await dragTextHandle(v, editor: e, element: el, range: range, zoom: z, prefix: prefix, dir: dir)
                }
            }
            try? await Task.sleep(for: .seconds(0.8))
            capture("\(prefix)-committed.png", dir: dir)
            e.tool = .lasso
            e.select(on: pid, strokes: [], elements: [el.id])
            try? await Task.sleep(for: .seconds(0.8))
            capture("\(prefix)-lasso-text.png", dir: dir)
            // Viên tuỳ chọn rộng nhất (lasso + hộp chữ) trong cửa sổ hẹp 1024 pt: không được bị cắt.
            window?.setContentSize(NSSize(width: 1024, height: 768))
            try? await Task.sleep(for: .seconds(0.8))
            capture("\(prefix)-lasso-text-1024.png", dir: dir)
            window?.setContentSize(NSSize(width: 1280, height: 800))
            try? await Task.sleep(for: .seconds(0.5))
            e.clearSelection()
            return
        }
    }

    /// Soạn hộp chữ ở độ phóng `zoom`, kéo tay nắm góc bằng sự kiện chuột thật qua `NSWindow.sendEvent`
    /// (cửa sổ tự đổi first responder như khi bấm thật), ghi log, chốt rồi hoàn tác một bước.
    private static func dragTextHandle(_ v: NSView, editor e: NotebookEditor, element el: PageElement, range: NSRange,
                                       zoom: CGFloat, prefix: String, dir: URL) async {
        guard let window = v.window, let content = window.contentView else { return }
        let pid = (v as? PageCanvasView)?.pageID ?? (v as? WhiteboardView)?.pageID ?? UUID()
        if let c = v as? PageCanvasView, let sv = c.enclosingScrollView {
            sv.magnification = zoom
            c.noteMagnificationChange()
            let r = c.convert(el.frame, to: sv.documentView)
            let size = sv.contentView.bounds.size
            sv.contentView.scroll(to: sv.contentView.constrainBoundsRect(NSRect(
                origin: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), size: size)).origin)
            sv.reflectScrolledClipView(sv.contentView)
        } else if let w = v as? WhiteboardView {
            w.debugSetZoom(zoom, showing: el.frame)
        }
        try? await Task.sleep(for: .seconds(1))
        let mid = CGPoint(x: el.frame.midX, y: el.frame.midY)
        (v as? PageCanvasView)?.beginTextEditing(existing: el, at: mid)
        (v as? WhiteboardView)?.beginTextEditing(existing: el, at: mid)
        let current: () -> NSTextView? = { (v as? PageCanvasView)?.textView ?? (v as? WhiteboardView)?.editingTextView }
        guard let tv = current(), let host = tv.superview else { NSLog("handle-drag \(prefix) z=\(zoom): no text view"); return }
        tv.setSelectedRange(range)
        try? await Task.sleep(for: .seconds(0.5))
        // Một point màn hình theo đơn vị text view.
        let ps = host.convert(NSSize(width: 1, height: 1), from: nil).width
        let before = tv.frame
        let hp = CGPoint(x: before.maxX + 2 * ps, y: before.maxY + 2 * ps)
        let start = host.convert(hp, to: nil)
        func hitName(_ wp: NSPoint) -> String {
            content.hitTest(content.superview?.convert(wp, from: nil) ?? wp).map { String(describing: type(of: $0)) } ?? "nil"
        }
        let inside = host.convert(CGPoint(x: before.maxX - (TextMetrics.boxPadding.width + 1), y: before.maxY - (TextMetrics.boxPadding.height + 1)), to: nil)
        func send(_ t: NSEvent.EventType, _ p: NSPoint) {
            guard let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: t == .leftMouseUp ? 0 : 1) else { return }
            window.sendEvent(ev)
        }
        let hitHandle = hitName(start), hitText = hitName(inside)
        let clip0 = (v as? PageCanvasView)?.enclosingScrollView?.contentView.bounds.origin ?? .zero
        send(.leftMouseDown, start)
        let cursorOK = NSCursor.current == TextResizeHandleView.cursor
        var mids: [CGFloat] = []
        for i in 1...3 {
            send(.leftMouseDragged, NSPoint(x: start.x + CGFloat(20 * i), y: start.y - CGFloat(14 * i)))
            mids.append(tv.frame.width)
        }
        send(.leftMouseUp, NSPoint(x: start.x + 60, y: start.y - 42))
        let after = tv.frame
        let clip1 = (v as? PageCanvasView)?.enclosingScrollView?.contentView.bounds.origin ?? .zero
        let stillEditing = current() === tv && tv.superview != nil
        let focus = window.firstResponder === tv
        let sel = tv.selectedRange() == range
        try? await Task.sleep(for: .milliseconds(300))
        capture("\(prefix)-handle-drag-z\(zoom).png", dir: dir)
        (v as? PageCanvasHost)?.commitTextEditing()
        let committed = e.page(pid)?.elements.first { $0.id == el.id }?.frame ?? .null
        e.undo()
        let undone = e.page(pid)?.elements.first { $0.id == el.id }?.frame ?? .null
        NSLog("handle-drag \(prefix) z=\(zoom) hitHandle=\(hitHandle) hitInsideText=\(hitText) cursorResize=\(cursorOK) "
              + "stillEditing=\(stillEditing) focus=\(focus) selectionKept=\(sel) "
              + "chrome \(Int(before.width))x\(Int(before.height)) -> \(Int(after.width))x\(Int(after.height)) "
              + "liveWidths=\(mids.map { Int($0) }) expectedDW=\(Int(60 * ps)) committed=\(committed.size) "
              + "undoOneStep=\(undone == el.frame) clip \(clip0) -> \(clip1)")
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Ghi số đo của thanh công cụ và hit-test cửa sổ ở hai điểm của hàng thanh công cụ: giữa viên công cụ (phải là
    /// chrome SwiftUI) và cuối khe một hàng, chỗ trống bên phải viên tuỳ chọn của bút (phải xuyên xuống canvas).
    private static func logToolbar(_ label: String) {
        guard let window, let content = window.contentView else { return }
        var canvas: NSView?
        func walk(_ v: NSView) {
            if canvas == nil, v is WhiteboardView || v is NSScrollView && v.frame.width > 400 { canvas = v }
            v.subviews.forEach(walk)
        }
        walk(content)
        guard let canvas else { return }
        let m = ToolbarMetrics.shared
        let r = canvas.convert(canvas.bounds, to: nil)
        let rows = ToolbarLayout.rows(available: r.width, tools: m.tools, widestOptions: m.widestOptions, current: nil)
        let slot = m.tools + ToolbarLayout.spacing + m.widestOptions
        let left = rows == .one ? r.minX + (r.width - slot) / 2 : r.midX - m.tools / 2
        let y = r.maxY - ToolbarLayout.topMargin - ToolbarLayout.capsuleHeight / 2
        func hit(_ x: CGFloat) -> String {
            let p = NSPoint(x: x, y: y)
            guard let v = content.hitTest(content.superview?.convert(p, from: nil) ?? p) else { return "nil" }
            return String(describing: type(of: v))
        }
        NSLog("toolbar \(label): canvas=\(Int(r.width)) tools=\(Int(m.tools)) widest=\(Int(m.widestOptions)) need=\(Int(ToolbarLayout.requiredWidth(tools: m.tools, widestOptions: m.widestOptions))) rows=\(rows) hit(tools)=\(hit(left + m.tools / 2)) hit(emptySlotEnd)=\(hit(left + slot - 12))")
    }

    private static func mainWindow() -> NSWindow? {
        guard let w = manager?.windows.first?.window, w.isVisible else { return nil }
        return w
    }

    private static func waitForWindow() async -> NSWindow? {
        for _ in 0..<100 {
            if let w = mainWindow() { return w }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private static func capture(_ name: String, dir: URL, window explicit: NSWindow? = nil) {
        guard let window = explicit ?? Self.window ?? mainWindow() else { NSLog("Snapshot: không tìm thấy cửa sổ"); return }
        window.displayIfNeeded()
        let url = dir.appendingPathComponent(name)
        var image = WindowImage.capture(windowNumber: window.windowNumber)
        if let img = image, WindowImage.isBlank(img) { image = nil; NSLog("Snapshot: CGWindowListCreateImage trả ảnh trống") }
        else if image == nil { NSLog("Snapshot: CGWindowListCreateImage trả nil") }
        // Khung cửa sổ (theme frame) để ảnh có cả ba nút đèn giao thông.
        if image == nil, let view = window.contentView?.superview ?? window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            // cacheDisplay không cắt theo khung các view có clipsToBounds = false (mặc định từ SDK 14) → tạm bật
            // cắt cho các view cuộn/canvas trong lúc chụp, rồi trả lại như cũ (chỉ ảnh hưởng ảnh chụp).
            let clipped = clipCandidates(in: view).filter { !$0.clipsToBounds }
            clipped.forEach { $0.clipsToBounds = true }
            view.cacheDisplay(in: view.bounds, to: rep)
            clipped.forEach { $0.clipsToBounds = false }
            image = rep.cgImage
            NSLog("Snapshot: dùng cacheDisplay cho \(name)")
        }
        guard let cg = image,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            NSLog("Snapshot: chụp \(name) thất bại"); return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        NSLog("Snapshot: đã lưu \(url.path)")
    }

    private static func clipCandidates(in root: NSView) -> [NSView] {
        var out: [NSView] = []
        func walk(_ v: NSView) {
            if v is NSClipView || v is NSScrollView || v is WhiteboardView { out.append(v) }
            v.subviews.forEach(walk)
        }
        walk(root)
        return out
    }
}

/// Chụp ảnh một cửa sổ của chính app. `CGWindowListCreateImage` bị đánh dấu không dùng được trong SDK mới,
/// nên gọi qua dlsym (app tự chụp cửa sổ của mình không cần quyền Ghi màn hình).
enum WindowImage {
    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func capture(windowNumber: Int) -> CGImage? {
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: CreateImage.self)
        let optionIncludingWindow: UInt32 = 1 << 3
        let boundsIgnoreFraming: UInt32 = 1 << 0
        let bestResolution: UInt32 = 1 << 3
        return fn(.null, optionIncludingWindow, UInt32(windowNumber), boundsIgnoreFraming | bestResolution)?.takeRetainedValue()
    }

    /// Ảnh trống (một màu hoặc trong suốt) → coi như thất bại.
    static func isBlank(_ image: CGImage) -> Bool {
        let w = 16, h = 16
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let first = Array(px[0..<4])
        return stride(from: 0, to: px.count, by: 4).allSatisfy { Array(px[$0..<$0 + 4]) == first }
    }
}
#endif
