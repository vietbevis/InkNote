#if DEBUG
import AppKit
import InkNoteCore
import SwiftUI

/// Chỉ trong bản debug: tự chụp cửa sổ của chính app để kiểm tra giao diện (không cần quyền Ghi màn hình).
/// `INKNOTE_SNAPSHOT_DIR=<thư mục>` (+ `INKNOTE_LIBRARY_ROOT`, `INKNOTE_SNAPSHOT_APPEARANCE=dark|light`):
/// chạy lần lượt các cảnh rồi thoát. `INKNOTE_SNAPSHOT_ONLY=<cảnh>` chỉ chạy một cảnh:
/// - `main`: thư viện → sheet sổ mới → sổ tay đầu tiên (các công cụ, hộp chữ) → bảng trắng đầu tiên → thư viện;
/// - `tabs`: thanh tab (thư viện + sổ tay + bảng trắng, tab thư viện, tràn, toàn màn hình);
/// - `switch`: đo chuyển từ tab thư viện về tab sổ PDF 300 trang (log `SWITCH ms=… page=…`);
/// - `windows`: chuyển tab sang cửa sổ mới, mở lại sổ đang ở cửa sổ thu nhỏ (chỉ log `TABS …`);
/// - `drag`: kéo tab đổi thứ tự bằng sự kiện chuột tổng hợp, thả và huỷ bằng Esc; kéo tab ra cửa sổ mới, gộp vào
///   cửa sổ khác, Esc khi đã kéo ra; một lượt kéo liền qua hai cửa sổ (log `DRAG …`, ảnh giữa lúc kéo, cửa sổ chạy
///   theo, tab vừa rê vào thanh);
/// - `keep`: view của tab được giữ khi chuyển tab, đổi cửa sổ trước, thu nhỏ, đóng tab nền; tab nền không giữ phím,
///   không trình bày thông báo, bảng trắng ẩn không xin tile; view nền bị bỏ khi rảnh, quá 6, áp lực bộ nhớ (log
///   `PROBE keep-…`, ảnh `keep-board-after-hidden.png`, `keep-notebook-after-hidden.png`);
/// - `tabanim`: hoạt ảnh thanh tab khi mở, đóng (✕ / ⌘W), bỏ giữ bề rộng, chọn, đổi tên, thả, kéo ra, gộp vào đầu
///   thanh (log `TABANIM …`, ảnh `tabanim-<bước>.png`: 6 khung của thanh cách nhau ~50 ms);
/// - `tabsearch`: Tìm tab (⌄ / ⇧⌘A): lọc, phím, mở tab ở cửa sổ khác, ✕, đã đóng gần đây, mở lại, bấm tab đóng
///   popover, lề đầu thanh (log `TABSEARCH …`, `PROBE search-button …`, ảnh `tabsearch-*.png`);
/// - `trash`: "Đã xoá gần đây": xoá sổ đang mở bị từ chối, xoá ra khỏi "Tab đã đóng", mục + huy hiệu "còn N ngày", menu
///   chuột phải (cố gắng chụp), tìm kiếm, khôi phục, xoá vĩnh viễn, dọn sạch (log `TRASH …`, ảnh `trash*.png`);
/// - `clipboard`: Sửa > Sao chép / Dán qua chuỗi responder khi chưa bấm vào canvas (clipboard riêng, không đụng
///   clipboard chung): sao chép vùng chọn trang 1, dán trang 2 và bảng trắng, chữ thắng PDF (log `SNAP clipboard …`,
///   ảnh `clipboard-page.png`, `clipboard-board.png`);
/// - `scale`: phóng cả vùng chọn (nét bút + nét highlight + ảnh + hộp chữ) bằng ô góc dưới-phải với sự kiện chuột thật
///   gửi qua `NSWindow.sendEvent` của chính cửa sổ: kéo tới ×1.5 (ảnh `scale-live.png`), thả (`scale-done.png`), hoàn tác
///   một bước, rồi lặp lại trên bảng trắng (`scale-board.png`) (log `SNAP scale …`);
/// - `shapes`: công cụ Hình (5 loại) + nét bút giữ yên để nắn hình (chữ nhật, tròn), bằng sự kiện chuột thật qua
///   `NSWindow.sendEvent`; chọn chữ nhật đã nắn rồi phóng ×2 (ảnh `shapes-page.png`); bảng trắng với mũi tên + elip
///   (`shapes-board.png`) (log `SNAP shapes …`);
/// - `pens`: 4 kiểu nét (đường cong S + đường thẳng) trên trang, nét đứt chậm tẩy một phần, bảng trắng ở
///   độ phóng 0.5 / 2, thanh tuỳ chọn và popover chọn màu (ảnh `pens-page.png`, `pens-board-05.png`, `pens-board-2.png`,
///   `pens-toolbar.png`, `pens-colorpicker.png`) (log `SNAP pens …`);
/// - `widthpicker`: bảng chọn độ dày mở bằng NSPopover thật từ một cửa sổ riêng — thanh tuỳ chọn ở 20 pt và 7,5 pt,
///   sau khi ghim 7,5 vào ô 2 (bấm chuột thật vào nút ghim), bút dạ quang, Cài đặt — cạnh bảng chọn màu để so sánh
///   (ảnh `widthpicker-*.png`, log `SNAP widthpicker …`);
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

    /// Cùng một phép kiểm cho `runIfRequested` và cờ `moveToTrash` của WindowManager.
    static func willRun(libraryRoot: URL) -> Bool {
        LibraryStore.snapshotMayRun(snapshotDirSet: directory != nil,
                                    libraryRootEnv: ProcessInfo.processInfo.environment[LibraryStore.libraryRootVariable],
                                    root: libraryRoot)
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
        // (Biến đặt nhưng không dùng được → LibraryStore lùi về thư viện mặc định: cũng từ chối.)
        guard willRun(libraryRoot: library.root) else {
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
            if shouldRun("tabs") {
                await tabsScene(manager: manager, dir: dir)
                // Lượt mặc định chạy thêm `tabs` ở 1024×768 (ảnh `*-1024.png`).
                if (ProcessInfo.processInfo.environment[onlyVariable] ?? "").isEmpty {
                    await tabsScene(manager: manager, dir: dir, size: NSSize(width: 1024, height: 768), suffix: "-1024")
                }
            }
            if shouldRun("switch") { await switchScene(manager: manager) }
            if shouldRun("windows") { await windowsScene(manager: manager, dir: dir) }
            if shouldRun("drag") { await dragScene(manager: manager, dir: dir) }
            if shouldRun("keep") { await keepScene(manager: manager, dir: dir) }
            if shouldRun("tabanim") { await tabanimScene(manager: manager, dir: dir) }
            if shouldRun("tabsearch") { await tabsearchScene(manager: manager, dir: dir) }
            if shouldRun("trash") { await trashScene(manager: manager, dir: dir) }
            if shouldRun("clipboard") { await clipboardScene(manager: manager, dir: dir) }
            if shouldRun("scale") { await scaleScene(manager: manager, dir: dir) }
            if shouldRun("shapes") { await shapesScene(manager: manager, dir: dir) }
            if shouldRun("pens") { await pensScene(manager: manager, dir: dir) }
            if shouldRun("widthpicker") { await widthpickerScene(dir: dir) }
            if shouldRun("textmove") { await textmoveScene(manager: manager, dir: dir) }
            if shouldRun("gotopage") { await gotopageScene(manager: manager, dir: dir) }
            if shouldRun("viewpos") { await viewposScene(manager: manager, dir: dir) }
            if shouldRun("journal") { await journalScene(manager: manager) }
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
                // Thanh công cụ của từng công cụ ở 1280 pt và 1024 pt (một hàng, cuộn ngang nếu hẹp).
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
    private static func tabsScene(manager: WindowManager, dir: URL, size: NSSize = NSSize(width: 1280, height: 800),
                                  suffix: String = "") async {
        guard let c = manager.windows.first, let libraryTab = c.selectedTab else { emit("TABS no window"); return }
        let library = manager.library
        Self.window?.setContentSize(size)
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
        capture("tabs\(suffix).png", dir: dir)

        c.select(libraryTab.id)
        // Nét vẽ thêm ngay trước khi chụp: tự lưu sau 1,2 s sẽ xoá chấm •. Hoàn tác sau đó để sổ mẫu giữ nguyên.
        let editor = notebookTab?.editor
        if let editor, let page = editor.notebook.pages.first {
            let points = (0..<8).map { InkPoint(x: 120 + CGFloat($0) * 12, y: 140 + CGFloat($0 % 2) * 6, pressure: 0.5) }
            editor.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: points), to: page.id)
        }
        try? await Task.sleep(for: .seconds(0.6))
        emit("TABS dot-state=\(editor.map { "\($0.saveStatus.state)" } ?? "none")")
        capture("tabs-library\(suffix).png", dir: dir)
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
        capture("tabs-overflow\(suffix).png", dir: dir)

        Self.window?.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(2))
        emit("TABS fullscreen=\(c.isFullScreen)")
        capture("tabs-fullscreen\(suffix).png", dir: dir)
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

    /// Mở sổ PDF 300 trang ở một tab, `goToPage(5)`, chuyển sang tab thư viện rồi chọn lại: đo từ `select` tới lần
    /// `displayIfNeeded()` đầu tiên sau khi canvas dựng lại đã khôi phục vị trí cuộn. Trang lấy từ gốc clip view
    /// của canvas mới dựng (không phải `editor.currentPageIndex`, vốn đã được `goToPage(5)` đặt).
    private static func switchScene(manager: WindowManager) async {
        guard let c = manager.windows.first, let libraryTab = c.selectedTab,
              let meta = manager.library.notebooks.first(where: { $0.kind == .notebook && $0.title.contains("300") })
        else { emit("SWITCH no pdf notebook"); return }
        let tab = TabModel()
        c.insertTabAfterSelected(tab)
        manager.open(meta.id, in: tab)
        for _ in 0..<100 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let editor = tab.editor else { emit("SWITCH open failed"); return }
        c.select(tab.id)
        try? await Task.sleep(for: .seconds(2))
        editor.goToPage(5)
        try? await Task.sleep(for: .seconds(2))

        // `goToPage(5)` đặt gốc clip ngay trên đầu trang 5 (trong khe giữa hai trang) nên có thể ra 4: so với giá trị này.
        let before = canvasPage(of: editor, in: c)
        c.select(libraryTab.id)
        try? await Task.sleep(for: .seconds(1))
        let (ms, page) = await selectAndMeasure(tab, in: c, editor: editor, until: before)
        emit("SWITCH ms=\(ms) page=\(page.map(String.init) ?? "none") before=\(before.map(String.init) ?? "none") restored=\(page == before && before != nil)")
        c.closeTab(tab.id)
        try? await Task.sleep(for: .seconds(0.5))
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

        let hostBefore = tab.view.map(ObjectIdentifier.init)
        ViewBuildProbe.reset()
        manager.moveTabToNewWindow(tab.id)
        try? await Task.sleep(for: .seconds(1))
        let w2 = manager.controller(containing: tab.id)
        emit("TABS windows=\(manager.windows.count) w1=\(c1.strip.count) w2=\(w2?.strip.count ?? 0) w2front=\(manager.front === w2 && w2 != nil)")
        emit("TABS undo-after-move=\(editor.canUndo)")
        emit("PROBE windows-move sameHost=\(hostBefore != nil && tab.view.map(ObjectIdentifier.init) == hostBefore) "
             + "hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases)")

        // Sheet gắn vào cửa sổ 1 tab: ⌘W qua menu chỉ bíp, số tab và cửa sổ giữ nguyên. Đóng sheet trước khi đi tiếp
        // (`NSApp.terminate` không chạy khi còn sheet ở cuối cảnh).
        if let w2, let menu = NSApp.mainMenu {
            manager.reveal(tabID: tab.id)
            let alert = NSAlert()
            alert.messageText = "Sheet thử"
            alert.beginSheetModal(for: w2.window, completionHandler: { _ in })
            try? await Task.sleep(for: .milliseconds(500))
            let beforeTabs = w2.strip.count
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: w2.window.windowNumber, context: nil,
                                         characters: "w", charactersIgnoringModifiers: "w",
                                         isARepeat: false, keyCode: 13)
            let handled = event.map { menu.performKeyEquivalent(with: $0) } ?? false
            try? await Task.sleep(for: .milliseconds(500))
            emit("TABS sheet-cmdW handled=\(handled) sheet=\(w2.window.attachedSheet != nil) tabs=\(beforeTabs)->\(w2.strip.count) open=\(manager.windows.contains { $0 === w2 })")
            w2.window.endSheet(alert.window)
            try? await Task.sleep(for: .milliseconds(300))
        }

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

    /// Vùng kéo cửa sổ mà AppKit gửi cho WindowServer (thanh tiêu đề `_draggableFrame` trừ vùng bị view chặn,
    /// `_regionForOpaqueViewsBlockingDraggableFrame:`): WindowServer tự dời cửa sổ khi bấm-kéo trong vùng này, trước khi
    /// app nhận sự kiện, nên `NSApp.postEvent` của cảnh `drag` không thấy lỗi. Ở giữa tab phải không kéo được cửa sổ
    /// (`tab=false`), ở chỗ trống của thanh thì được (`empty=true`). `INKNOTE_REALDRAG=1`: kéo thêm bằng CGEvent thật
    /// (di chuyển con trỏ thật) ở hai điểm đó, log `PROBE realdrag …`.
    private static func titlebarDragProbe(_ c: InkWindowController, manager: WindowManager) async {
        let window = c.window
        let g = c.tabBarGeometry
        let y = window.frame.height - (TabBarGeometry.tabTopInset + TabItemView.height / 2)
        let tab = NSPoint(x: g.leadingInset + g.slotX(1) - g.clampedOffset(c.scrollOffset) + g.tabWidth / 2, y: y)
        let empty = NSPoint(x: window.frame.width - 60, y: y)
        func hitName(_ p: NSPoint) -> String {
            guard let frame = window.contentView?.superview else { return "nil" }
            return frame.hitTest(p).map { String(describing: type(of: $0)) } ?? "nil"
        }
        // Bấm (rồi nhả, không kéo) vào tab đang chọn: first responder giữ nguyên (view nhận chuột của tab không lấy focus).
        let selectedIndex = c.strip.selected.flatMap { c.strip.index(of: $0) } ?? 0
        let selectedTab = NSPoint(x: g.leadingInset + g.slotX(selectedIndex) - g.clampedOffset(c.scrollOffset) + g.tabWidth / 2, y: y)
        let responder = window.firstResponder
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: selectedTab, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { continue }
            window.sendEvent(event)
        }
        try? await Task.sleep(for: .milliseconds(100))
        emit("PROBE titlebar-drag tab=\(windowServerDrags(window, at: tab)) empty=\(windowServerDrags(window, at: empty)) "
             + "hitTab=\(hitName(tab)) hitEmpty=\(hitName(empty)) focusKept=\(window.firstResponder === responder)")
        guard ProcessInfo.processInfo.environment["INKNOTE_REALDRAG"] == "1" else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(800))
        let order = c.strip.ids
        let screenTop = NSScreen.screens.first?.frame.height ?? 0
        for (label, p) in [("tab", tab), ("empty", empty)] {
            let f0 = window.frame
            let start = CGPoint(x: f0.minX + p.x, y: screenTop - (f0.minY + p.y))
            func send(_ t: CGEventType, dx: CGFloat) async {
                CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: start.x + dx, y: start.y),
                        mouseButton: .left)?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(60))
            }
            await send(.mouseMoved, dx: 0)
            await send(.leftMouseDown, dx: 0)
            var tabDrag = false
            for i in 1...4 { await send(.leftMouseDragged, dx: CGFloat(30 * i)); tabDrag = tabDrag || manager.drag.isActive }
            await send(.leftMouseUp, dx: 120)
            try? await Task.sleep(for: .milliseconds(400))
            emit("PROBE realdrag \(label) windowMoved=\(window.frame.origin != f0.origin) tabDrag=\(tabDrag)")
            window.setFrameOrigin(f0.origin)
            for (i, id) in order.enumerated() where c.strip.ids != order { c.moveTab(id, to: i) }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// Điểm `p` (toạ độ cửa sổ) có nằm trong vùng WindowServer tự kéo cửa sổ không (API riêng của AppKit, chỉ debug).
    private static func windowServerDrags(_ window: NSWindow, at p: NSPoint) -> Bool {
        typealias FrameFn = @convention(c) (AnyObject, Selector) -> CGRect
        typealias RegionFn = @convention(c) (AnyObject, Selector, CGRect) -> OpaquePointer?
        typealias InitFn = @convention(c) (AnyObject, Selector, OpaquePointer) -> AnyObject
        typealias ContainsFn = @convention(c) (AnyObject, Selector, CGPoint) -> Bool
        let frameSel = NSSelectorFromString("_draggableFrame")
        let regionSel = NSSelectorFromString("_regionForOpaqueViewsBlockingDraggableFrame:")
        let initSel = NSSelectorFromString("initWithCGRegion:"), containsSel = NSSelectorFromString("containsPoint:")
        guard window.responds(to: frameSel), window.responds(to: regionSel),
              let regionClass = NSClassFromString("NSRegion") as? NSObject.Type else { return false }
        let draggable = unsafeBitCast(window.method(for: frameSel), to: FrameFn.self)(window, frameSel)
        guard draggable.contains(p) else { return false }
        guard let cgRegion = unsafeBitCast(window.method(for: regionSel), to: RegionFn.self)(window, regionSel, draggable)
        else { return true }
        // `alloc` + `init…` gọi qua con trỏ hàm: số tham chiếu không theo ARC, cố ý để rò (vài byte, chỉ trong probe).
        guard let blank = regionClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return true }
        let region = unsafeBitCast(blank.method(for: initSel), to: InitFn.self)(blank, initSel, cgRegion)
        return !unsafeBitCast(region.method(for: containsSel), to: ContainsFn.self)(region, containsSel, p)
    }

    // MARK: - Sự kiện chuột tổng hợp (cảnh `drag`, `tabanim`)

    private static func pause() async { try? await Task.sleep(for: .milliseconds(30)) }
    private static func post(_ event: NSEvent?) { if let event { NSApp.postEvent(event, atStart: false) } }

    /// Sự kiện kéo, thả, phím không gắn cửa sổ (`windowNumber` 0): `locationInWindow` là toạ độ màn hình (cửa sổ chạy
    /// theo con trỏ di chuyển, toạ độ theo cửa sổ sẽ lệch). Riêng cú bấm (`press`) phải gắn cửa sổ có tab (sự kiện
    /// không gắn cửa sổ không tới view nào), toạ độ theo cửa sổ đó.
    private static func screenMouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                           pressure: type == .leftMouseUp ? 0 : 1)
    }
    private static func press(_ w: InkWindowController, _ p: NSPoint) {
        post(NSEvent.mouseEvent(with: .leftMouseDown, location: w.window.convertPoint(fromScreen: p), modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.window.windowNumber,
                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    /// Tâm tab `i` của cửa sổ `w`, toạ độ màn hình; `slots`: tính trên thanh có ngần ấy chỗ (thanh có chỗ trống).
    private static func tabCenter(_ w: InkWindowController, _ i: Int, slots: Int? = nil) -> NSPoint {
        let g = w.tabBarGeometry(barWidth: w.tabBarWidth, slots: slots)
        let f = w.window.frame
        return NSPoint(x: f.minX + g.leadingInset + g.slotX(i) - g.clampedOffset(w.scrollOffset) + g.tabWidth / 2,
                       y: f.maxY - (TabBarGeometry.tabTopInset + TabItemView.height / 2))
    }
    private static func dragPath(_ a: NSPoint, _ b: NSPoint, steps: Int) async {
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            post(screenMouse(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
            await pause()
        }
    }

    /// Ba tab (thư viện, sổ tay, bảng trắng): kéo tab đầu sang phải 400 pt (tâm tab rơi vào chỗ 2) rồi thả → thứ tự
    /// mới; kéo lại như thế nhưng bấm Esc trước khi thả → thứ tự giữ nguyên. Sự kiện đi qua hàng đợi của app
    /// (`postEvent`), cách nhau 30 ms, như chuột thật. Sau đó: kéo tab 1 xuống 120 pt → cửa sổ mới; kéo cửa sổ 1 tab đó
    /// vào thanh cửa sổ 1 ở chỗ 1 → gộp; tách lại rồi kéo cửa sổ 1 tab vào đầu thanh (vùng nút đèn giao thông) → gộp ở
    /// chỗ 0 (`PROBE drag-merge-start`); kéo ra lần nữa, rê lại vào thanh, Esc → thứ tự cũ, một cửa sổ.
    private static func dragScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first, let libraryTab = c.selectedTab else { emit("DRAG no window"); return }
        let library = manager.library
        let window = c.window
        window.setContentSize(NSSize(width: 1280, height: 800))
        for kind in [NotebookKind.notebook, .whiteboard] {
            guard let meta = library.notebooks.first(where: { $0.kind == kind }) else { emit("DRAG no \(kind)"); return }
            let tab = TabModel()
            c.insertTab(tab, at: c.strip.count)
            manager.open(meta.id, in: tab)
            for _ in 0..<60 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        c.select(libraryTab.id)
        try? await Task.sleep(for: .seconds(1.5))

        func order() -> String { c.orderedTabs.map(\.title).joined(separator: ",") }
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)
        }
        /// Bấm giữa tab 0, kéo 8 × 50 pt sang phải; `escape`: Esc trước khi thả; `captureMid`: chụp sau bước 4.
        func drag(escape: Bool, captureMid: Bool) async {
            let g = c.tabBarGeometry
            let x = g.leadingInset + g.slotX(0) - g.clampedOffset(c.scrollOffset) + g.tabWidth / 2
            let start = NSPoint(x: x, y: window.frame.height - (TabBarGeometry.tabTopInset + TabItemView.height / 2))
            let origin = window.frame.origin
            post(mouse(.leftMouseDown, start))
            await pause()
            for i in 1...8 {
                post(mouse(.leftMouseDragged, NSPoint(x: start.x + CGFloat(50 * i), y: start.y)))
                await pause()
                if captureMid && i == 4 {
                    try? await Task.sleep(for: .milliseconds(400))   // tab khác trượt xong
                    let v = c.dragVisual
                    emit("DRAG mid active=\(manager.drag.isActive) target=\(v.map { "\($0.targetIndex)" } ?? "nil") leftX=\(v.map { "\(Int($0.leftX))" } ?? "nil")")
                    capture("drag-mid.png", dir: dir, window: window)
                }
            }
            let v = c.dragVisual
            emit("DRAG end-of-drag target=\(v.map { "\($0.targetIndex)" } ?? "nil") leftX=\(v.map { "\(Int($0.leftX))" } ?? "nil")")
            if escape {
                post(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                      context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                      isARepeat: false, keyCode: 53))
                await pause()
            }
            post(mouse(.leftMouseUp, NSPoint(x: start.x + 400, y: start.y)))
            try? await Task.sleep(for: .milliseconds(600))
            emit("DRAG after active=\(manager.drag.isActive) visual=\(c.dragVisual == nil ? "nil" : "set") "
                 + "windowMoved=\(window.frame.origin != origin) selected=\(c.selectedTab?.title ?? "none")")
        }

        await titlebarDragProbe(c, manager: manager)
        emit("DRAG before order=\(order())")
        await drag(escape: false, captureMid: true)
        emit("DRAG reorder order=\(order())")
        let before = order()
        await drag(escape: true, captureMid: false)
        emit("DRAG esc order=\(order()) unchanged=\(order() == before)")

        func escape() {
            post(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                  context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                  isARepeat: false, keyCode: 53))
        }

        // Mỗi tab giữ sẵn view trước khi kéo ra (chọn lần lượt rồi trả lại tab đang chọn).
        if let selected = c.selectedTab {
            for tab in c.orderedTabs {
                c.select(tab.id)
                try? await Task.sleep(for: .milliseconds(300))
            }
            c.select(selected.id)
            try? await Task.sleep(for: .milliseconds(300))
        }
        func sameHost(_ tab: TabModel, _ before: ObjectIdentifier?) -> Bool {
            before != nil && tab.view.map(ObjectIdentifier.init) == before
        }
        /// Chỗ của `tab` trên thanh cửa sổ 1 (tab rê vào thanh thì vào hẳn dải tab), và tab đang kéo trên thanh đó.
        func attached(_ tab: TabModel) -> String { c.strip.index(of: tab.id).map(String.init) ?? "nil" }
        func visual() -> String { c.dragVisual == nil ? "nil" : "set" }
        /// Cửa sổ hiện nội dung thật của tab đang chọn (không ảnh chụp: view của tab có trong cửa sổ và không ẩn).
        func liveContent(_ w: InkWindowController?) -> Bool {
            guard let w, let host = w.selectedTab?.view?.hostingView else { return false }
            return !host.isHidden && host.window === w.window
        }

        // Kéo tab 1 xuống 120 pt rồi thả → cửa sổ mới chỉ có tab đó (editor giữ nguyên).
        let moving = c.orderedTabs[1]
        let movingEditor = moving.editor
        let movingHost = moving.view.map(ObjectIdentifier.init)
        ViewBuildProbe.reset()
        var start = tabCenter(c, 1)
        var end = NSPoint(x: start.x, y: start.y - 120)
        press(c, start)
        await pause()
        await dragPath(start, end, steps: 8)
        try? await Task.sleep(for: .milliseconds(500))
        let floating = manager.windows.first { $0 !== c }
        emit("DRAG tearout-mid active=\(manager.drag.isActive) live=\(liveContent(floating)) "
             + "floatingKey=\(floating?.window.isKeyWindow ?? false) frontIsSource=\(manager.front === c)")
        if let floating { capture("drag-floating.png", dir: dir, window: floating.window) }
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(600))
        let w2 = manager.controller(containing: moving.id)
        emit("DRAG tearout windows=\(manager.windows.count) w1=\(c.strip.count) w2=\(w2?.strip.count ?? 0) "
             + "live=\(liveContent(w2)) sameEditor=\(moving.editor === movingEditor)")
        emit("PROBE drag-host tearout same=\(sameHost(moving, movingHost)) hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases)")
        guard let w2, w2 !== c else { emit("DRAG tearout failed"); return }
        ViewBuildProbe.reset()

        // Kéo tab duy nhất của cửa sổ 2 (cả cửa sổ chạy theo) vào thanh tab cửa sổ 1 ở chỗ 1 rồi thả → gộp.
        start = tabCenter(w2, 0)
        end = tabCenter(c, 1, slots: c.strip.count + 1)
        press(w2, start)
        await pause()
        await dragPath(start, end, steps: 10)
        try? await Task.sleep(for: .milliseconds(400))
        emit("DRAG merge-over attached=\(attached(moving)) floatingAlpha=\(w2.window.alphaValue)")
        capture("drag-attached.png", dir: dir, window: window)
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(600))
        emit("DRAG merge windows=\(manager.windows.count) order=\(order()) index=\(c.strip.index(of: moving.id).map(String.init) ?? "nil") "
             + "selected=\(c.selectedTab?.title ?? "none") visual=\(visual()) sameEditor=\(moving.editor === movingEditor)")
        emit("PROBE drag-host merge same=\(sameHost(moving, movingHost)) hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases)")

        // Gộp vào đầu thanh: tách tab vừa gộp ra cửa sổ riêng, kéo tab duy nhất của nó (cả cửa sổ chạy theo) tới vùng
        // đầu thanh tab cửa sổ 1 (giữa các nút đèn giao thông, trước tab đầu) rồi thả → chỗ 0. Sau đó trả tab về chỗ cũ.
        let mergeStartFrom = c.strip.index(of: moving.id) ?? 1
        let windowsBeforeMergeStart = manager.windows.count
        start = tabCenter(c, mergeStartFrom)
        end = NSPoint(x: start.x, y: start.y - 120)
        press(c, start)
        await pause()
        await dragPath(start, end, steps: 8)
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(600))
        if let w3 = manager.controller(containing: moving.id), w3 !== c {
            start = tabCenter(w3, 0)
            let lead = NSPoint(x: window.frame.minX + c.tabBarGeometry.leadingInset / 2, y: tabCenter(c, 0).y)
            press(w3, start)
            await pause()
            await dragPath(start, lead, steps: 10)
            try? await Task.sleep(for: .milliseconds(400))
            let attachedIndex = c.strip.index(of: moving.id)
            post(screenMouse(.leftMouseUp, lead))
            try? await Task.sleep(for: .milliseconds(600))
            let index = c.strip.index(of: moving.id)
            emit("PROBE drag-merge-start index=\(index.map(String.init) ?? "nil") attached=\(attachedIndex.map(String.init) ?? "nil") "
                 + "windows=\(manager.windows.count) ok=\(index == 0 && attachedIndex == 0 && manager.windows.count == windowsBeforeMergeStart)")
            c.moveTab(moving.id, to: mergeStartFrom)
            try? await Task.sleep(for: .milliseconds(400))
        } else {
            emit("PROBE drag-merge-start tearout failed")
        }

        // Kéo ra lần nữa, rê lại vào thanh tab cửa sổ 1 ở chỗ 0 (tab vào hẳn thanh), Esc → tab về chỗ cũ, cửa sổ tạm đóng.
        let beforeEsc = order()
        let escTab = c.orderedTabs[1]
        start = tabCenter(c, 1)
        end = NSPoint(x: start.x, y: start.y - 120)
        press(c, start)
        await pause()
        await dragPath(start, end, steps: 8)
        await dragPath(end, tabCenter(c, 0, slots: c.strip.count + 1), steps: 8)
        try? await Task.sleep(for: .milliseconds(300))
        emit("DRAG esc-over windows=\(manager.windows.count) attached=\(attached(escTab))")
        escape()
        await pause()
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(600))
        emit("DRAG esc-tearout windows=\(manager.windows.count) order=\(order()) unchanged=\(order() == beforeEsc) "
             + "active=\(manager.drag.isActive) visual=\(visual()) selected=\(c.selectedTab?.title ?? "none")")

        await dragChain(c, manager: manager, dir: dir)

        func copies(_ tab: TabModel) -> Int { manager.windows.flatMap(\.orderedTabs).filter { $0 === tab }.count }
        func size(_ s: CGSize) -> String { "\(Int(s.width))x\(Int(s.height))" }
        /// Bấm tab 1 của cửa sổ 1, kéo xuống 120 pt (tách ra cửa sổ chạy theo). Trả điểm cuối.
        func tearOut() async -> NSPoint {
            let a = tabCenter(c, 1), b = NSPoint(x: a.x, y: a.y - 120)
            press(c, a)
            await pause()
            await dragPath(a, b, steps: 8)
            try? await Task.sleep(for: .milliseconds(300))
            return b
        }

        // Nguồn toàn màn hình (giả bằng phương thức delegate) có ≥ 2 tab: cửa sổ chạy theo cỡ chuẩn kẹp trong màn hình,
        // không toàn màn hình; Esc → tab về chỗ cũ.
        var before2 = order()
        c.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification, object: window))
        try? await Task.sleep(for: .milliseconds(400))
        end = await tearOut()
        if let fs = manager.windows.first(where: { $0 !== c }) {
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? .zero
            let expected = TabBarGeometry.floatingWindowSize(source: window.frame.size, sourceIsFullScreen: true,
                                                             standard: WindowManager.standardWindowSize, visible: visible)
            emit("DRAG fullscreen-tearout size=\(size(fs.window.frame.size)) expected=\(size(expected)) "
                 + "source=\(size(window.frame.size)) ok=\(fs.window.frame.size == expected) floatingFullScreen=\(fs.isFullScreen)")
        } else {
            emit("DRAG fullscreen-tearout no floating window")
        }
        escape()
        await pause()
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(600))
        c.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification, object: window))
        try? await Task.sleep(for: .milliseconds(400))
        emit("DRAG fullscreen-esc windows=\(manager.windows.count) unchanged=\(order() == before2) active=\(manager.drag.isActive)")

        // App mất active giữa lúc kéo (tab đã rê vào thanh cửa sổ 1) → huỷ như Esc, gỡ monitor, không mất tab.
        before2 = order()
        var movingTab = c.orderedTabs[1]
        end = await tearOut()
        await dragPath(end, tabCenter(c, 0, slots: c.strip.count + 1), steps: 8)
        try? await Task.sleep(for: .milliseconds(300))
        emit("DRAG resign-over windows=\(manager.windows.count) attached=\(attached(movingTab))")
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        try? await Task.sleep(for: .milliseconds(400))
        emit("DRAG resign windows=\(manager.windows.count) active=\(manager.drag.isActive) monitoring=\(manager.drag.isMonitoring) "
             + "unchanged=\(order() == before2) visual=\(visual()) copies=\(copies(movingTab))")
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(300))

        // Mất cú nhả chuột: lượt kéo còn treo, cú bấm kế tiếp → huỷ (cú bấm đi tiếp bình thường).
        end = await tearOut()
        post(screenMouse(.leftMouseDown, NSPoint(x: end.x, y: end.y - 200)))
        try? await Task.sleep(for: .milliseconds(400))
        emit("DRAG lost-up windows=\(manager.windows.count) active=\(manager.drag.isActive) monitoring=\(manager.drag.isMonitoring) "
             + "unchanged=\(order() == before2) copies=\(copies(movingTab))")
        post(screenMouse(.leftMouseUp, NSPoint(x: end.x, y: end.y - 200)))
        try? await Task.sleep(for: .milliseconds(300))

        // Đóng cửa sổ nguồn (⇧⌘W) khi tab đã tách ra; Esc → cửa sổ chạy theo ở lại thành cửa sổ thường, tab còn đúng 1.
        movingTab = c.orderedTabs[1]
        end = await tearOut()
        let floating2 = manager.windows.first { $0 !== c }
        window.performClose(nil)
        try? await Task.sleep(for: .milliseconds(600))
        emit("DRAG source-closed-mid windows=\(manager.windows.count) sourceOpen=\(manager.windows.contains { $0 === c }) "
             + "active=\(manager.drag.isActive)")
        escape()
        await pause()
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(600))
        emit("DRAG source-closed windows=\(manager.windows.count) copies=\(copies(movingTab)) "
             + "inFloating=\(floating2?.tabs[movingTab.id] != nil) live=\(liveContent(floating2)) "
             + "alpha=\(floating2?.window.alphaValue ?? -1) active=\(manager.drag.isActive) monitoring=\(manager.drag.isMonitoring)")

        // Cửa sổ 1 tab: kéo cả cửa sổ đi, Esc → về khung cũ.
        guard let solo = floating2, manager.windows.contains(where: { $0 === solo }) else { return }
        let frame0 = solo.window.frame
        start = tabCenter(solo, 0)
        end = NSPoint(x: start.x + 150, y: start.y - 100)
        press(solo, start)
        await pause()
        await dragPath(start, end, steps: 8)
        try? await Task.sleep(for: .milliseconds(300))
        let moved = solo.window.frame.origin != frame0.origin
        escape()
        await pause()
        post(screenMouse(.leftMouseUp, end))
        try? await Task.sleep(for: .milliseconds(400))
        emit("DRAG solo-esc moved=\(moved) restored=\(solo.window.frame == frame0) live=\(liveContent(solo)) "
             + "windows=\(manager.windows.count) active=\(manager.drag.isActive)")
    }

    /// Kéo liền một lượt (không nhả chuột giữa chừng): A (cửa sổ 1) dời sát mép trái màn hình, B (3 tab thư viện) bên
    /// phải A, thấp hơn 200 pt (thanh tab hai cửa sổ không chồng nhau). Bấm tab 1 của A, kéo xuống ra khỏi A, rê vào
    /// thanh B ở chỗ 0 (tab vào B thật, cửa sổ chạy theo ẩn), trượt sang phải 2 chỗ, kéo xuống ra khỏi B (B chọn lại
    /// tab cũ), rê vào thanh A ở chỗ 0 rồi thả (log `DRAG chain …`). Lượt thứ hai: tab về chỗ cũ, kéo ra, vào thanh B,
    /// Esc → tab về A đúng chỗ cũ (`DRAG chain-cancel …`). Xong: đóng B, A về khung, thứ tự và tab chọn như trước.
    /// Đường rê đi ngang dưới các thanh rồi mới đi lên thanh đích, để không chạm thanh khác giữa đường.
    private static func dragChain(_ a: InkWindowController, manager: WindowManager, dir: URL) async {
        let frameA = a.window.frame, orderA = a.strip.ids, selectedA = a.strip.selected
        guard let visible = (a.window.screen ?? NSScreen.main)?.visibleFrame else { emit("DRAG chain no screen"); return }
        a.window.setFrameOrigin(NSPoint(x: visible.minX + 20, y: visible.maxY - frameA.height - 20))
        let frameB = NSRect(x: a.window.frame.maxX + 40, y: a.window.frame.maxY - 200 - 700, width: 1000, height: 700)
        guard frameB.maxX <= visible.maxX, frameB.minY >= visible.minY else {
            emit("DRAG chain no room")
            a.window.setFrame(frameA, display: true)
            return
        }
        // Ghi hoạt ảnh thanh suốt cảnh (`dragAttachStart` đo từ giá trị hiện hành của từng tab, kể cả sau khi B thêm tab).
        TabAnimRecorder.isRecording = true
        defer { TabAnimRecorder.isRecording = false }
        let b = manager.newWindow(tabs: [TabModel(), TabModel(), TabModel()], frame: frameB, activate: false)
        for tab in b.orderedTabs {   // mỗi tab của B giữ sẵn view
            b.select(tab.id)
            try? await Task.sleep(for: .milliseconds(200))
        }
        b.select(b.orderedTabs[1].id)
        a.window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(500))
        let selectedB = b.strip.selected
        func floating() -> InkWindowController? { manager.windows.first { $0 !== a && $0 !== b } }
        func escape() {
            post(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                  context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                  isARepeat: false, keyCode: 53))
        }
        /// Bấm tab `index` của A, kéo xuống 120 pt, rê ngang tới dưới thanh B rồi lên chỗ 0 của B. Trả điểm cuối.
        func tearOutIntoB(_ index: Int) async -> NSPoint {
            let start = tabCenter(a, index)
            let out = NSPoint(x: start.x, y: start.y - 120)
            let bar = tabCenter(b, 0, slots: b.strip.count + 1)
            press(a, start)
            await pause()
            await dragPath(start, out, steps: 8)
            await dragPath(out, NSPoint(x: bar.x, y: bar.y - 120), steps: 10)
            await dragPath(NSPoint(x: bar.x, y: bar.y - 120), bar, steps: 6)
            try? await Task.sleep(for: .milliseconds(300))
            return bar
        }

        let moving = a.orderedTabs[1]
        let host = moving.view.map(ObjectIdentifier.init)
        ViewBuildProbe.reset()
        var p = await tearOutIntoB(1)
        let attachB = b.tabs[moving.id] != nil
        let hiddenInB = floating().map { $0.window.alphaValue == 0 } ?? false
        let selectedInB = b.strip.selected == moving.id
        var q = NSPoint(x: p.x + 2 * b.tabBarGeometry.tabWidth, y: p.y)
        await dragPath(p, q, steps: 8)
        try? await Task.sleep(for: .milliseconds(300))
        emit("DRAG chain attachB=\(attachB) floatingHiddenInB=\(hiddenInB) selectedInB=\(selectedInB) "
             + "reorderInB=\(b.dragVisual.map { "\($0.targetIndex)" } ?? "nil")")
        p = q
        q = NSPoint(x: p.x, y: p.y - 120)
        await dragPath(p, q, steps: 8)
        try? await Task.sleep(for: .milliseconds(300))
        let detachB = b.tabs[moving.id] == nil && floating()?.tabs[moving.id] != nil && floating()?.window.alphaValue == 1
        // Cửa sổ chạy theo phải nằm trên cửa sổ vừa rời (B lên trước khi tab vào), không thì tab biến mất sau B.
        let order = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
        let frontAfterDetach = floating().flatMap { f in order.firstIndex(of: f.window.windowNumber) }
            .map { i in order.firstIndex(of: b.window.windowNumber).map { i < $0 } ?? false } ?? false
        emit("DRAG chain detachB=\(detachB) bRestoredSelection=\(b.strip.selected == selectedB) "
             + "frontAfterDetach=\(frontAfterDetach)")
        let a0 = tabCenter(a, 0, slots: a.strip.count + 1)
        await dragPath(q, NSPoint(x: a0.x, y: q.y), steps: 12)
        await dragPath(NSPoint(x: a0.x, y: q.y), a0, steps: 6)
        try? await Task.sleep(for: .milliseconds(300))
        post(screenMouse(.leftMouseUp, a0))
        try? await Task.sleep(for: .milliseconds(600))
        let index = a.strip.index(of: moving.id)
        let ok = index == 0 && a.strip.selected == moving.id && b.tabs[moving.id] == nil && manager.windows.count == 2
            && host != nil && moving.view.map(ObjectIdentifier.init) == host
            && ViewBuildProbe.hosts == 0 && ViewBuildProbe.canvases == 0
        emit("DRAG chain endA index=\(index.map(String.init) ?? "nil") hosts=\(ViewBuildProbe.hosts) "
             + "canvases=\(ViewBuildProbe.canvases) ok=\(ok)")

        // Esc khi tab đang nằm trong B → về A đúng chỗ cũ, A chọn lại nó, B chọn lại tab cũ, cửa sổ chạy theo đóng.
        let original = 1
        a.moveTab(moving.id, to: original)
        try? await Task.sleep(for: .milliseconds(400))
        p = await tearOutIntoB(original)
        let attachedBeforeEsc = b.tabs[moving.id] != nil
        escape()
        await pause()
        post(screenMouse(.leftMouseUp, p))
        try? await Task.sleep(for: .milliseconds(600))
        let holder = manager.controller(containing: moving.id)
        let restored = attachedBeforeEsc && a.strip.index(of: moving.id) == original && a.strip.selected == moving.id
            && b.strip.selected == selectedB && manager.windows.count == 2 && !manager.drag.isActive
        emit("DRAG chain-cancel restored=\(restored) index=\(a.strip.index(of: moving.id).map(String.init) ?? "nil") "
             + "window=\(holder === a ? "A" : holder === b ? "B" : "other")")

        // Rời thanh B sang ngang (sang trái, ở độ cao thanh B, quá mép trái B hơn `detachDistance`) → tách; đi lên
        // rồi sang trái vào thanh A (vào ở cuối, trượt về chỗ cũ) trong cùng một lượt kéo; thả → tab ở A.
        p = await tearOutIntoB(original)
        let inB = b.tabs[moving.id] != nil
        let side = NSPoint(x: b.window.frame.minX - TabBarGeometry.detachDistance - 6, y: p.y)
        await dragPath(p, side, steps: 12)
        try? await Task.sleep(for: .milliseconds(300))
        let sidewaysDetach = inB && b.tabs[moving.id] == nil && floating()?.tabs[moving.id] != nil
        let a1 = tabCenter(a, original, slots: a.strip.count + 1)
        await dragPath(side, NSPoint(x: side.x, y: a1.y), steps: 12)
        await dragPath(NSPoint(x: side.x, y: a1.y), a1, steps: 16)
        try? await Task.sleep(for: .milliseconds(300))
        let attachA = a.tabs[moving.id] != nil && a.dragVisual?.tab == moving.id
        post(screenMouse(.leftMouseUp, a1))
        try? await Task.sleep(for: .milliseconds(600))
        emit("DRAG chain sideways detachB=\(sidewaysDetach) attachA=\(attachA) "
             + "endIndex=\(a.strip.index(of: moving.id).map(String.init) ?? "nil") windows=\(manager.windows.count)")
        if let holder = manager.controller(containing: moving.id), holder !== a, let t = holder.takeTab(moving.id) {
            a.insertTab(t, at: original)   // phòng khi tab kẹt ở B: các cảnh sau vẫn kéo từ A
        }
        a.moveTab(moving.id, to: original)
        try? await Task.sleep(for: .milliseconds(400))

        // Kéo vào đầu thanh B (chỗ 0) khi B ít tab (nắm ở 15% và ở 85% bề rộng tab), rồi khi B tràn (thêm tab ở cuối,
        // không chọn: B vẫn hiện đầu dải).
        await dragAttachStart(moving, from: a, into: b, grab: 0.15, dir: dir)
        await dragAttachStart(moving, from: a, into: b, grab: 0.85, dir: dir)
        for _ in 0..<7 { b.insertTab(TabModel(), at: b.strip.count, select: false) }
        try? await Task.sleep(for: .milliseconds(500))
        await dragAttachStart(moving, from: a, into: b, grab: 0.15, dir: dir)

        b.window.performClose(nil)
        a.window.setFrame(frameA, display: true)
        for (i, id) in orderA.enumerated() { a.moveTab(id, to: i) }
        if let selectedA { a.select(selectedA) }
        a.window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(600))
    }

    /// Kéo `tab` của A (nắm ở `grab` × bề rộng tab tính từ mép trái) ra, rê ngang tới dưới đầu thanh B rồi đi lên tới
    /// tab đầu của B: tab vào B ở chỗ 0. Con trỏ đặt sao cho tâm tab nằm ở 0,85 bề rộng tab của B (chỗ 0); nắm ở 85%
    /// thì con trỏ đã sang chỗ 1 (chỗ tính theo con trỏ sẽ là 1, theo tâm tab là 0). Ghi hoạt ảnh thanh B từ lúc bắt
    /// đầu đi lên (`TabAnimRecorder`) và chụp thanh B từ lúc tab vào (`drag-attach-start-<few|overflow>[-grab85].png`).
    /// Log `DRAG chain attachStart index=… maxJump=… firstTabMinX>=… floatingVisible=…`, kèm `lightsOverTabs` (số bước
    /// cửa sổ chạy theo còn hiện mà vùng đèn giao thông của nó đè lên dải tab của B), `reorderAfterAttach` (chỗ thả
    /// đổi ở các bước sau khi vào, dù tâm tab không đổi x) và `ok` (chỗ 0, không đổi chỗ, maxJump<=60, không đè).
    /// Esc → tab về A.
    private static func dragAttachStart(_ tab: TabModel, from a: InkWindowController, into b: InkWindowController,
                                        grab: CGFloat, dir: URL) async {
        guard let index = a.strip.index(of: tab.id) else { emit("DRAG chain attachStart no tab"); return }
        let label = (b.tabBarGeometry.overflows ? "overflow" : "few") + (grab > 0.5 ? "-grab85" : "")
        let ga = a.tabBarGeometry
        let center = tabCenter(a, index)
        let start = NSPoint(x: center.x - ga.tabWidth / 2 + grab * ga.tabWidth, y: center.y)
        let out = NSPoint(x: start.x, y: start.y - 120)
        let gb = b.tabBarGeometry(barWidth: b.tabBarWidth, slots: b.strip.count + 1)
        let bar = NSPoint(x: b.window.frame.minX + gb.leadingInset + grab * ga.tabWidth + 0.35 * gb.tabWidth,
                          y: tabCenter(b, 0).y)
        let below = NSPoint(x: bar.x, y: bar.y - 120)
        press(a, start)
        await pause()
        await dragPath(start, out, steps: 8)
        await dragPath(out, below, steps: 10)
        TabAnimRecorder.reset()
        var capture: Task<[CGImage], Never>?
        var lightsOverTabs = 0
        var floatingVisible = true
        var attachedAt: Int?
        let stripRect = NSRect(x: b.window.frame.minX + gb.leadingInset, y: b.window.frame.maxY - TabBarGeometry.height,
                               width: gb.viewportWidth, height: TabBarGeometry.height)
        for i in 1...12 {
            let t = CGFloat(i) / 12
            post(screenMouse(.leftMouseDragged, NSPoint(x: below.x, y: below.y + (bar.y - below.y) * t)))
            await pause()
            let floating = a.manager.windows.first { $0 !== a && $0 !== b }
            let f = floating?.window
            let visible = f.map { $0.isVisible && $0.alphaValue > 0 } ?? false
            if let f, visible {
                let inset = floating?.tabBarGeometry.leadingInset ?? 0
                let lights = NSRect(x: f.frame.minX, y: f.frame.maxY - TabBarGeometry.height, width: inset,
                                    height: TabBarGeometry.height)
                if lights.intersects(stripRect) { lightsOverTabs += 1 }
            }
            if capture == nil, b.tabs[tab.id] != nil {
                floatingVisible = visible
                attachedAt = b.dragVisual?.targetIndex
                capture = barFrames(of: b.window)
            }
        }
        post(screenMouse(.leftMouseDragged, bar))   // thêm một bước tại chỗ: vẫn không được đổi chỗ
        try? await Task.sleep(for: .milliseconds(500))
        let s = TabAnimRecorder.summary(window: b.id)
        let finalIndex = b.dragVisual?.targetIndex
        let reorder = attachedAt != finalIndex
        let firstTabMinX = gb.leadingInset + (s.minX ?? 0)
        let inset = Int(gb.leadingInset)
        let ok = attachedAt == 0 && !reorder && s.maxJump <= 60 && firstTabMinX >= gb.leadingInset - 0.5
            && capture != nil && !floatingVisible && lightsOverTabs == 0
        emit("DRAG chain attachStart index=\(attachedAt.map(String.init) ?? "nil") maxJump=\(String(format: "%.1f", s.maxJump)) "
             + (firstTabMinX >= gb.leadingInset - 0.5 ? "firstTabMinX>=\(inset)" : "firstTabMinX<\(inset)(\(Int(firstTabMinX)))")
             + " floatingVisible=\(capture == nil ? "nil" : "\(floatingVisible)") lightsOverTabs=\(lightsOverTabs) "
             + "reorderAfterAttach=\(reorder)(\(finalIndex.map(String.init) ?? "nil")) bar=\(label) ok=\(ok)")
        if let frames = await capture?.value { saveStacked(frames, name: "drag-attach-start-\(label).png", dir: dir) }
        post(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                              context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                              isARepeat: false, keyCode: 53))
        await pause()
        post(screenMouse(.leftMouseUp, bar))
        try? await Task.sleep(for: .milliseconds(600))
    }

    /// Hoạt ảnh thanh tab (`TabAnimRecorder`): cửa sổ 980 pt (bề rộng tab dưới mức tối đa, nên thêm/bớt tab đổi bề
    /// rộng) với 4 tab thư viện. Mỗi bước: xoá bản ghi, làm thao tác, chờ 0,6 s, log
    /// `TABANIM <bước> frames=… maxJump=… cutoutLag=… moved=… frozen=… cutoutSwitch=…` và lưu `tabanim-<bước>.png`
    /// (6 ảnh của thanh, chụp ở luồng nền cách nhau ~50 ms từ lúc hoạt ảnh bắt đầu, xếp chồng).
    private static func tabanimScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("TABANIM no window"); return }
        let window = c.window
        window.setContentSize(NSSize(width: 980, height: 700))
        while c.strip.count < 4 { c.insertTab(TabModel(), at: c.strip.count, select: false) }
        c.select(c.orderedTabs[2].id)
        TabAnimRecorder.isRecording = true
        defer { TabAnimRecorder.isRecording = false }
        try? await Task.sleep(for: .seconds(1))

        func px(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        /// `action` nhận hàm bắt đầu chụp ảnh thanh (gọi lúc hoạt ảnh bắt đầu; không gọi thì chụp ngay sau thao tác).
        func step(_ event: String, extra: () -> String = { "" }, _ action: (_ startCapture: () -> Void) async -> Void) async {
            TabAnimRecorder.reset()
            var capture: Task<[CGImage], Never>?
            await action { if capture == nil { capture = barFrames(of: window) } }
            if capture == nil { capture = barFrames(of: window) }
            try? await Task.sleep(for: .milliseconds(600))
            let s = TabAnimRecorder.summary(window: c.id)
            emit("TABANIM \(event) frames=\(s.frames) maxJump=\(px(s.maxJump)) cutoutLag=\(px(s.cutoutLag)) moved=\(s.moved) "
                 + "frozen=\(c.tabBarGeometry.isFrozen) cutoutSwitch=\(px(s.cutoutSwitch))\(extra())")
            if let frames = await capture?.value { saveStacked(frames, name: "tabanim-\(event).png", dir: dir) }
        }

        await step("open") { _ in c.newLibraryTab() }
        await step("close-x") { _ in c.closeTabFromPointer(c.orderedTabs[1].id) }
        await step("unfreeze") { _ in c.tabBarPointerExited() }
        await step("close-menu") { _ in if let id = c.strip.selected { c.closeTabFromCommand(id) } }
        await step("select") { _ in c.select(c.orderedTabs[0].id) }
        let renamed = c.orderedTabs[c.strip.count - 1]
        await step("rename") { _ in renamed.setOpening(UUID(), title: "Renamed tab with a longer title") }
        renamed.setLibrary()
        try? await Task.sleep(for: .milliseconds(300))

        // Thả: kéo tab 0 sang phải 1,6 tab (các tab khác trượt nhường chỗ), chờ, rồi mới ghi từ lúc nhả chuột.
        var from = tabCenter(c, 0)
        var to = NSPoint(x: from.x + c.tabBarGeometry.tabWidth * 1.6, y: from.y)
        press(c, from)
        await pause()
        await dragPath(from, to, steps: 8)
        try? await Task.sleep(for: .milliseconds(400))
        await step("drop") { _ in post(screenMouse(.leftMouseUp, to)) }

        // Kéo tab 1 xuống 120 pt rồi thả → cửa sổ mới; ghi thanh của cửa sổ nguồn.
        let moving = c.orderedTabs[1]
        await step("tearout") { _ in
            from = tabCenter(c, 1)
            to = NSPoint(x: from.x, y: from.y - 120)
            press(c, from)
            await pause()
            await dragPath(from, to, steps: 8)
            try? await Task.sleep(for: .milliseconds(300))
            post(screenMouse(.leftMouseUp, to))
        }
        guard let w2 = manager.controller(containing: moving.id), w2 !== c else { emit("TABANIM tearout failed"); return }
        try? await Task.sleep(for: .milliseconds(300))

        // Kéo tab của cửa sổ mới vào đầu thanh cửa sổ 1 (vùng nút đèn giao thông) rồi thả → gộp ở chỗ 0.
        await step("merge-start", extra: { " index=\(c.strip.index(of: moving.id).map(String.init) ?? "nil")" }) { startCapture in
            from = tabCenter(w2, 0)
            to = NSPoint(x: window.frame.minX + c.tabBarGeometry.leadingInset / 2, y: tabCenter(c, 0).y)
            press(w2, from)
            await pause()
            for i in 1...10 {
                let t = CGFloat(i) / 10
                post(screenMouse(.leftMouseDragged, NSPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)))
                await pause()
                if c.tabs[moving.id] != nil { startCapture() }
            }
            try? await Task.sleep(for: .milliseconds(400))
            post(screenMouse(.leftMouseUp, to))
        }

        // Đóng tab 1 bằng ✕ rồi ~100 ms sau chọn tab 0 (giữa lúc bóng còn co): các tab bên phải vẫn trượt tới đích.
        try? await Task.sleep(for: .milliseconds(300))
        while c.strip.count < 4 { c.insertTab(TabModel(), at: c.strip.count, select: false) }
        c.select(c.orderedTabs[2].id)
        try? await Task.sleep(for: .milliseconds(800))
        // `ghost`: tab vừa đóng vẫn đang co trên thanh 60 ms sau khi chọn (không bị bỏ giữa chừng).
        var ghostAlive = false
        await step("close-select", extra: { " ghost=\(ghostAlive)" }) { _ in
            let closed = c.orderedTabs[1].id
            c.closeTabFromPointer(closed)
            try? await Task.sleep(for: .milliseconds(100))
            c.select(c.orderedTabs[0].id)
            try? await Task.sleep(for: .milliseconds(60))
            ghostAlive = TabAnimRecorder.isLive("\(c.id.uuidString):\(closed.uuidString)")
        }
        c.tabBarPointerExited()
    }

    /// 6 ảnh dải thanh tab của `window`, chụp ở luồng nền (không chặn luồng chính, không làm rớt khung hình) cách nhau
    /// ~50 ms.
    private static func barFrames(of window: NSWindow) -> Task<[CGImage], Never> {
        let number = window.windowNumber
        let f = window.frame
        let top = NSScreen.screens.first?.frame.maxY ?? f.maxY
        let rect = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: TabBarGeometry.height)
        return Task.detached {
            var frames: [CGImage] = []
            for _ in 0..<6 {
                if let image = WindowImage.capture(windowNumber: number, rect: rect) { frames.append(image) }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return frames
        }
    }

    /// Xếp các ảnh chồng từ trên xuống (vạch xám 2 px giữa các ảnh) rồi lưu PNG.
    private static func saveStacked(_ frames: [CGImage], name: String, dir: URL) {
        guard let first = frames.first else { NSLog("Snapshot: không chụp được \(name)"); return }
        let w = first.width, h = first.height, gap = 2
        let height = frames.count * h + (frames.count - 1) * gap
        guard let ctx = CGContext(data: nil, width: w, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: height))
        for (i, image) in frames.enumerated() {
            ctx.draw(image, in: CGRect(x: 0, y: height - (i + 1) * h - i * gap, width: w, height: h))
        }
        guard let stacked = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL, "public.png" as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, stacked, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Các tab của cảnh `keep` (cửa sổ 1): thư viện L, sổ PDF 300 trang A (`editorA`), bảng trắng B; `w2` mở ở bước
    /// `keep-front` và để nguyên cho các bước sau.
    private struct KeepTabs {
        let c1: InkWindowController
        let library: TabModel
        let pdf: TabModel
        let editorA: NotebookEditor
        let board: TabModel
        var w2: InkWindowController?
    }

    /// Giữ view của tab: chuyển tab, đổi cửa sổ trước, thu nhỏ, đóng tab nền không dựng lại gì (log `PROBE keep-…`).
    /// Mỗi bước là một hàm; bước cuối luôn là `keep-close-hidden`, bước mới chèn trước nó.
    private static func keepScene(manager: WindowManager, dir: URL) async {
        guard var k = await keepSetup(manager: manager) else { return }
        await keepSwitch(k)
        await keepSwitchBoard(k)
        k.w2 = await keepFront(k, manager: manager)
        await keepPointer(k)
        await keepFocus(k)
        await keepFocusSearch(k)
        await keepAlert(k)
        await keepHiddenWork(k, dir: dir)
        await keepOpenHidden(k, manager: manager)
        await keepOpenFail(k, manager: manager)
        let before = await keepIdle(k, manager: manager)
        await keepRebuild(k, manager: manager, before: before)
        await keepRevive(k)
        await keepDiscardClose(k)
        await keepCap(k, manager: manager)
        await keepPressure(k, manager: manager)
        await keepMenu(k)
        await keepBusyIdle(k, manager: manager)
        await keepHiddenNotebook(k, dir: dir)
        await keepCloseWindow(manager: manager)
        await keepCloseHidden(k, manager: manager)
    }

    /// Trạng thái riêng của cảnh, dù các cảnh trước để lại gì: sổ đích đang mở ở tab nào đó thì đóng tab đó trước; L là
    /// một tab thư viện mới ở cửa sổ đầu tiên.
    private static func keepSetup(manager: WindowManager) async -> KeepTabs? {
        let notebooks = manager.library.notebooks
        guard let pdfMeta = notebooks.first(where: { $0.kind == .notebook && $0.title.contains("300") }),
              let boardMeta = notebooks.first(where: { $0.kind == .whiteboard }) else { emit("PROBE keep no samples"); return nil }
        for meta in [pdfMeta, boardMeta] where !closeOwnerTab(of: meta.id, manager: manager) {
            emit("PROBE keep setup failed: \(meta.title) still open in another tab")
            return nil
        }
        let c1 = manager.windows.first ?? manager.newWindow()
        let library = TabModel()
        c1.insertTabAfterSelected(library)
        func openInNewTab(_ id: UUID) async -> (TabModel, NotebookEditor)? {
            let tab = TabModel()
            c1.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<100 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
            return tab.editor.map { (tab, $0) }
        }
        guard let (pdf, editorA) = await openInNewTab(pdfMeta.id) else { emit("PROBE keep open failed: \(pdfMeta.title)"); return nil }
        guard let (board, _) = await openInNewTab(boardMeta.id) else { emit("PROBE keep open failed: \(boardMeta.title)"); return nil }
        try? await Task.sleep(for: .seconds(1))
        return KeepTabs(c1: c1, library: library, pdf: pdf, editorA: editorA, board: board)
    }

    /// A → trang 5 → L → A: đo như `switchScene`; không dựng host hay canvas nào.
    private static func keepSwitch(_ k: KeepTabs) async {
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(1))
        k.editorA.goToPage(5)
        try? await Task.sleep(for: .seconds(2))
        let before = canvasPage(of: k.editorA, in: k.c1)
        ViewBuildProbe.reset()
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(1))
        let (ms, page) = await selectAndMeasure(k.pdf, in: k.c1, editor: k.editorA, until: before)
        emit("PROBE keep-switch hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases) "
             + "page=\(page.map(String.init) ?? "none") before=\(before.map(String.init) ?? "none") ms=\(ms)")
    }

    /// A → B → A.
    private static func keepSwitchBoard(_ k: KeepTabs) async {
        ViewBuildProbe.reset()
        k.c1.select(k.board.id)
        try? await Task.sleep(for: .seconds(1))
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(1))
        emit("PROBE keep-switch-board hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases)")
    }

    /// Cửa sổ 2 (tab thư viện): đưa cửa sổ 1 rồi cửa sổ 2 lên trước, thu nhỏ rồi mở lại cửa sổ 2 — không dựng lại host,
    /// canvas hay `TabContentView.body` nào (`bodies=0`: đổi cửa sổ trước chỉ làm mới menu). Trả cửa sổ 2 (để mở).
    private static func keepFront(_ k: KeepTabs, manager: WindowManager) async -> InkWindowController {
        let w2 = manager.newWindow(cascadeFrom: k.c1)
        try? await Task.sleep(for: .seconds(1))
        ViewBuildProbe.reset()
        k.c1.window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(0.5))
        w2.window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(0.5))
        w2.window.miniaturize(nil)
        try? await Task.sleep(for: .seconds(1.5))
        w2.window.deminiaturize(nil)
        try? await Task.sleep(for: .seconds(1.5))
        emit("PROBE keep-front hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases) bodies=\(ViewBuildProbe.bodies)")
        return w2
    }

    /// Sổ `id` đang mở ở một tab (cảnh trước để lại) → đóng tab đó (lưu như ⌘W). `false` nếu sổ vẫn còn mở.
    private static func closeOwnerTab(of id: UUID, manager: WindowManager) -> Bool {
        guard let owner = manager.registry.owner(of: id) else { return true }
        manager.controller(containing: owner)?.closeTab(owner)
        return manager.registry.owner(of: id) == nil
    }

    /// Chuột trên canvas của A (giữa cửa sổ 1): hit-test xuyên qua gốc SwiftUI (thanh tab) xuống canvas; gốc SwiftUI
    /// không có tracking area đổi con trỏ, cursor rect hay view nhận kéo-thả nào phủ điểm đó; canvas nhận kéo-thả.
    private static func keepPointer(_ k: KeepTabs) async {
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        guard let content = k.c1.window.contentView, let root = content.subviews.last as? CursorRectRecording
        else { emit("PROBE keep-pointer no chrome host"); return }
        k.c1.window.resetCursorRects()
        let wp = content.convert(NSPoint(x: content.bounds.midX, y: content.bounds.midY), to: nil)
        let hit = content.hitTest(content.superview?.convert(wp, from: nil) ?? wp)
        let cursor = hit.map { "\($0.canvasHit(atWindowPoint: wp))" } ?? "nil"
        var cursorAreas = 0, dropViews = 0
        func walk(_ v: NSView) {
            let p = v.convert(wp, from: nil)
            cursorAreas += v.trackingAreas.filter {
                $0.options.contains(.cursorUpdate) && ($0.options.contains(.inVisibleRect) ? v.visibleRect : $0.rect).contains(p)
            }.count
            if !v.registeredDraggedTypes.isEmpty { dropViews += 1 }
            v.subviews.forEach(walk)
        }
        walk(root)
        // Tracking area (mouseMoved, cả cửa sổ) của gốc SwiftUI vẫn nhận di chuột trên canvas: gửi thẳng một lần di chuột
        // tới nó (và tới view của tab, như gốc cũ) rồi xem con trỏ canvas vừa đặt có còn nguyên không.
        func keepsCursor(_ v: NSView) -> Bool {
            guard let ev = NSEvent.mouseEvent(with: .mouseMoved, location: wp, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: k.c1.window.windowNumber, context: nil, eventNumber: 0,
                                              clickCount: 0, pressure: 0) else { return false }
            NSCursor.crosshair.set()
            v.mouseMoved(with: ev)
            return NSCursor.current == NSCursor.crosshair
        }
        let rootKeeps = keepsCursor(root)
        let tabKeeps = k.pdf.view.map { keepsCursor($0.hostingView) } ?? false
        let rootPoint = root.convert(wp, from: nil)
        let cursorRects = root.debugCursorRects.filter { $0.contains(rootPoint) }.count
        emit("PROBE keep-pointer hit=\(hit is PageCanvasView ? "canvas" : hit.map { "\(type(of: $0))" } ?? "nil") cursor=\(cursor) "
             + "rootCursorAreas=\(cursorAreas) rootCursorRects=\(cursorRects) rootDropViews=\(dropViews) "
             + "canvasDrop=\(!(hit?.registeredDraggedTypes.isEmpty ?? true)) rootKeepsCursor=\(rootKeeps) tabKeepsCursor=\(tabKeeps)")
    }

    /// Canvas của A giữ phím → chọn L: tiêu điểm rời view của A (`hidden`); chọn lại A → tiêu điểm về đúng canvas đó.
    private static func keepFocus(_ k: KeepTabs) async {
        k.c1.window.makeKeyAndOrderFront(nil)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        guard let canvas = firstView(PageCanvasView.self, in: k.c1.selectedContentView) else { emit("PROBE keep-focus no canvas"); return }
        k.c1.window.makeFirstResponder(canvas)
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        let hidden = focusIsUnder(k.pdf, in: k.c1.window)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        emit("PROBE keep-focus hidden=\(hidden) restored=\(k.c1.window.firstResponder === canvas)")
    }

    /// Ô tìm của L đang soạn (field editor) → chọn A: tiêu điểm rời view của L.
    private static func keepFocusSearch(_ k: KeepTabs) async {
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        guard let field = firstView(NSTextField.self, in: k.c1.selectedContentView, where: \.isEditable)
        else { emit("PROBE keep-focus-search no search field"); return }
        k.c1.window.makeFirstResponder(field)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        emit("PROBE keep-focus-search hidden=\(focusIsUnder(k.library, in: k.c1.window))")
    }

    /// Lỗi đặt cho A (tab) và B (editor) khi L đang chọn: không thông báo nào hiện (`hidden`); chọn A → thông báo của A
    /// hiện (`shown`), "OK" xoá lỗi của A (`dismissed`); chọn B, "OK"; về L.
    private static func keepAlert(_ k: KeepTabs) async {
        let window = k.c1.window
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        k.pdf.errorMessage = "Thử"
        k.board.editor?.errorMessage = "Thử"
        try? await Task.sleep(for: .seconds(0.5))
        let hidden = window.attachedSheet != nil
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        let shown = window.attachedSheet != nil
        await pressOK(in: window)
        let dismissed = k.pdf.errorMessage == nil
        k.c1.select(k.board.id)
        try? await Task.sleep(for: .seconds(0.5))
        await pressOK(in: window)
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        emit("PROBE keep-alert hidden=\(hidden) shown=\(shown) dismissed=\(dismissed)")
    }

    /// B ở nền: thêm nét vào trang đầu, đổi cỡ cửa sổ rồi trả lại → bảng trắng ẩn không xin tile nào (`tiles`), không dựng
    /// host hay canvas; chọn B → `keep-board-after-hidden.png` (bảng có nét, không ô trống).
    private static func keepHiddenWork(_ k: KeepTabs, dir: URL) async {
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        ViewBuildProbe.reset()
        if let editor = k.board.editor, let page = editor.notebook.pages.first {
            let points = (0..<8).map { InkPoint(x: 120 + CGFloat($0) * 12, y: 140 + CGFloat($0 % 2) * 6, pressure: 0.5) }
            editor.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: points), to: page.id)
        }
        k.c1.window.setContentSize(NSSize(width: 1100, height: 760))
        try? await Task.sleep(for: .seconds(0.3))
        k.c1.window.setContentSize(NSSize(width: 1280, height: 800))
        try? await Task.sleep(for: .seconds(1))
        let tiles = ViewBuildProbe.hiddenTileUpdates
        k.c1.select(k.board.id)
        try? await Task.sleep(for: .seconds(1))
        capture("keep-board-after-hidden.png", dir: dir, window: k.c1.window)
        emit("PROBE keep-hidden-work tiles=\(tiles) hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases)")
    }

    /// Mở sổ kẻ dòng trong tab D chưa từng được chọn: editor mở, không dựng host/canvas, không thông báo; đóng D.
    private static func keepOpenHidden(_ k: KeepTabs, manager: WindowManager) async {
        guard let meta = manager.library.notebooks.first(where: { $0.kind == .notebook && $0.title.contains("Ghi chép") }),
              closeOwnerTab(of: meta.id, manager: manager)
        else { emit("PROBE keep-open-hidden no lined notebook"); return }
        ViewBuildProbe.reset()
        let tab = TabModel()
        k.c1.insertTab(tab, at: k.c1.strip.count, select: false)
        manager.open(meta.id, in: tab)
        for _ in 0..<100 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(0.5))
        emit("PROBE keep-open-hidden editor=\(tab.editor != nil) hosts=\(ViewBuildProbe.hosts) "
             + "canvases=\(ViewBuildProbe.canvases) sheet=\(k.c1.window.attachedSheet != nil)")
        k.c1.closeTab(tab.id)
    }

    /// Mở sổ không tồn tại trong tab thư viện E ở nền: lỗi không hiện (`hidden`) tới khi chọn E (`shown`); "OK", đóng E.
    private static func keepOpenFail(_ k: KeepTabs, manager: WindowManager) async {
        let window = k.c1.window
        let tab = TabModel()
        k.c1.insertTab(tab, at: k.c1.strip.count, select: false)
        manager.open(UUID(), in: tab)
        for _ in 0..<30 where tab.errorMessage == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(0.5))
        let hidden = window.attachedSheet != nil
        k.c1.select(tab.id)
        try? await Task.sleep(for: .seconds(0.5))
        let shown = window.attachedSheet != nil
        await pressOK(in: window)
        k.c1.closeTab(tab.id)
        try? await Task.sleep(for: .seconds(0.3))
        emit("PROBE keep-open-fail hidden=\(hidden) shown=\(shown)")
    }

    /// Giới hạn rảnh 1 s: A (trang 5) → L, chờ 2,5 s → view của A bị bỏ (`hostGone`), editor vẫn mở, bảng sổ đang mở
    /// vẫn ghi A là chủ sổ. Trả trang A đang thấy trước khi rời (cho `keep-rebuild`).
    private static func keepIdle(_ k: KeepTabs, manager: WindowManager) async -> Int? {
        manager.tabViews.retention = TabViewRetention(idleLimit: 1, maxLiveViews: 6)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(1))
        let before = canvasPage(of: k.editorA, in: k.c1)
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(2.5))
        emit("PROBE keep-idle hostGone=\(k.pdf.view == nil) editorOpen=\(!k.editorA.isClosed && k.pdf.editor === k.editorA) "
             + "owner=\(manager.registry.owner(of: k.editorA.notebook.id) == k.pdf.id)")
        return before
    }

    /// Chọn lại A sau khi view bị bỏ: dựng đúng 1 host + 1 canvas, về đúng trang cũ. Trả giới hạn mặc định.
    private static func keepRebuild(_ k: KeepTabs, manager: WindowManager, before: Int?) async {
        ViewBuildProbe.reset()
        let (_, page) = await selectAndMeasure(k.pdf, in: k.c1, editor: k.editorA, until: before)
        emit("PROBE keep-rebuild hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases) "
             + "page=\(page.map(String.init) ?? "none") before=\(before.map(String.init) ?? "none") "
             + "restored=\(page != nil && page == before)")
        manager.tabViews.retention = TabViewRetention()
    }

    /// L đang chọn; bỏ view của A rồi chọn A ngay trong cùng lượt → view được giữ lại, không dựng gì.
    private static func keepRevive(_ k: KeepTabs) async {
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        ViewBuildProbe.reset()
        k.c1.discardView(of: k.pdf.id)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        let live = k.pdf.view.map { !$0.isDiscarding && $0.context.isLive && $0.hostingView.superview === k.c1.tabLayer } ?? false
        emit("PROBE keep-revive hosts=\(ViewBuildProbe.hosts) canvases=\(ViewBuildProbe.canvases) live=\(live)")
    }

    /// Chọn B (dựng lại host sau khi `keep-idle` bỏ nó), chọn A, rồi bỏ view của B và đóng B trong cùng lượt: view của B
    /// gỡ khỏi cây view, tab đóng (editor đóng).
    private static func keepDiscardClose(_ k: KeepTabs) async {
        k.c1.select(k.board.id)
        try? await Task.sleep(for: .seconds(0.5))
        guard let editor = k.board.editor else { emit("PROBE keep-discard-close no board editor"); return }
        let hostingView = k.board.view?.hostingView
        k.c1.select(k.pdf.id)
        k.c1.discardView(of: k.board.id)
        let closed = k.c1.closeTab(k.board.id)
        try? await Task.sleep(for: .seconds(0.5))
        emit("PROBE keep-discard-close hostRemoved=\(hostingView != nil && hostingView?.superview == nil) "
             + "closed=\(closed && editor.isClosed && k.c1.tabs[k.board.id] == nil)")
    }

    /// Thêm 7 tab thư viện vào cửa sổ 1, chọn lần lượt cách nhau 0,3 s: cả app chỉ còn 6 view (`live`), là tab đang
    /// chọn của mỗi cửa sổ khác (w2, và cửa sổ cảnh trước để lại) + các tab mới nhất của cửa sổ 1 (`recentKept`).
    private static func keepCap(_ k: KeepTabs, manager: WindowManager) async {
        var added: [TabModel] = []
        for _ in 0..<7 {
            let tab = TabModel()
            k.c1.insertTabAfterSelected(tab)
            added.append(tab)
            try? await Task.sleep(for: .seconds(0.3))
        }
        try? await Task.sleep(for: .seconds(0.5))
        // Tab đang chọn của mỗi cửa sổ khác cũng tính vào giới hạn (các cảnh trước có thể để lại thêm cửa sổ).
        let keptHere = manager.tabViews.retention.maxLiveViews - (manager.windows.count - 1)
        let recentKept = added.suffix(keptHere).allSatisfy { $0.view.map { !$0.isDiscarding } ?? false }
        emit("PROBE keep-cap live=\(manager.tabViews.liveCount) recentKept=\(recentKept)")
    }

    /// Dựng lại view nặng của A, về một tab thư viện, đo bộ nhớ (`before`); áp lực bộ nhớ → mọi view nền bị bỏ, chỉ còn
    /// view của tab đang chọn ở mỗi cửa sổ (`live`), đo lại (`after`).
    private static func keepPressure(_ k: KeepTabs, manager: WindowManager) async {
        guard let back = k.c1.selectedTab, back.isLibrary else { emit("PROBE keep-pressure no library tab"); return }
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(1))
        k.c1.select(back.id)
        try? await Task.sleep(for: .seconds(1))
        let before = ViewBuildProbe.footprintMB()
        manager.tabViews.discardForMemoryPressure()
        try? await Task.sleep(for: .seconds(1))
        let after = ViewBuildProbe.footprintMB()
        emit("PROBE keep-pressure live=\(manager.tabViews.liveCount) before=\(before) after=\(after)")
    }

    /// Menu đi theo cửa sổ trước: A được chọn ở cửa sổ 1 (đang ở trước) → "Xuất PDF…" bật; đưa cửa sổ 2 (thư viện) lên
    /// trước → tắt.
    private static func keepMenu(_ k: KeepTabs) async {
        guard let w2 = k.w2 else { emit("PROBE keep-menu no window 2"); return }
        /// SwiftUI chỉ chép trạng thái lệnh vào menu con khi menu sắp mở (`menuNeedsUpdate` của delegate): gọi như AppKit
        /// gọi lúc mở menu rồi `update()`, sau đó đọc mục.
        func exportEnabled() async -> Bool? {
            try? await Task.sleep(for: .seconds(0.3))
            func find(_ menu: NSMenu?) -> NSMenuItem? {
                for item in menu?.items ?? [] {
                    if item.title == "Xuất PDF…" { return item }
                    if let sub = item.submenu {
                        sub.delegate?.menuNeedsUpdate?(sub)
                        if let found = find(sub) { return found }
                    }
                }
                return nil
            }
            NSApp.mainMenu?.update()
            return find(NSApp.mainMenu)?.isEnabled
        }
        k.c1.select(k.pdf.id)
        k.c1.window.makeKeyAndOrderFront(nil)
        let editorFront = await exportEnabled()
        w2.window.makeKeyAndOrderFront(nil)
        let libraryFront = await exportEnabled()
        emit("PROBE keep-menu editorFront=\(editorFront.map(String.init) ?? "none") "
             + "libraryFront=\(libraryFront.map(String.init) ?? "none")")
    }

    /// Giới hạn rảnh 1 s; A bận (như đang xuất) rồi về nền: chờ 2,5 s → view còn (`keptBusy`); hết bận, chờ 2,5 s →
    /// view bị bỏ (`discardedAfter`): tab hết bận được xét lại dù lần xét trước không hẹn kiểm tra nào. Trả giới hạn
    /// mặc định.
    private static func keepBusyIdle(_ k: KeepTabs, manager: WindowManager) async {
        manager.tabViews.retention = TabViewRetention(idleLimit: 1, maxLiveViews: 6)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        k.editorA.busyMessage = "x"
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(2.5))
        let keptBusy = k.pdf.view.map { !$0.isDiscarding } ?? false
        k.editorA.busyMessage = nil
        try? await Task.sleep(for: .seconds(2.5))
        emit("PROBE keep-busy-idle keptBusy=\(keptBusy) discardedAfter=\(k.pdf.view == nil)")
        manager.tabViews.retention = TabViewRetention()
    }

    /// L đang chọn, A (PDF 300 trang) ẩn: đổi cỡ cửa sổ (nhỏ, lớn) rồi trả lại → canvas sổ ẩn không dựng view trang
    /// (`pages`), không xin render nền PDF (`renders`); chọn A → về đúng trang cũ (`restored`),
    /// `keep-notebook-after-hidden.png`.
    private static func keepHiddenNotebook(_ k: KeepTabs, dir: URL) async {
        k.c1.window.makeKeyAndOrderFront(nil)
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(1))
        let before = canvasPage(of: k.editorA, in: k.c1)
        k.c1.select(k.library.id)
        try? await Task.sleep(for: .seconds(0.5))
        ViewBuildProbe.reset()
        // Nhỏ lại rồi cao hơn cỡ cũ: khung nhìn lớn hơn phủ thêm trang, nên canvas ẩn mà còn làm việc sẽ dựng view /
        // xin render.
        for size in [NSSize(width: 1100, height: 760), NSSize(width: 1440, height: 1000)] {
            k.c1.window.setContentSize(size)
            try? await Task.sleep(for: .seconds(0.3))
        }
        k.c1.window.setContentSize(NSSize(width: 1280, height: 800))
        try? await Task.sleep(for: .seconds(1))
        let pages = ViewBuildProbe.hiddenPageViews, renders = ViewBuildProbe.hiddenPDFRenders
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(1))
        let page = canvasPage(of: k.editorA, in: k.c1)
        capture("keep-notebook-after-hidden.png", dir: dir, window: k.c1.window)
        emit("PROBE keep-hidden-notebook pages=\(pages) renders=\(renders) page=\(page.map(String.init) ?? "none") "
             + "before=\(before.map(String.init) ?? "none") restored=\(page != nil && page == before)")
    }

    /// Cửa sổ mới với ba tab thư viện (tab đầu đang chọn, hai tab sau chưa từng được chọn) → đóng cửa sổ: không dựng host
    /// nào cho tab sắp đóng (`hosts`), cửa sổ đóng (`closed`).
    private static func keepCloseWindow(manager: WindowManager) async {
        let c = manager.newWindow(tabs: [TabModel(), TabModel(), TabModel()])
        try? await Task.sleep(for: .seconds(0.5))
        let count = manager.windows.count
        ViewBuildProbe.reset()
        c.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        let closed = manager.windows.count == count - 1 && !c.window.isVisible
        emit("PROBE keep-close-window hosts=\(ViewBuildProbe.hosts) closed=\(closed)")
    }

    /// Bấm "OK" trên thông báo đang gắn ở `window` rồi chờ thông báo tắt hẳn (tối đa ~2 s).
    private static func pressOK(in window: NSWindow) async {
        window.attachedSheet.flatMap { button(titled: "OK", in: $0.contentView) }?.performClick(nil)
        for _ in 0..<20 where window.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(0.3))
    }

    /// View đầu tiên kiểu `V` (thoả `accept`) trong cây của `root`.
    private static func firstView<V: NSView>(_ type: V.Type, in root: NSView?, where accept: (V) -> Bool = { _ in true }) -> V? {
        guard let root else { return nil }
        if let v = root as? V, accept(v) { return v }
        for sub in root.subviews { if let v = firstView(type, in: sub, where: accept) { return v } }
        return nil
    }

    /// Tiêu điểm bàn phím của `window` (field editor → ô chữ sở hữu nó) nằm trong view của `tab`.
    private static func focusIsUnder(_ tab: TabModel, in window: NSWindow) -> Bool {
        let responder = window.firstResponder
        let owner = (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? responder as? NSView
        guard let owner, let host = tab.view?.hostingView else { return false }
        return owner.isDescendant(of: host)
    }

    /// Bước cuối: sổ kẻ dòng ở tab C, chọn C một lần, chọn A, đóng C (đang ở nền) → host của C gỡ khỏi cây view và
    /// được giải phóng, editor đóng, bảng sổ đang mở nhả sổ, tab đang chọn giữ nguyên.
    private static func keepCloseHidden(_ k: KeepTabs, manager: WindowManager) async {
        guard let meta = manager.library.notebooks.first(where: { $0.kind == .notebook && $0.title.contains("Ghi chép") })
        else { emit("PROBE keep-close-hidden no lined notebook"); return }
        guard closeOwnerTab(of: meta.id, manager: manager)
        else { emit("PROBE keep-close-hidden setup failed: \(meta.title) still open in another tab"); return }
        let tab = TabModel()
        k.c1.insertTabAfterSelected(tab)
        manager.open(meta.id, in: tab)
        for _ in 0..<100 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let editor = tab.editor else { emit("PROBE keep-close-hidden open failed"); return }
        k.c1.select(tab.id)
        try? await Task.sleep(for: .seconds(1))
        k.c1.select(k.pdf.id)
        try? await Task.sleep(for: .seconds(0.5))
        let hostFreed = { [weak host = tab.view] in host == nil }
        let hostingView = tab.view?.hostingView
        let closed = k.c1.closeTab(tab.id)
        try? await Task.sleep(for: .seconds(0.5))
        emit("PROBE keep-close-hidden hostRemoved=\(hostingView != nil && hostingView?.superview == nil) "
             + "closed=\(closed && editor.isClosed && k.c1.tabs[tab.id] == nil) released=\(manager.registry.owner(of: meta.id) == nil) "
             + "freed=\(hostFreed()) selected=\(k.c1.selectedTab === k.pdf ? "same" : k.c1.selectedTab?.title ?? "none")")
    }

    // MARK: - Tìm tab (cảnh `tabsearch`)

    /// Ghép các ảnh chồng lên nhau (cách nhau 8 px, nền trong suốt), lưu PNG.
    private static func saveStack(_ images: [CGImage?], to url: URL) {
        let list = images.compactMap { $0 }
        guard !list.isEmpty else { return }
        let gap = 8
        let width = list.map(\.width).max() ?? 0
        let height = list.map(\.height).reduce(0, +) + gap * (list.count - 1)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        var y = height
        for image in list {
            y -= image.height
            ctx.draw(image, in: CGRect(x: 0, y: y, width: image.width, height: image.height))
            y -= gap
        }
        guard let out = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, out, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Tìm tab trên thư viện mẫu: cửa sổ A (thư viện + "Ghi chép viết tay"), cửa sổ B ("Bảng trắng 50k nét"). Bấm ⌄
    /// (không kéo cửa sổ, mở popover), ⇧⌘A qua menu, lọc, ↑/↓/Esc, Return mở tab ở cửa sổ B, ✕ đóng tab ở A, đã đóng
    /// gần đây (lưu file), mở lại (sổ đã đóng, sổ đang mở ở B, sổ không còn), bấm tab đóng popover, lề đầu thanh
    /// thường / toàn màn hình (log `TABSEARCH …`, `PROBE search-button …`, ảnh `tabsearch-*.png`; `tabsearch-button.png`:
    /// đầu thanh lúc thường / rê chuột / popover mở, từ trên xuống).
    private static func tabsearchScene(manager: WindowManager, dir: URL) async {
        guard let a = manager.windows.first, let libA = a.orderedTabs.first(where: \.isLibrary) else {
            emit("TABSEARCH no window"); return
        }
        let library = manager.library
        let model = a.tabSearch
        manager.recentlyClosed.removeAll()   // file trong thư viện mẫu còn từ lần chạy trước
        a.window.setContentSize(NSSize(width: 1280, height: 800))
        guard let noteMeta = library.notebooks.first(where: { $0.title == "Ghi chép viết tay" }),
              let boardMeta = library.notebooks.first(where: { $0.title == "Bảng trắng 50k nét" }) else {
            emit("TABSEARCH no samples"); return
        }
        manager.reveal(tabID: libA.id)
        let noteTab = TabModel()
        a.insertTabAfterSelected(noteTab)
        manager.open(noteMeta.id, in: noteTab)
        for _ in 0..<60 where noteTab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        let b = manager.newWindow()
        guard let boardTab = b.selectedTab else { emit("TABSEARCH no window B"); return }
        manager.open(boardMeta.id, in: boardTab)
        for _ in 0..<60 where boardTab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        manager.reveal(tabID: libA.id)
        try? await Task.sleep(for: .seconds(1))

        func settle() async { try? await Task.sleep(for: .milliseconds(400)) }
        /// Chip ⌄ (khung đo trong view, gốc trên-trái cửa sổ) so với `reference` (tâm dọc đèn giao thông đo từ khung nút
        /// thật; toàn màn hình: giữa thanh): lệch tâm ≤ 1 pt, cách đáy thanh ≥ 5 pt.
        func chipLine(_ name: String, reference: CGFloat) -> String {
            let chip = model.debugChipFrame
            let delta = abs(chip.midY - reference), gap = TabBarGeometry.height - chip.maxY
            return "PROBE \(name) midYDelta=\(String(format: "%.1f", delta)) bottomGap=\(String(format: "%.1f", gap)) "
                + "ok=\(delta <= 1 && gap >= 5 && chip.height > 0)"
        }
        func lightsMidY() -> CGFloat {
            guard let button = a.window.standardWindowButton(.closeButton), let parent = button.superview else { return -1 }
            return a.window.frame.height - parent.convert(button.frame, to: nil).midY
        }
        /// Khoảng đầu thanh tab của A (đèn giao thông, ⌄, đầu tab thứ nhất), 160 × 36 pt.
        func leadingArea() -> CGImage? {
            let f = a.window.frame
            let top = (NSScreen.screens.first?.frame.height ?? 0) - f.maxY
            return WindowImage.capture(windowNumber: a.window.windowNumber,
                                       rect: CGRect(x: f.minX, y: top, width: 160, height: TabBarGeometry.height))
        }
        func popover() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        }
        /// ⇧⌘A (keyCode 0) qua menu chính, như `MenuProbe`. Sự kiện dựng từ `CGEvent` (ký tự theo bàn phím thật):
        /// `NSEvent.keyEvent` có ⇧ không khớp mục menu của SwiftUI (`"a"` + ⇧⌘) như phím thật.
        func shortcut() -> Bool {
            let cg = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
            cg?.flags = [.maskCommand, .maskShift]
            return cg.flatMap(NSEvent.init(cgEvent:)).map { NSApp.mainMenu?.performKeyEquivalent(with: $0) ?? false } ?? false
        }
        /// Phím (không bổ trợ) gửi cho cửa sổ của popover.
        func key(_ code: UInt16) {
            guard let w = popover() else { return }
            let chars: String
            switch code {
            case 125: chars = String(UnicodeScalar(NSDownArrowFunctionKey)!)
            case 126: chars = String(UnicodeScalar(NSUpArrowFunctionKey)!)
            case 36: chars = "\r"
            default: chars = "\u{1b}"
            }
            post(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                  context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                                  keyCode: code))
            post(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                  context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false,
                                  keyCode: code))
        }

        // Bấm ⌄ như bấm tab: nằm ngoài vùng WindowServer tự kéo cửa sổ, cửa sổ không dời, popover mở.
        do {
            let window = a.window
            let g = a.tabBarGeometry
            let p = NSPoint(x: g.leadingInset - TabBarGeometry.searchButtonWidth / 2,
                            y: window.frame.height - (TabBarGeometry.tabTopInset + TabItemView.height / 2))
            let hit = window.contentView?.superview?.hitTest(p).map { String(describing: type(of: $0)) } ?? "nil"
            let drags = windowServerDrags(window, at: p)
            let origin = window.frame.origin
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                post(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                        clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
                await pause()
            }
            await settle()
            emit(chipLine("tabsearch-button", reference: lightsMidY()))
            emit("PROBE search-button drags=\(drags) moved=\(window.frame.origin != origin) open=\(model.isOpen) "
                 + "popover=\(popover() != nil) hit=\(String(hit.prefix(24)))")
            capture("tabsearch-bar-open.png", dir: dir, window: window)
            let open = leadingArea()
            model.isOpen = false
            for _ in 0..<15 where popover() != nil { try? await Task.sleep(for: .milliseconds(100)) }
            // Con trỏ ra xa rồi rê vào ⌄: `CGEvent` gửi riêng cho app (`postToPid`, con trỏ thật đứng yên), toạ độ màn
            // hình gốc trên-trái.
            func move(_ q: NSPoint) {
                let screenTop = NSScreen.screens.first?.frame.height ?? 0
                let g = CGPoint(x: window.frame.minX + q.x, y: screenTop - (window.frame.minY + q.y))
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: g, mouseButton: .left)?
                    .postToPid(getpid())
            }
            move(NSPoint(x: window.frame.width / 2, y: window.frame.height / 2))
            await settle()
            capture("tabsearch-bar.png", dir: dir, window: window)
            let normal = leadingArea()
            move(p)
            await settle()
            capture("tabsearch-bar-hover.png", dir: dir, window: window)
            let hover = leadingArea()
            move(NSPoint(x: window.frame.width / 2, y: window.frame.height / 2))
            saveStack([normal, hover, open], to: dir.appendingPathComponent("tabsearch-button.png"))
            await settle()
        }

        let handled = shortcut()
        await settle()
        emit("TABSEARCH shortcut handled=\(handled) open=\(model.isOpen)")

        emit("TABSEARCH open rows=\(model.openRows.count) windows=\(Set(model.openRows.map(\.window)).count) "
             + "first=\(model.openRows.first?.title ?? "none") closed=\(model.closedRows.count)")
        if let w = popover() { capture("tabsearch-empty.png", dir: dir, window: w) }

        model.query = "GHI CHEP"
        await settle()
        emit("TABSEARCH filter rows=\(model.openRows.count) title=\(model.openRows.first?.title ?? "none") "
             + "highlight=\(model.highlight.map(String.init) ?? "nil")")
        if let w = popover() { capture("tabsearch-filtered.png", dir: dir, window: w) }

        model.query = ""
        await settle()
        key(125)
        await settle()
        let down = model.highlight
        key(126)
        await settle()
        let up = model.highlight
        key(53)
        await settle()
        for _ in 0..<15 where popover() != nil { try? await Task.sleep(for: .milliseconds(100)) }   // hoạt ảnh đóng
        emit("TABSEARCH keys down=\(down.map(String.init) ?? "nil") up=\(up.map(String.init) ?? "nil") "
             + "esc-closed=\(!model.isOpen && popover() == nil)")

        _ = shortcut()
        await settle()
        model.query = "bang trang"
        await settle()
        key(36)
        await settle()
        emit("TABSEARCH activate front=\(manager.front === b ? "B" : manager.front === a ? "A" : "?") "
             + "selected=\(manager.front?.selectedTab?.title ?? "none") open=\(model.isOpen)")

        manager.reveal(tabID: libA.id)
        await settle()
        _ = shortcut()
        await settle()
        model.close(openTab: noteTab.id)
        await settle()
        emit("TABSEARCH close-x closed=\(a.tabs[noteTab.id] == nil) tabsA=\(a.strip.count) rows=\(model.openRows.count) "
             + "open=\(model.isOpen)")

        let reloaded = RecentlyClosedStore(storage: FileRecentlyClosedStorage(
            url: library.root.appendingPathComponent(WindowManager.recentlyClosedFile)))
        emit("TABSEARCH recent count=\(manager.recentlyClosed.items.count) "
             + "first=\(manager.recentlyClosed.items.first?.title ?? "none") "
             + "persisted=\(reloaded.items == manager.recentlyClosed.items && !reloaded.items.isEmpty)")
        if let w = popover() { capture("tabsearch-closed.png", dir: dir, window: w) }

        func listed(_ id: UUID) -> Bool { manager.recentlyClosed.items.contains { $0.notebook == id } }
        if let item = model.closedRows.first { model.reopen(item) }
        for _ in 0..<60 where manager.editor(for: noteMeta.id) == nil { try? await Task.sleep(for: .milliseconds(100)) }
        await settle()
        let reopened = manager.registry.owner(of: noteMeta.id)
        emit("TABSEARCH reopen window=\(reopened.flatMap(manager.controller(containing:)) === a ? "A" : "?") "
             + "selected=\(a.selectedTab?.title ?? "none") tabsA=\(a.strip.count) listed=\(listed(noteMeta.id)) "
             + "open=\(model.isOpen)")

        let board = ClosedTab(notebook: boardMeta.id, title: boardMeta.title, kind: .whiteboard,
                              closedAt: manager.tabViews.now())
        manager.recentlyClosed.record(board)
        model.reopen(board)
        await settle()
        emit("TABSEARCH reopen-open front=\(manager.front === b ? "B" : "?") tabsA=\(a.strip.count) "
             + "tabsB=\(b.strip.count) listed=\(listed(boardMeta.id))")

        let missing = ClosedTab(notebook: UUID(), title: "Sổ đã xoá", kind: .notebook, closedAt: manager.tabViews.now())
        manager.recentlyClosed.record(missing)
        model.reopen(missing)
        await settle()
        emit("TABSEARCH reopen-missing tabsA=\(a.strip.count) listed=\(listed(missing.notebook)) "
             + "error=\(a.selectedTab?.errorMessage == WindowManager.missingNotebookMessage)")
        a.selectedTab?.errorMessage = nil

        // Bấm tab khi popover mở: `TabDragController.begin` đóng nó; đang kéo thì ⇧⌘A bị bỏ qua.
        manager.reveal(tabID: libA.id)
        await settle()
        _ = shortcut()
        await settle()
        let p = tabCenter(a, 0)
        press(a, p)
        await settle()
        let active = manager.drag.isActive
        model.toggle()
        let toggledDuringDrag = model.isOpen
        post(screenMouse(.leftMouseUp, p))
        await settle()
        emit("TABSEARCH drag-start open=\(model.isOpen)")
        emit("PROBE tabsearch-drag-toggle active=\(active) opened=\(toggledDuringDrag)")

        let normal = Int(a.tabBarGeometry.leadingInset)
        a.window.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(2))
        let full = Int(a.tabBarGeometry.leadingInset)
        emit(chipLine("tabsearch-button-fullscreen", reference: TabBarGeometry.height / 2))
        if let crop = leadingArea() { saveStack([crop], to: dir.appendingPathComponent("tabsearch-button-fullscreen.png")) }
        a.window.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(2))
        emit("TABSEARCH inset normal=\(normal) fullscreen=\(full)")

        // Dọn: đóng B và tab vừa mở lại, xoá danh sách đã đóng.
        b.window.performClose(nil)
        if let reopened { a.closeTab(reopened) }
        try? await Task.sleep(for: .seconds(0.5))
        manager.recentlyClosed.removeAll()
    }

    /// "Đã xoá gần đây" trên thư viện mẫu: tạo ba sổ riêng, xoá / khôi phục / xoá vĩnh viễn / dọn sạch qua `WindowManager`
    /// (như menu thẻ), chụp lưới thùng rác, menu chuột phải (cố gắng), tìm kiếm và trạng thái trống. Trả thư viện về như cũ.
    private static func trashScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first, let lib = c.orderedTabs.first(where: \.isLibrary) else { emit("TRASH no window"); return }
        let library = manager.library
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        library.emptyTrash()   // còn sót từ lần chạy trước
        let start = library.notebooks.count
        let a = try? library.createNotebook(title: "Rác — Giải tích", style: .blank, size: .a4Portrait, paperColor: .white)
        let b = try? library.createWhiteboard(title: "Rác — Sơ đồ")
        let o = try? library.createNotebook(title: "Rác — Đang mở", style: .blank, size: .a4Portrait, paperColor: .white)
        guard let a, let b, let o else { emit("TRASH setup ok=false"); return }
        let modifiedA = library.notebooks.first { $0.id == a }?.modified
        emit("TRASH setup ok=\(library.notebooks.count == start + 3)")
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func listed(_ id: UUID) -> Bool { library.notebooks.contains { $0.id == id } }

        // delete-open: sổ đang mở ở một tab → xoá bị từ chối, báo "Đang mở — đóng sổ trước", sổ vẫn trong thư viện.
        manager.openInNewTab(o, from: c)
        for _ in 0..<60 where manager.editor(for: o) == nil { await wait(0.1) }
        manager.reveal(tabID: lib.id)
        let r = manager.trash(o, from: lib)
        emit("TRASH delete-open refused=\(!r) msg=\(lib.errorMessage == CardMenuItems.openHint) listed=\(listed(o))")

        // recent: đóng tab sổ O (vào "Tab đã đóng"); xoá sổ thì mục đó biến mất.
        lib.errorMessage = nil
        if let owner = manager.registry.owner(of: o) { c.closeTabFromCommand(owner) }
        for _ in 0..<50 where manager.registry.owner(of: o) != nil { await wait(0.1) }
        let before = manager.recentlyClosed.items.contains { $0.notebook == o }
        manager.trash(o, from: lib)
        let after = manager.recentlyClosed.items.contains { $0.notebook == o }
        emit("TRASH recent before=\(before) after=\(after) trashed=\(library.trashed.contains { $0.id == o })")

        // section: A xoá bây giờ, B xoá cách đây 12,5 ngày (còn 18 ngày).
        manager.trash(a, from: lib)
        manager.trash(b, from: lib, now: Date().addingTimeInterval(-12.5 * 24 * 3600))
        lib.librarySection = .trash
        await wait(1)
        capture("trash.png", dir: dir)
        let badges = LibraryFilter.filterTrash(library.trashed, query: "")
            .map { "\($0.meta.title):\($0.daysLeft())" }.joined(separator: ",")
        emit("TRASH section count=\(library.trashed.count) badges=\(badges)")

        await trashMenu(c, dir: dir)

        // search: "so do" (bỏ dấu) chỉ còn bảng "Rác — Sơ đồ".
        lib.libraryQuery = "so do"
        await wait(0.5)
        capture("trash-search.png", dir: dir)
        emit("TRASH search shown=\(LibraryFilter.filterTrash(library.trashed, query: lib.libraryQuery).count)")
        lib.libraryQuery = ""
        await wait(0.3)

        let restored = manager.restoreFromTrash(a, from: lib)
        let modifiedKept = library.notebooks.first { $0.id == a }?.modified == modifiedA && modifiedA != nil
        emit("TRASH restore ok=\(restored) listed=\(listed(a)) modifiedKept=\(modifiedKept) trashCount=\(library.trashed.count)")
        let purged = manager.purgeFromTrash(o, from: lib)
        emit("TRASH purge-one ok=\(purged) trashCount=\(library.trashed.count)")
        manager.emptyTrash(from: lib)
        await wait(0.5)
        capture("trash-empty.png", dir: dir)
        emit("TRASH empty trashCount=\(library.trashed.count)")

        // purge-busy / purge: sổ quá hạn 31 ngày; thư viện bận → bỏ qua (hẹn thử lại), hết bận → xoá hẳn.
        if let e = try? library.createNotebook(title: "Rác — Cũ", style: .blank, size: .a4Portrait, paperColor: .white) {
            manager.trash(e, from: lib, now: Date().addingTimeInterval(-31 * 24 * 3600))
            manager.libraryBusy = .init(message: "x", tab: lib.id)
            let ran = manager.purgeExpiredTrash()
            emit("TRASH purge-busy skipped=\(!ran) left=\(library.trashed.count)")
            manager.libraryBusy = nil
            let before = library.trashed.count
            manager.purgeExpiredTrash()
            emit("TRASH purge expired=\(before - library.trashed.count) left=\(library.trashed.count)")
        } else { emit("TRASH purge-busy setup ok=false") }

        // recent-prune: sổ vừa vào thùng rác (chưa quá hạn) bị bỏ khỏi "Tab đã đóng" nhưng vẫn nằm trong thùng rác.
        if let f = try? library.createNotebook(title: "Rác — Gần đây", style: .blank, size: .a4Portrait, paperColor: .white) {
            manager.trash(f, from: lib)
            manager.recentlyClosed.record(ClosedTab(notebook: f, title: "Rác — Gần đây", kind: .notebook, closedAt: Date()))
            manager.purgeExpiredTrash()
            emit("TRASH recent-prune removed=\(!manager.recentlyClosed.items.contains { $0.notebook == f }) kept=\(library.trashed.contains { $0.id == f })")
        } else { emit("TRASH recent-prune setup ok=false") }

        manager.trash(a, from: lib)
        library.emptyTrash()
        lib.librarySection = .all
        emit("TRASH cleanup same=\(library.notebooks.count == start && library.trashed.isEmpty)")
    }

    /// Chuột phải vào thẻ đầu của lưới thùng rác (vị trí ước lượng theo bố cục 1280×800), chụp thẻ + menu rồi đóng menu.
    private static func trashMenu(_ c: InkWindowController, dir: URL) async {
        guard let content = c.window.contentView else { emit("TRASH menu captured=false items=-"); return }
        var items = "-"
        var captured = false
        var tracking = false
        let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            guard !tracking else { return }
            tracking = true
            nonisolated(unsafe) let menu = note.object as? NSMenu
            // Menu đang theo dõi chuột chạy vòng lặp riêng: dùng Timer mode .common, tên các mục lấy trước (giá trị thường).
            let titles = menu?.items.filter { !$0.isSeparatorItem }.map(\.title).joined(separator: ",") ?? "-"
            let timer = Timer(timeInterval: 0.3, repeats: false) { _ in
                Task { @MainActor in
                    items = titles
                    captured = captureOwnWindows(around: c.window, localRect: CGRect(x: 232, y: 120, width: 520, height: 420),
                                                 name: "trash-menu.png", dir: dir)
                    menu?.cancelTracking()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let p = NSPoint(x: 220 + 32 + 110, y: content.frame.height - 270)
        post(NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: c.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        for _ in 0..<30 where !tracking { try? await Task.sleep(for: .milliseconds(100)) }
        if tracking { for _ in 0..<30 where !captured { try? await Task.sleep(for: .milliseconds(100)) } }
        emit("TRASH menu captured=\(captured) items=\(captured ? items : "-")")
        try? await Task.sleep(for: .seconds(0.3))   // để menu đóng hẳn trước bước sau
    }

    /// Chụp vùng `localRect` (toạ độ nội dung cửa sổ, gốc trên-trái) kèm mọi cửa sổ của chính app đè lên nó (menu), ghép theo
    /// thứ tự lớp. Không chụp cửa sổ của app khác.
    private static func captureOwnWindows(around window: NSWindow, localRect: CGRect, name: String, dir: URL) -> Bool {
        guard let content = window.contentView, let primary = NSScreen.screens.first else { return false }
        let topLeft = window.convertToScreen(content.convert(NSRect(x: localRect.minX, y: content.bounds.height - localRect.maxY,
                                                                    width: localRect.width, height: localRect.height), to: nil))
        // Toạ độ Cocoa (gốc dưới-trái) → CG (gốc trên-trái màn hình chính).
        let cg = CGRect(x: topLeft.minX, y: primary.frame.height - topLeft.maxY, width: topLeft.width, height: topLeft.height)
        let windows = NSApp.windows.filter { $0.isVisible && $0.frame.intersects(topLeft) }
            .sorted { $0.level.rawValue != $1.level.rawValue ? $0.level.rawValue < $1.level.rawValue : $0 === window && $1 !== window }
        guard let base = WindowImage.capture(windowNumber: window.windowNumber, rect: cg) else { return false }
        let scale = CGFloat(base.width) / cg.width
        guard let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        for w in windows where w !== window {
            let f = w.frame.intersection(topLeft)
            let wcg = CGRect(x: f.minX, y: primary.frame.height - f.maxY, width: f.width, height: f.height)
            guard let img = WindowImage.capture(windowNumber: w.windowNumber, rect: wcg) else { continue }
            // Vị trí trong ảnh ghép (gốc dưới-trái của CGContext).
            ctx.draw(img, in: CGRect(x: (f.minX - topLeft.minX) * scale, y: (f.minY - topLeft.minY) * scale,
                                     width: f.width * scale, height: f.height * scale))
        }
        guard let out = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL, "public.png" as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, out, nil)
        return CGImageDestinationFinalize(dest)
    }

    /// Đóng cửa sổ và thoát trên các sổ tay mới tạo (xoá ở cuối): (z) tab bận → đóng cửa sổ và thoát đều bị từ chối;
    /// (z2) tác vụ thư viện đang chạy → thoát và đóng cửa sổ của tab khởi động nó bị từ chối, cửa sổ khác đóng được;
    /// (a) đóng cửa sổ lưu nét vừa vẽ; (a2) đóng cửa sổ khi lưu lỗi → bấm "Đóng không lưu" → cửa sổ đóng; (a3) cửa sổ
    /// có hai tab lưu lỗi + một tab lưu được → tab lưu được đóng, hai tab lỗi còn, "Đóng không lưu" → tab lỗi kế báo;
    /// (b) thoát với ba tab như vậy → huỷ, mọi tab còn mở, sổ lưu được đã lưu, chỉ tab lỗi đầu báo; "Đóng không lưu"
    /// → tab lỗi kế báo; (c) sửa quyền → thoát được, nét đã lưu. Mọi thông báo được tắt
    /// trước khi thoát (`NSApp.terminate` không chạy khi sheet đang mở).
    private static func lifecycleScene(manager: WindowManager) async {
        let library = manager.library
        func create(_ title: String) -> UUID? {
            try? library.createNotebook(title: title, style: .blank, size: .a4Portrait, paperColor: .white)
        }
        guard let c1 = manager.windows.first, let libTab = c1.selectedTab,
              let id = create("Vòng đời"), let fail1 = create("Lỗi 1"), let okID = create("Lưu được"), let fail2 = create("Lỗi 2")
        else { emit("TABS lifecycle no window"); return }
        let created = [id, fail1, okID, fail2]
        func lock(_ ids: [UUID], _ locked: Bool) {
            for n in ids { setPermissions(locked ? 0o500 : 0o700, of: library.folder(for: n)) }
        }
        defer { lock(created, false) }

        func open(_ nb: UUID, in tab: TabModel) async -> NotebookEditor? {
            manager.open(nb, in: tab)
            for _ in 0..<60 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if tab.editor == nil { emit("TABS lifecycle open failed") }
            return tab.editor
        }
        func openInNewWindow(_ nb: UUID) async -> (InkWindowController, TabModel, NotebookEditor)? {
            let tab = TabModel()
            let c = manager.newWindow(tabs: [tab], cascadeFrom: c1)
            guard let editor = await open(nb, in: tab) else { return nil }
            return (c, tab, editor)
        }
        func addStroke(_ editor: NotebookEditor) {
            guard let page = editor.notebook.pages.first else { return }
            let points = (0..<8).map { InkPoint(x: 120 + CGFloat($0) * 12, y: 140 + CGFloat($0 % 2) * 6, pressure: 0.5) }
            editor.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: points), to: page.id)
        }
        /// Tab "Lỗi 1", "Lưu được", "Lỗi 2" cuối dải của `c` (`reuse`: mở "Lỗi 1" trong tab thư viện này), mỗi sổ một
        /// nét; hai sổ lỗi bị khoá ghi.
        func openThree(in c: InkWindowController, reuse: TabModel? = nil) async -> [(TabModel, NotebookEditor)]? {
            var result: [(TabModel, NotebookEditor)] = []
            for (i, nb) in [fail1, okID, fail2].enumerated() {
                let tab: TabModel
                if i == 0, let reuse { tab = reuse } else { tab = TabModel(); c.insertTab(tab, at: c.strip.count) }
                guard let editor = await open(nb, in: tab) else { return nil }
                addStroke(editor)
                result.append((tab, editor))
            }
            lock([fail1, fail2], true)
            return result
        }
        func strokesOnDisk(_ nb: UUID) -> Int {
            library.reload()
            return (try? library.load(nb))?.pages.reduce(0) { $0 + $1.strokes.count } ?? -1
        }
        func waitNoSheet(_ window: NSWindow) async {
            for _ in 0..<40 where window.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        /// Bấm "Đóng không lưu" trên thông báo đang gắn ở `window`; `false` nếu không thấy nút.
        func clickDiscard(in window: NSWindow) async -> Bool {
            let discard = window.attachedSheet.flatMap { button(titled: "Đóng không lưu", in: $0.contentView) }
            discard?.performClick(nil)
            try? await Task.sleep(for: .seconds(1))
            return discard != nil
        }
        func titles(_ c: InkWindowController) -> String { c.orderedTabs.map(\.title).joined(separator: ",") }
        func isOpen(_ c: InkWindowController) -> Bool { manager.windows.contains { $0 === c } }
        func name(_ reply: NSApplication.TerminateReply) -> String {
            switch reply {
            case .terminateNow: return "terminateNow"
            case .terminateCancel: return "terminateCancel"
            case .terminateLater: return "terminateLater"
            @unknown default: return "unknown"
            }
        }

        // (z) Tab bận: đóng cửa sổ và thoát đều bị từ chối, không lưu/đóng gì.
        guard let (zc, zTab, zEditor) = await openInNewWindow(id) else { return }
        zEditor.busyMessage = "x"
        zc.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        emit("TABS busy-close windows=\(manager.windows.count) selected=\(zc.selectedTab?.title ?? "-")")
        emit("TERM busy=\(name(manager.shouldTerminate()))")
        try? await Task.sleep(for: .seconds(0.5))
        zTab.errorMessage = nil
        zEditor.busyMessage = nil
        await waitNoSheet(zc.window)

        // (z2) Tác vụ thư viện của tab thư viện cửa sổ 1 đang chạy: cửa sổ 1 không đóng, thoát bị huỷ; cửa sổ 2 đóng được.
        manager.libraryBusy = WindowManager.LibraryBusy(message: "x", tab: libTab.id)
        c1.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.3))
        zc.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        let libraryReply = manager.shouldTerminate()
        emit("TABS library-busy-close own-open=\(isOpen(c1)) other-open=\(isOpen(zc)) windows=\(manager.windows.count) message=\(libTab.errorMessage == WindowManager.busyCloseMessage)")
        emit("TERM library-busy=\(name(libraryReply)) tabs=\(c1.strip.count)")
        try? await Task.sleep(for: .seconds(0.5))
        libTab.errorMessage = nil
        manager.libraryBusy = nil
        await waitNoSheet(c1.window)

        // (a) Đóng cửa sổ lưu nét vừa vẽ.
        guard let (ac, _, aEditor) = await openInNewWindow(id) else { return }
        addStroke(aEditor)
        ac.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        emit("TABS closed-window windows=\(manager.windows.count)")
        emit("TABS saved-strokes=\(strokesOnDisk(id))")

        // (a2) Đóng cửa sổ khi lưu lỗi → thông báo `.closeWindow` → bấm "Đóng không lưu" → cửa sổ đóng, nét bị bỏ.
        guard let (fc, fTab, fEditor) = await openInNewWindow(id) else { return }
        addStroke(fEditor)
        lock([id], true)
        fc.window.performClose(nil)
        try? await Task.sleep(for: .seconds(1))
        emit("TABS close-failed windows=\(manager.windows.count) failure=\(fTab.closeFailure?.action == .closeWindow)")
        let discarded = await clickDiscard(in: fc.window)
        emit("TABS discarded button=\(discarded) windows=\(manager.windows.count) closed=\(fEditor.isClosed)")
        lock([id], false)

        // (a3) Cửa sổ có hai tab lưu lỗi quanh một tab lưu được: tab lưu được đóng (đã lưu), hai tab lỗi còn, chỉ tab
        // lỗi đầu báo; "Đóng không lưu" → tab lỗi kế báo; sửa quyền → cửa sổ đóng.
        let w = manager.newWindow(cascadeFrom: c1)
        guard let three = await openThree(in: w, reuse: w.selectedTab) else { return }
        w.window.performClose(nil)
        try? await Task.sleep(for: .seconds(1))
        emit("TABS multi-close windows=\(manager.windows.count) tabs=\(titles(w)) selected=\(w.selectedTab?.title ?? "-") ok-closed=\(three[1].1.isClosed) failure1=\(three[0].0.closeFailure?.action == .closeWindow) failure2=\(three[2].0.closeFailure != nil) ok-saved=\(strokesOnDisk(okID))")
        let retried = await clickDiscard(in: w.window)
        emit("TABS multi-retry button=\(retried) tabs=\(titles(w)) selected=\(w.selectedTab?.title ?? "-") failure2=\(three[2].0.closeFailure?.action == .closeWindow)")
        three[2].0.closeFailure = nil
        await waitNoSheet(w.window)
        lock([fail1, fail2], false)
        w.window.performClose(nil)
        try? await Task.sleep(for: .seconds(0.5))
        emit("TABS multi-done windows=\(manager.windows.count) fail1-saved=\(strokesOnDisk(fail1)) fail2-saved=\(strokesOnDisk(fail2))")

        // (b) Thoát với ba tab như vậy ở cửa sổ 1: huỷ thoát; không tab/cửa sổ nào đóng, sổ lưu được đã lưu, chỉ tab lỗi
        // đầu báo `.quit`; "Đóng không lưu" → tab đó đóng, thoát lại → tab lỗi kế báo, vẫn huỷ.
        guard let quitThree = await openThree(in: c1) else { return }
        let windowsBefore = manager.windows.count
        let first = manager.shouldTerminate()
        emit("TERM first=\(name(first)) selected=\(manager.front?.selectedTab?.title ?? "-") failure=\(quitThree[0].0.closeFailure?.action == .quit)")
        emit("TERM multi tabs=\(titles(c1)) windows=\(manager.windows.count)/\(windowsBefore) ok-open=\(!quitThree[1].1.isClosed) failure2=\(quitThree[2].0.closeFailure != nil) ok-saved=\(strokesOnDisk(okID))")
        try? await Task.sleep(for: .seconds(0.8))
        let quitRetried = await clickDiscard(in: c1.window)
        emit("TERM retry button=\(quitRetried) tabs=\(titles(c1)) selected=\(c1.selectedTab?.title ?? "-") failure2=\(quitThree[2].0.closeFailure?.action == .quit)")
        quitThree[2].0.closeFailure = nil
        await waitNoSheet(c1.window)

        // (c) Sửa quyền → thoát được (đóng mọi editor), nét của "Lỗi 2" ở (b) đã lưu.
        lock([fail1, fail2], false)
        emit("TERM second=\(name(manager.shouldTerminate())) closed=\(quitThree[2].1.isClosed)")
        emit("TERM saved-strokes=\(strokesOnDisk(fail2))")
        for n in created { try? FileManager.default.removeItem(at: library.folder(for: n)) }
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

    /// Trang đang thấy của canvas sổ `editor` trong nội dung tab đang chọn của `c` (gốc clip view của canvas, không phải
    /// `editor.currentPageIndex`). `nil` khi chưa có canvas.
    private static func canvasPage(of editor: NotebookEditor, in c: InkWindowController) -> Int? {
        let layout = PageLayout(sizes: editor.notebook.pages.map(\.size))
        var found: NSScrollView?
        func walk(_ v: NSView) {
            if found == nil, let sv = v as? NSScrollView, let doc = sv.documentView as? PagesContainerView,
               abs(doc.frame.height - layout.documentSize.height) < 1 { found = sv; return }
            v.subviews.forEach(walk)
        }
        if let root = c.selectedContentView { walk(root) }
        guard let sv = found else { return nil }
        return NotebookViewPosition(layout: layout, visibleOrigin: sv.contentView.bounds.origin,
                                    magnification: sv.magnification).pageIndex
    }

    /// Chọn `tab` rồi đo từ `select` tới lần `displayIfNeeded()` đầu tiên sau khi canvas của nó về đúng trang `before`
    /// (chờ tối đa 3 s). Trả số ms và trang thấy được lúc dừng.
    private static func selectAndMeasure(_ tab: TabModel, in c: InkWindowController, editor: NotebookEditor,
                                         until before: Int?) async -> (ms: Int, page: Int?) {
        let clock = ContinuousClock()
        let start = clock.now
        c.select(tab.id)
        var page = canvasPage(of: editor, in: c)
        while page == nil || page != before, clock.now - start < .seconds(3) {
            try? await Task.sleep(for: .milliseconds(1))
            page = canvasPage(of: editor, in: c)
        }
        c.window.displayIfNeeded()
        let elapsed = clock.now - start
        return (Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000), page)
    }

    /// Dòng log cho grep (`print` + `fflush`, không dùng NSLog vì tiền tố của nó).
    /// Cảnh `scale`: kéo ô góc dưới-phải của vùng chọn tới ×1.5 bằng chuột thật (chỉ trong cửa sổ của app).
    private static func scaleScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP scale no window"); return }
        let library = manager.library
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        guard let a = try? library.createNotebook(title: "Scale — Sổ", style: .blank, size: .a4Portrait, paperColor: .white),
              let b = try? library.createWhiteboard(title: "Scale — Bảng") else { emit("SNAP scale setup ok=false"); return }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func open(_ id: UUID) async -> TabModel? {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
            return tab
        }
        guard let tabA = await open(a), let tabB = await open(b), let ea = tabA.editor, let eb = tabB.editor else {
            emit("SNAP scale setup ok=false"); return
        }
        let window = c.window
        func send(_ t: NSEvent.EventType, _ p: NSPoint) {
            guard let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: t == .leftMouseUp ? 0 : 1) else { return }
            window.sendEvent(ev)
        }
        /// Gieo nội dung quanh `o`, chọn tất cả, rồi kéo ô góc dưới-phải. `toWindow` đổi điểm trang/thế giới sang toạ độ cửa sổ.
        func run(_ e: NotebookEditor, pid: UUID, origin o: CGPoint, tag: String, live: String, done: String?,
                 toWindow: () -> ((CGPoint) -> NSPoint)?) async {
            let pen = Stroke(kind: .pen, color: .ink, width: 4,
                             points: (0..<24).map { InkPoint(x: o.x + CGFloat($0) * 8, y: o.y + 14 * sin(CGFloat($0) / 3), pressure: 0.5) })
            let hl = Stroke(kind: .highlighter, color: RGBA(1, 0.85, 0.1, 1), width: 16,
                            points: (0..<12).map { InkPoint(x: o.x + 10 + CGFloat($0) * 14, y: o.y + 36, pressure: 0.5) })
            e.addStroke(pen, to: pid)
            e.addStroke(hl, to: pid)
            let text = PageElement(frame: CGRect(x: o.x, y: o.y + 70, width: 200, height: 70),
                                   content: .text(TextContent(string: "Hộp chữ dài để thử xuống dòng khi phóng to", fontSize: 18, color: .ink)))
            e.mutatePage(pid) { $0.elements.append(text) }
            let img = NSImage(size: NSSize(width: 160, height: 100), flipped: false) { r in
                NSColor.systemTeal.setFill(); r.fill()
                NSColor.white.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 40, dy: 20)).fill()
                return true
            }
            e.addImage(img, to: pid, at: CGPoint(x: o.x + 100, y: o.y + 200))
            let imgID = e.page(pid)?.elements.first { if case .image = $0.content { return true } else { return false } }?.id
            e.tool = .lasso
            e.selection = InkSelection(pageID: pid, strokeIDs: [pen.id, hl.id], elementIDs: Set([text.id] + (imgID.map { [$0] } ?? [])))
            await wait(0.8)
            guard let map = toWindow(), let vb = e.selectionVisualBounds() else { emit("SNAP scale \(tag) setup ok=false"); return }
            let before = e.page(pid)
            let penW0 = (pen.points.last?.x ?? 0) - (pen.points.first?.x ?? 0)
            let imgW0 = before?.elements.first { $0.id == imgID }?.frame.width ?? 0
            let pad: CGFloat = 4
            let handle = CGPoint(x: vb.maxX + pad, y: vb.maxY + pad)
            let target = CGPoint(x: vb.minX + (handle.x - vb.minX) * 1.5, y: vb.minY + (handle.y - vb.minY) * 1.5)
            send(.leftMouseDown, map(handle))
            for i in 1...6 {
                let f = CGFloat(i) / 6
                send(.leftMouseDragged, map(CGPoint(x: handle.x + (target.x - handle.x) * f, y: handle.y + (target.y - handle.y) * f)))
            }
            await wait(0.5)
            capture(live, dir: dir)
            send(.leftMouseUp, map(target))
            await wait(0.6)
            if let done { capture(done, dir: dir) }
            let after = e.page(pid)
            let sp = after?.strokes.first { $0.kind == .pen }
            let factor = ((sp?.points.last?.x ?? 0) - (sp?.points.first?.x ?? 0)) / max(penW0, 0.001)
            let imgW1 = after?.elements.first { if case .image = $0.content { return true } else { return false } }?.frame.width ?? 0
            let textFont: CGFloat = after?.elements.compactMap { el -> CGFloat? in
                if case .text(let t) = el.content { return t.fontSize } else { return nil } }.first ?? 0
            e.undo()
            await wait(0.3)
            let restored = e.page(pid)?.strokes.map(\.points) == before?.strokes.map(\.points)
                && e.page(pid)?.elements.map(\.frame) == before?.elements.map(\.frame)
            let steps = restored ? 1 : 2
            emit(String(format: "SNAP scale %@ factor=%.2f strokes=%d undo-steps=%d imgW=%.0f->%.0f font=%.1f", tag, factor,
                        after?.strokes.count ?? 0, steps, imgW0, imgW1, textFont))
            emit("SNAP scale \(tag) undo restored=\(restored)")
            // Con trỏ góc không được tồn tại sau khi đổi công cụ / bỏ chọn.
            e.selection = InkSelection(pageID: pid, strokeIDs: Set(e.page(pid)?.strokes.map(\.id) ?? []), elementIDs: Set(e.page(pid)?.elements.map(\.id) ?? []))
            await wait(0.3)
            if let vb2 = e.selectionVisualBounds() {
                let hp = CGPoint(x: vb2.maxX + pad, y: vb2.maxY + pad)
                func probe(_ h: CGPoint) {
                    if let v = firstView(PageCanvasView.self, in: selectedContentView(of: window)) { v.debugHoverCorner(at: h) }
                    if let w = firstView(WhiteboardView.self, in: selectedContentView(of: window)) { w.debugHoverCorner(at: h) }
                }
                func isScale() -> Bool {
                    (firstView(PageCanvasView.self, in: selectedContentView(of: window))?.debugCursorIsScale)
                        ?? (firstView(WhiteboardView.self, in: selectedContentView(of: window))?.debugCursorIsScale) ?? false
                }
                probe(hp)
                let hovering = isScale()
                e.tool = .pen
                await wait(0.2)
                let afterTool = isScale()
                e.tool = .lasso
                probe(hp)
                let again = isScale()
                e.selection = nil
                await wait(0.2)
                let afterDeselect = isScale()
                emit("SNAP scale \(tag) cursor hover=\(hovering) afterPen=\(afterTool) rehover=\(again) afterDeselect=\(afterDeselect)")
            }
        }

        c.select(tabA.id)
        await wait(1)
        guard let p1 = ea.notebook.pages.first?.id else { return }
        await run(ea, pid: p1, origin: CGPoint(x: 100, y: 150), tag: "page", live: "scale-live.png", done: "scale-done.png") {
            guard let canvas = firstView(PageCanvasView.self, in: selectedContentView(of: window)) else { return nil }
            if let sv = canvas.enclosingScrollView {   // thu nhỏ để cả vùng chọn (và ô góc, sau ×1.5) nằm trong khung nhìn
                sv.magnification = 0.8
                canvas.noteMagnificationChange()
                sv.contentView.scroll(to: .zero)
                sv.reflectScrolledClipView(sv.contentView)
            }
            return { canvas.convert($0, to: nil) }
        }
        c.select(tabB.id)
        await wait(1)
        guard let bp = eb.notebook.pages.first?.id else { return }
        let origin = CGPoint(x: 0, y: 0)
        if let w = firstView(WhiteboardView.self, in: selectedContentView(of: window)) {
            #if DEBUG
            w.debugSetZoom(1, showing: CGRect(x: -100, y: -60, width: 500, height: 450))
            #endif
            await wait(0.6)
        }
        await run(eb, pid: bp, origin: origin, tag: "board", live: "scale-board.png", done: nil) {
            guard let w = firstView(WhiteboardView.self, in: selectedContentView(of: window)) else { return nil }
            return { w.convert(w.camera.worldToView($0), to: nil) }
        }
    }

    /// Cảnh `shapes`: vẽ 5 loại hình bằng công cụ Hình, 2 nét bút giữ yên để nắn, phóng ×2 chữ nhật đã nắn.
    private static func shapesScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP shapes no window"); return }
        let library = manager.library
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        guard let a = try? library.createNotebook(title: "Shapes — Sổ", style: .blank, size: .a4Portrait, paperColor: .white),
              let b = try? library.createWhiteboard(title: "Shapes — Bảng") else { emit("SNAP shapes setup ok=false"); return }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func open(_ id: UUID) async -> TabModel? {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
            return tab
        }
        guard let tabA = await open(a), let tabB = await open(b), let ea = tabA.editor, let eb = tabB.editor else {
            emit("SNAP shapes setup ok=false"); return
        }
        let window = c.window
        func send(_ t: NSEvent.EventType, _ p: NSPoint) {
            guard let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: t == .leftMouseUp ? 0 : 1) else { return }
            window.sendEvent(ev)
        }
        /// Một cử chỉ: nhấn ở điểm đầu, kéo qua các điểm, (tuỳ chọn) đứng yên `hold` giây, nhả ở điểm cuối.
        func gesture(_ pts: [CGPoint], map: (CGPoint) -> NSPoint, hold: Double = 0) async {
            guard let first = pts.first, let last = pts.last else { return }
            send(.leftMouseDown, map(first))
            for p in pts.dropFirst() { send(.leftMouseDragged, map(p)) }
            if hold > 0 { await wait(hold) }
            send(.leftMouseUp, map(last))
        }
        func line(_ a: CGPoint, _ b: CGPoint, n: Int = 24) -> [CGPoint] {
            (0...n).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / CGFloat(n), y: a.y + (b.y - a.y) * CGFloat($0) / CGFloat(n)) }
        }
        func noise(_ i: Int) -> CGPoint { CGPoint(x: 1.6 * sin(CGFloat(i) * 1.7), y: 1.6 * cos(CGFloat(i) * 2.3)) }
        func noisyRect(_ r: CGRect) -> [CGPoint] {
            let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                     CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX + 2, y: r.minY + 2)]
            var out: [CGPoint] = []
            for k in 0..<4 { out += line(c[k], c[k + 1], n: 18).dropLast() }
            out.append(c[4])
            return out.enumerated().map { CGPoint(x: $1.x + noise($0).x, y: $1.y + noise($0).y) }
        }
        func noisyCircle(center o: CGPoint, r: CGFloat) -> [CGPoint] {
            (0...56).map { i in
                let t = CGFloat(i) / 54 * 2 * .pi
                let n = noise(i)
                return CGPoint(x: o.x + (r + n.x) * cos(t), y: o.y + (r + n.y) * sin(t))
            }
        }

        // Trang: 5 loại hình, 2 nét bút nắn, phóng ×2 chữ nhật đã nắn.
        c.select(tabA.id)
        await wait(1)
        guard let p1 = ea.notebook.pages.first?.id,
              let canvas = firstView(PageCanvasView.self, in: selectedContentView(of: window)) else { emit("SNAP shapes setup ok=false"); return }
        if let sv = canvas.enclosingScrollView {
            sv.magnification = 0.8
            canvas.noteMagnificationChange()
            sv.contentView.scroll(to: .zero)
            sv.reflectScrolledClipView(sv.contentView)
        }
        let pageMap: (CGPoint) -> NSPoint = { canvas.convert($0, to: nil) }
        ea.tool = .shape
        ea.penColor = RGBA(0.1, 0.3, 0.8, 1)
        ea.penWidth = 3
        for (i, kind) in ShapeKind.allCases.enumerated() {
            ea.shapeKind = kind
            let x = 40 + CGFloat(i) * 105
            await gesture(line(CGPoint(x: x, y: 260), CGPoint(x: x + 90, y: 330), n: 8), map: pageMap)
            await wait(0.1)
        }
        ea.tool = .pen
        ea.penColor = .ink
        await gesture(noisyRect(CGRect(x: 60, y: 540, width: 110, height: 70)), map: pageMap, hold: 0.8)
        await wait(0.2)
        let rectStroke = ea.page(p1)?.strokes.last
        await gesture(noisyCircle(center: CGPoint(x: 400, y: 580), r: 45), map: pageMap, hold: 0.8)
        await wait(0.2)
        let circleStroke = ea.page(p1)?.strokes.last
        // Nét bút giữ yên thì nắn: đường nắn dày đặc hơn nhiều so với số điểm kéo.
        let snapped = [rectStroke, circleStroke].filter { ($0?.points.count ?? 0) > 120 }.count
        let strokes = ea.page(p1)?.strokes ?? []
        let kinds = Set(strokes.map { $0.kind.rawValue }).sorted().joined(separator: ",")
        // Chọn chữ nhật đã nắn rồi phóng ×2 bằng ô góc dưới-phải.
        ea.tool = .lasso
        if let r = rectStroke { ea.selection = InkSelection(pageID: p1, strokeIDs: [r.id], elementIDs: []) }
        await wait(0.8)
        var scaled = false
        var scaleFactor: CGFloat = 0
        if let vb = ea.selectionVisualBounds() {
            let handle = CGPoint(x: vb.maxX + 4, y: vb.maxY + 4)
            let target = CGPoint(x: vb.minX + (handle.x - vb.minX) * 2, y: vb.minY + (handle.y - vb.minY) * 2)
            await gesture(line(handle, target, n: 8), map: pageMap)
            await wait(0.6)
            func span(_ st: Stroke?) -> CGFloat {
                let xs = st?.points.map(\.x) ?? []
                return (xs.max() ?? 0) - (xs.min() ?? 0)
            }
            let w1 = (ea.page(p1)?.strokes ?? []).map { span($0) }.max() ?? 0
            scaleFactor = w1 / max(span(rectStroke), 1)
            scaled = abs(scaleFactor - 2) < 0.25
        }
        capture("shapes-page.png", dir: dir)
        ea.undo()   // hoàn tác phóng; phần còn lại là các nét vừa vẽ
        var steps = 0
        while ea.canUndo && steps < 20 { ea.undo(); steps += 1 }
        emit("SNAP shapes strokes=\(strokes.count) kinds=\(kinds) snapped=\(snapped) undo-steps=\(steps) scaled2x=\(scaled) factor=\(String(format: "%.2f", scaleFactor)) pts=\(rectStroke?.points.count ?? 0)/\(circleStroke?.points.count ?? 0)")

        // Bảng trắng: mũi tên + elip.
        c.select(tabB.id)
        await wait(1)
        guard let bp = eb.notebook.pages.first?.id,
              let w = firstView(WhiteboardView.self, in: selectedContentView(of: window)) else { return }
        #if DEBUG
        w.debugSetZoom(1, showing: CGRect(x: -100, y: -60, width: 500, height: 350))
        #endif
        await wait(0.6)
        let boardMap: (CGPoint) -> NSPoint = { w.convert(w.camera.worldToView($0), to: nil) }
        eb.tool = .shape
        eb.penColor = RGBA(0.8, 0.2, 0.15, 1)
        eb.penWidth = 3
        eb.shapeKind = .arrow
        await gesture(line(CGPoint(x: 0, y: 40), CGPoint(x: 160, y: 120), n: 8), map: boardMap)
        eb.shapeKind = .ellipse
        await gesture(line(CGPoint(x: 200, y: 20), CGPoint(x: 340, y: 150), n: 8), map: boardMap)
        await wait(0.6)
        capture("shapes-board.png", dir: dir)
        emit("SNAP shapes board strokes=\(eb.page(bp)?.strokes.count ?? 0)")
    }

    /// `pens-style-samples.png`: bốn ảnh minh hoạ kiểu nét xếp dọc trên nền sáng (trái) và tối (phải), nhuộm bằng
    /// màu chữ như menu làm với ảnh template.
    private static func writeStyleSamples(dir: URL) {
        let styles = PenStyle.allCases
        let sz = PenStyleSample.size, pad: CGFloat = 12, gap: CGFloat = 10, scale: CGFloat = 3
        let panelW = sz.width + pad * 2, panelH = (sz.height + gap) * CGFloat(styles.count) - gap + pad * 2
        let w = Int(panelW * 2 * scale), h = Int(panelH * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        let panels: [(NSColor, NSColor)] = [(NSColor(white: 0.97, alpha: 1), NSColor(white: 0.1, alpha: 1)),
                                            (NSColor(white: 0.16, alpha: 1), NSColor(white: 0.95, alpha: 1))]
        for (k, (bg, fg)) in panels.enumerated() {
            let x0 = CGFloat(k) * panelW
            ctx.setFillColor(bg.cgColor)
            ctx.fill(CGRect(x: x0, y: 0, width: panelW, height: panelH))
            for (i, st) in styles.enumerated() {
                guard let cg = PenStyleSampleImages.image(for: st).cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { continue }
                let r = CGRect(x: x0 + pad, y: panelH - pad - sz.height - CGFloat(i) * (sz.height + gap), width: sz.width, height: sz.height)
                ctx.saveGState()
                ctx.clip(to: r, mask: cg)
                ctx.setFillColor(fg.cgColor)
                ctx.fill(r)
                ctx.restoreGState()
            }
        }
        guard let out = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: dir.appendingPathComponent("pens-style-samples.png"))
        emit("SNAP pens style-samples ok=\(styles.count)")
    }

    /// Cảnh `gotopage`: bấm số trang trên viên số trang, gõ số, Enter → tới trang đó (kẹp vào phạm vi);
    /// Esc huỷ. Gõ số không được đổi công cụ.
    private static func gotopageScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP gotopage no window"); return }
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        guard let id = try? manager.library.createNotebook(title: "GoTo — Sổ", style: .lined, size: .a4Portrait, paperColor: .white) else {
            emit("SNAP gotopage setup ok=false"); return
        }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        let tab = TabModel()
        c.insertTabAfterSelected(tab)
        manager.open(id, in: tab)
        for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
        guard let e = tab.editor else { emit("SNAP gotopage setup ok=false"); return }
        c.select(tab.id)
        await wait(1)
        for _ in 0..<11 { e.addPage() }
        e.goToPage(0)
        e.tool = .pen
        await wait(1)
        let window = c.window
        let count = e.notebook.pages.count
        func send(_ type: NSEvent.EventType, _ p: NSPoint = .zero, chars: String = "", code: UInt16 = 0) {
            let ev: NSEvent?
            switch type {
            case .keyDown, .keyUp:
                ev = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, characters: chars,
                                      charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
            default:
                ev = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                        pressure: type == .leftMouseUp ? 0 : 1)
            }
            if let ev { window.sendEvent(ev) }
        }
        func key(_ chars: String, code: UInt16) { send(.keyDown, chars: chars, code: code); send(.keyUp, chars: chars, code: code) }
        func clickNumber() async {
            let p = NSPoint(x: 723, y: 33)
            send(.leftMouseDown, p); send(.leftMouseUp, p)
            await wait(0.5)
        }
        func typeDigits(_ digits: String) async {
            for ch in digits { key(String(ch), code: 0); await wait(0.05) }
            await wait(0.3)
        }
        func log(_ tag: String) {
            emit("SNAP gotopage \(tag) page=\(e.currentPageIndex + 1) count=\(count) tool=\(e.tool)")
        }
        func focus() { emit("SNAP gotopage focus=\(String(describing: window.firstResponder.map { type(of: $0) } as Any))") }
        let tool0 = e.tool
        log("start")
        await clickNumber()
        await typeDigits("7")
        capture("gotopage-editing.png", dir: dir)
        key("\r", code: 36)
        await wait(0.8)
        log("enter7")
        focus()
        key("e", code: 14)
        await wait(0.3)
        emit("SNAP gotopage afterE tool=\(e.tool)")
        e.tool = tool0
        emit("SNAP gotopage toolUnchanged=\(e.tool == tool0)")
        await clickNumber()
        await typeDigits("99")
        key("\r", code: 36)
        await wait(0.8)
        log("enter99")
        await clickNumber()
        await typeDigits("3")
        key("\u{1b}", code: 53)
        await wait(0.5)
        log("esc3")
        focus()
        key("e", code: 14)
        await wait(0.3)
        emit("SNAP gotopage afterEscE tool=\(e.tool)")
        capture("gotopage-after.png", dir: dir)
    }

    /// Cảnh `journal`: thêm một nét vào bảng trắng lớn nhất của thư viện, chờ tự lưu → chỉ `journal.bin` lớn lên,
    /// `notebook.json` giữ nguyên; đóng tab, mở lại (đọc base + nhật ký) → đủ số nét (log `SNAP journal …`).
    private static func journalScene(manager: WindowManager) async {
        guard let c = manager.windows.first,
              let meta = manager.library.notebooks.filter({ $0.kind == .whiteboard }).max(by: {
                  let size = { (m: NotebookMeta) in
                      ((try? FileManager.default.attributesOfItem(atPath: manager.library.folder(for: m.id)
                          .appendingPathComponent("notebook.json").path)[.size]) as? Int) ?? 0 }
                  return size($0) < size($1)
              }) else { emit("SNAP journal no board"); return }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        let folder = manager.library.folder(for: meta.id)
        func files() -> String {
            let fm = FileManager.default
            func info(_ n: String) -> String {
                guard let a = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(n).path) else { return "\(n)=none" }
                let t = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                return "\(n)=\(a[.size] as? Int ?? -1)B@\(Int(t))"
            }
            return info("notebook.json") + " " + info("journal.bin")
        }
        func open() async -> NotebookEditor? {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(meta.id, in: tab)
            for _ in 0..<150 where tab.editor == nil { await wait(0.1) }
            c.select(tab.id)
            await wait(1)
            return tab.editor
        }
        emit("SNAP journal before \(files())")
        guard let e = await open(), let pid = e.notebook.pages.first?.id else { emit("SNAP journal open ok=false"); return }
        let count0 = e.notebook.pages[0].strokes.count
        for k in 0..<3 {
            let y = CGFloat(40 + 20 * k)
            let pts = (0...10).map { InkPoint(x: 40 + CGFloat($0) * 10, y: y, pressure: 1) }
            e.addStroke(Stroke(kind: .pen, color: .ink, width: 2, points: pts), to: pid)
            await wait(2.5)   // tự lưu sau 1,2 s + ghi
            emit("SNAP journal save\(k + 1) dirty=\(e.isDirty) \(files())")
        }
        emit("SNAP journal closed=\(closeOwnerTab(of: meta.id, manager: manager)) \(files())")
        await wait(0.5)
        guard let e2 = await open() else { emit("SNAP journal reopen ok=false"); return }
        let count1 = e2.notebook.pages[0].strokes.count
        emit("SNAP journal reopen strokes \(count0) → \(count1) ok=\(count1 == count0 + 3) newEditor=\(e2 !== e)")
    }

    /// Cảnh `viewpos`: cuộn + phóng sổ tay 12 trang và kéo + phóng bảng trắng, đóng tab (editor đóng, vị trí ghi xuống
    /// `view.json` / `camera.json`), mở lại ở tab mới (editor mới đọc từ đĩa) → về đúng chỗ (log `SNAP viewpos …`).
    private static func viewposScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP viewpos no window"); return }
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func openTab(_ id: UUID) async -> NotebookEditor? {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
            c.select(tab.id)
            await wait(1.5)
            return tab.editor
        }
        func scrollView(_ e: NotebookEditor) -> NSScrollView? {
            let h = PageLayout(sizes: e.notebook.pages.map(\.size)).documentSize.height
            return firstView(NSScrollView.self, in: c.selectedContentView) {
                ($0.documentView as? PagesContainerView).map { abs($0.frame.height - h) < 1 } ?? false
            }
        }
        func position(_ e: NotebookEditor) -> NotebookViewPosition? {
            guard let sv = scrollView(e) else { return nil }
            return NotebookViewPosition(layout: PageLayout(sizes: e.notebook.pages.map(\.size)),
                                        visibleOrigin: sv.contentView.bounds.origin, magnification: sv.magnification)
        }

        // Sổ tay
        guard let nid = try? manager.library.createNotebook(title: "ViewPos — Sổ", style: .lined, size: .a4Portrait, paperColor: .white),
              let e = await openTab(nid) else { emit("SNAP viewpos notebook setup ok=false"); return }
        for _ in 0..<11 { e.addPage() }
        await wait(1)
        let fresh = position(e)
        emit("SNAP viewpos notebook fresh page=\(fresh?.pageIndex ?? -1)")
        guard let sv = scrollView(e) else { emit("SNAP viewpos notebook noScroll"); return }
        sv.magnification = 1.5
        let layout = PageLayout(sizes: e.notebook.pages.map(\.size))
        let clip = sv.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: CGPoint(x: clip.bounds.minX, y: layout.frames[6].minY + 250),
                                                        size: clip.bounds.size)).origin)
        sv.reflectScrolledClipView(clip)
        await wait(1.2)
        let before = position(e)
        capture("viewpos-notebook-before.png", dir: dir)
        emit("SNAP viewpos notebook before page=\(before?.pageIndex ?? -1) off=\(Int(before?.offsetInPage ?? -1)) mag=\(before?.magnification ?? -1)")
        emit("SNAP viewpos notebook closed=\(closeOwnerTab(of: nid, manager: manager)) editorClosed=\(e.isClosed)")
        await wait(0.5)
        let file = ViewPositionFile.read(from: manager.library.folder(for: nid))
        emit("SNAP viewpos notebook file page=\(file?.pageIndex ?? -1) off=\(Int(file?.offsetInPage ?? -1))")
        guard let e2 = await openTab(nid) else { emit("SNAP viewpos notebook reopen ok=false"); return }
        let after = position(e2)
        capture("viewpos-notebook-after.png", dir: dir)
        let ok = before != nil && after != nil && before!.pageIndex == after!.pageIndex
            && abs(before!.offsetInPage - after!.offsetInPage) < 2 && abs(before!.magnification - after!.magnification) < 0.01
        emit("SNAP viewpos notebook after page=\(after?.pageIndex ?? -1) off=\(Int(after?.offsetInPage ?? -1)) mag=\(after?.magnification ?? -1) newEditor=\(e2 !== e) ok=\(ok)")

        // Bảng trắng
        guard let bid = try? manager.library.createWhiteboard(title: "ViewPos — Bảng"), await openTab(bid) != nil,
              let board = firstView(WhiteboardView.self, in: c.selectedContentView) else {
            emit("SNAP viewpos board setup ok=false"); return
        }
        board.debugCenter(CGPoint(x: 2400, y: 1800), zoom: 2)
        await wait(1.5)
        let camBefore = board.debugCamera
        emit("SNAP viewpos board closed=\(closeOwnerTab(of: bid, manager: manager))")
        await wait(0.5)
        guard await openTab(bid) != nil, let board2 = firstView(WhiteboardView.self, in: c.selectedContentView) else {
            emit("SNAP viewpos board reopen ok=false"); return
        }
        let camAfter = board2.debugCamera
        let bok = abs(camBefore.zoom - camAfter.zoom) < 0.001 && abs(camBefore.offset.x - camAfter.offset.x) < 1
            && abs(camBefore.offset.y - camAfter.offset.y) < 1
        emit("SNAP viewpos board before=\(camBefore) after=\(camAfter) newView=\(board2 !== board) ok=\(bok)")
    }

    /// Cảnh `pens`: 4 kiểu nét (đường cong S + đường thẳng), nét đứt chậm bị tẩy một phần, bảng trắng ở
    /// độ phóng 0.5 và 2 (hạt bút chì không đứt ở ranh giới tile), thanh tuỳ chọn và popover chọn màu.
    /// Cài đặt bút dùng suite riêng của SNAP (`PenSettingsStore.shared` tự cô lập khi có `INKNOTE_SNAPSHOT_DIR`).
    private static func pensScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP pens no window"); return }
        let library = manager.library
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        guard let a = try? library.createNotebook(title: "Pens — Sổ", style: .blank, size: .a4Portrait, paperColor: .white),
              let b = try? library.createWhiteboard(title: "Pens — Bảng") else { emit("SNAP pens setup ok=false"); return }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func open(_ id: UUID) async -> TabModel? {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
            return tab
        }
        guard let tabA = await open(a), let tabB = await open(b), let ea = tabA.editor, let eb = tabB.editor else {
            emit("SNAP pens setup ok=false"); return
        }
        let window = c.window
        let colors: [PenStyle: RGBA] = [.ballpoint: RGBA(0.1, 0.1, 0.5, 1), .pencil: RGBA(0.25, 0.25, 0.25, 1),
                                        .fountain: RGBA(0.05, 0.2, 0.6, 1), .dashed: RGBA(0.75, 0.15, 0.1, 1)]
        /// Cùng một đường cong S (độ dày/áp lực đổi dần) + đường thẳng cho mỗi kiểu, đặt từ `o`, tỉ lệ `k`.
        func seed(_ e: NotebookEditor, pid: UUID, origin o: CGPoint, k: CGFloat, rowGap: CGFloat) -> [Stroke] {
            var out: [Stroke] = []
            for (i, st) in PenStyle.allCases.enumerated() {
                let y0 = o.y + CGFloat(i) * rowGap * k
                let curve = (0...120).map { j -> InkPoint in
                    let t = CGFloat(j) / 120
                    return InkPoint(x: o.x + t * 260 * k, y: y0 + 34 * k * sin(t * 2 * .pi), pressure: 0.35 + 0.6 * abs(sin(t * .pi)))
                }
                let straight = (0...60).map { j in InkPoint(x: o.x + 300 * k + CGFloat(j) * 4 * k, y: y0 + CGFloat(j) * 0.4 * k, pressure: 0.6) }
                for pts in [curve, straight] {
                    let s = Stroke(kind: .pen, color: colors[st] ?? .ink, width: 4 * k, points: pts, style: st)
                    e.addStroke(s, to: pid); out.append(s)
                }
            }
            return out
        }

        // Trang.
        c.select(tabA.id)
        await wait(1)
        guard let p1 = ea.notebook.pages.first?.id,
              let canvas = firstView(PageCanvasView.self, in: selectedContentView(of: window)) else { emit("SNAP pens setup ok=false"); return }
        if let sv = canvas.enclosingScrollView {
            sv.magnification = 0.9
            canvas.noteMagnificationChange()
            sv.contentView.scroll(to: .zero)
            sv.reflectScrolledClipView(sv.contentView)
        }
        // Vừa chiều rộng như người dùng bấm: trang phải căn giữa và không nằm dưới thanh công cụ dọc.
        ea.commands.send(.fitWidth)
        await wait(0.8)
        _ = seed(ea, pid: p1, origin: CGPoint(x: 40, y: 80), k: 1, rowGap: 110)
        // Nét đứt vẽ chậm: 600 mẫu cách nhau 0,5 pt; tẩy một phần ở giữa → 2 đoạn.
        let slowY: CGFloat = 560
        let slow = Stroke(kind: .pen, color: RGBA(0.1, 0.5, 0.2, 1), width: 3,
                          points: (0..<600).map { InkPoint(x: 40 + CGFloat($0) * 0.5, y: slowY, pressure: 0.5) }, style: .dashed)
        ea.addStroke(slow, to: p1)
        ea.eraserMode = .partial
        _ = ea.erase(on: p1, samples: [CGPoint(x: 40 + 150, y: slowY)], radius: 10)
        let dashedPieces = (ea.page(p1)?.strokes ?? []).filter { $0.style == .dashed && abs($0.bounds.midY - slowY) < 4 }.count
        await wait(0.8)
        capture("pens-page.png", dir: dir)

        // Thanh tuỳ chọn của bút + popover chọn màu (bấm nút cầu vồng bằng cây trợ năng).
        ea.tool = .pen
        ea.penStyle = .fountain
        await wait(0.8)
        capture("pens-toolbar.png", dir: dir)
        await railShortWindowCheck(window: window, dir: dir, wait: wait)
        func findPress(_ e: Any?, label: String, depth: Int = 0) -> NSAccessibilityProtocol? {
            guard depth < 40, let obj = e as? NSAccessibilityProtocol else { return nil }
            if obj.accessibilityLabel() == label { return obj }
            for ch in obj.accessibilityChildren() ?? [] { if let f = findPress(ch, label: label, depth: depth + 1) { return f } }
            return nil
        }
        var popover = false
        if let root = window.contentView {
            if let btn = findPress(root, label: "Màu tuỳ chọn") {
                _ = btn.accessibilityPerformPress()
            } else {
                // Cây trợ năng của SwiftUI không lộ nút: bấm bằng chuột thật vào vị trí nút cầu vồng (sau 6 ô màu bút).
                let p = NSPoint(x: 704, y: root.bounds.height - 117)
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                   pressure: t == .leftMouseUp ? 0 : 1) { window.sendEvent(ev) }
                }
            }
            await wait(0.8)
            if let pw = NSApp.windows.first(where: { $0 !== window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) {
                popover = true
                capture("pens-colorpicker.png", dir: dir, window: pw)
            } else {
                capture("pens-colorpicker.png", dir: dir)
            }
            // Đóng popover.
            for w in NSApp.windows where w !== window && String(describing: type(of: w)).contains("Popover") { w.close() }
            // Màu thuộc bảng màu (xanh dương #1A5CE0…): popover phải mở từ đúng màu đó, không phải đen.
            ea.penColor = RGBA.penPalette[1]
            await wait(0.6)
            if let btn = findPress(root, label: "Màu tuỳ chọn") {
                _ = btn.accessibilityPerformPress()
            } else {
                let p = NSPoint(x: 704, y: root.bounds.height - 117)
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                   pressure: t == .leftMouseUp ? 0 : 1) { window.sendEvent(ev) }
                }
            }
            await wait(0.8)
            // `close()` không đặt lại binding của SwiftUI: nếu lần bấm này chỉ bật `showing` về false thì bấm thêm lần nữa.
            func popoverWindow() -> NSWindow? {
                NSApp.windows.first(where: { $0 !== window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") })
            }
            if popoverWindow() == nil {
                let p = NSPoint(x: 704, y: root.bounds.height - 117)
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                   pressure: t == .leftMouseUp ? 0 : 1) { window.sendEvent(ev) }
                }
                await wait(0.8)
            }
            if let pw = popoverWindow() {
                capture("pens-colorpicker-palette.png", dir: dir, window: pw)
            }
            for w in NSApp.windows where w !== window && String(describing: type(of: w)).contains("Popover") { w.close() }
        }
        emit("SNAP pens styles=\(PenStyle.allCases.count) dashed-pieces=\(dashedPieces) popover=\(popover)")

        // Ảnh minh hoạ của menu "Kiểu nét" (NSMenu đang mở không chụp được): 4 ảnh template xếp dọc như trong menu,
        // nhuộm theo nền sáng / tối.
        writeStyleSamples(dir: dir)

        // Bảng trắng: cùng nét ở độ phóng 0.5 và 2.
        c.select(tabB.id)
        await wait(1)
        guard let bp = eb.notebook.pages.first?.id,
              let w = firstView(WhiteboardView.self, in: selectedContentView(of: window)) else { return }
        _ = seed(eb, pid: bp, origin: CGPoint(x: 0, y: 0), k: 1, rowGap: 110)
        w.debugSetZoom(0.5, showing: CGRect(x: 0, y: 0, width: 1000, height: 560))
        await wait(1.2)
        capture("pens-board-05.png", dir: dir)
        w.debugSetZoom(2, showing: CGRect(x: 120, y: 80, width: 300, height: 200))
        await wait(1.2)
        capture("pens-board-2.png", dir: dir)
        emit("SNAP pens board strokes=\(eb.page(bp)?.strokes.count ?? 0)")
    }

    /// Cảnh `widthpicker` (xem đầu tệp). Các ô yêu thích là mảng cục bộ, không ghi vào kho bút dùng chung.
    private static func widthpickerScene(dir: URL) async {
        final class Favs { var list: [CGFloat] = WidthSlot.pen(.ballpoint).defaultFavourites }
        let favs = Favs()
        let host = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 480, height: 120), styleMask: [.titled],
                            backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.makeKeyAndOrderFront(nil)
        guard let anchor = host.contentView else { return }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let ink = RGBA.ink
        let dot = dark ? Theme.textPrimary : Color(nsColor: ink.nsColor)
        /// Mở `view` trong popover, chụp, rồi (nếu có) chạy `then` khi popover còn mở và chụp lại.
        func show<V: View>(_ view: V, name: String, then: ((NSView) async -> String)? = nil) async {
            let pop = NSPopover()
            pop.behavior = .applicationDefined
            pop.animates = false
            pop.contentViewController = NSHostingController(rootView: view)
            pop.show(relativeTo: NSRect(x: 235, y: 100, width: 10, height: 10), of: anchor, preferredEdge: .minY)
            try? await Task.sleep(for: .seconds(0.8))
            guard let pv = pop.contentViewController?.view, let pw = pv.window else { emit("SNAP widthpicker \(name) window=nil"); return }
            capture("\(name).png", dir: dir, window: pw)
            emit("SNAP widthpicker \(name) size=\(Int(pw.frame.width))x\(Int(pw.frame.height))")
            if let then {
                let suffix = await then(pv)
                try? await Task.sleep(for: .seconds(0.6))
                capture("\(name)-\(suffix).png", dir: dir, window: pw)
            }
            pop.close()
            try? await Task.sleep(for: .seconds(0.3))
        }
        func toolbar(_ w: CGFloat, slot: WidthSlot = .pen(.ballpoint)) -> some View {
            WidthPickerPopover(initial: w, slot: slot, style: .ballpoint, inkColor: slot == .highlighter ? RGBA.highlighterPalette[0] : ink,
                               dotColor: slot == .highlighter ? Color(nsColor: RGBA.highlighterPalette[0].withAlpha(1).nsColor) : dot,
                               favourites: { slot == .highlighter ? slot.defaultFavourites : favs.list }, live: true, onChange: { _ in },
                               onSaveFavourite: { i in if slot != .highlighter { favs.list[i] = slot.normalized(w) } })
        }
        await show(toolbar(20), name: "widthpicker-toolbar-20")
        await show(toolbar(2), name: "widthpicker-toolbar-2")
        await show(toolbar(7.5), name: "widthpicker-toolbar-7_5") { view in
            // Cây trợ năng của SwiftUI không lộ nút ghim: bấm chuột thật vào nút ghim của ô 2 (cạnh phải ô giữa,
            // ô rộng (232 − 2·6)/3; hàng ô cách đáy nội dung 14 + 15 pt).
            var pressed = false
            if let pw = view.window, let root = pw.contentView {
                let content = view.convert(view.bounds, to: nil)
                let chipW = (WidthPickerPopover.contentWidth - 12) / 3
                let local = NSPoint(x: 14 + chipW * 2 + 6 - 12, y: 14 + 15)
                let p = NSPoint(x: content.minX + local.x, y: content.minY + local.y)
                pressed = root.hitTest(root.convert(p, from: nil)) != nil
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: pw.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                   pressure: t == .leftMouseUp ? 0 : 1) { pw.sendEvent(ev) }
                }
            }
            emit("SNAP widthpicker pin hit=\(pressed) favs=\(favs.list.map { WidthSlot.display($0) })")
            return "saved"
        }
        await show(toolbar(14, slot: .highlighter), name: "widthpicker-highlighter")
        // Số dài nhất có thể ("12,5", "19,9") trong cả 3 ô: không được tràn hay đè lên nút ghim.
        favs.list = [12.5, 17.5, 19.9]
        await show(toolbar(15.5), name: "widthpicker-toolbar-wide")
        await show(WidthPickerPopover(initial: 2, slot: .pen(.fountain), style: .fountain, inkColor: ink, dotColor: dot,
                                      live: false, onChange: { _ in }, onSaveFavourite: nil),
                   name: "widthpicker-settings")
        await show(ColorPickerPopover(initial: .black, onPick: { _ in }), name: "widthpicker-colorpicker")
        host.close()
    }

    /// Cảnh `clipboard`: dùng pasteboard đặt tên riêng của cảnh (không bao giờ ghi `NSPasteboard.general`).
    private static func clipboardScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP clipboard no window"); return }
        let library = manager.library
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        guard let a = try? library.createNotebook(title: "Clipboard — Sổ", style: .blank, size: .a4Portrait, paperColor: .white),
              let b = try? library.createWhiteboard(title: "Clipboard — Bảng") else { emit("SNAP clipboard setup ok=false"); return }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func open(_ id: UUID) async -> TabModel? {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
            return tab
        }
        guard let tabA = await open(a), let tabB = await open(b), let ea = tabA.editor, let eb = tabB.editor else {
            emit("SNAP clipboard setup ok=false"); return
        }
        let pb = NSPasteboard(name: .init("inknote-snap-\(UUID())"))
        pb.clearContents()
        ea.pasteboard = pb
        eb.pasteboard = pb
        defer { pb.releaseGlobally() }

        // Trang 1 của sổ A: nét, hộp chữ, ảnh → chọn bằng lasso.
        c.select(tabA.id)
        await wait(1)
        guard let p1 = ea.notebook.pages.first?.id else { return }
        let pts = (0..<20).map { InkPoint(x: 150 + CGFloat($0) * 9, y: 220 + 30 * sin(CGFloat($0) / 3), pressure: 0.5) }
        let stroke = Stroke(kind: .pen, color: .ink, width: 3, points: pts)
        ea.addStroke(stroke, to: p1)
        let text = PageElement(frame: CGRect(x: 150, y: 300, width: 260, height: 40),
                               content: .text(TextContent(string: "Hộp chữ cần chép", fontSize: 20, color: .ink)))
        ea.mutatePage(p1) { $0.elements.append(text) }
        let img = NSImage(size: NSSize(width: 160, height: 100), flipped: false) { r in
            NSColor.systemTeal.setFill(); r.fill()
            NSColor.white.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 40, dy: 20)).fill()
            return true
        }
        ea.addImage(img, to: p1, at: CGPoint(x: 280, y: 420))
        let imgID = ea.page(p1)?.elements.first { if case .image = $0.content { return true } else { return false } }?.id
        ea.tool = .lasso
        ea.selection = InkSelection(pageID: p1, strokeIDs: [stroke.id], elementIDs: Set([text.id] + (imgID.map { [$0] } ?? [])))
        let sourceIDs = Set([stroke.id, text.id] + (imgID.map { [$0] } ?? []))
        await wait(0.8)

        let fr = c.window.firstResponder
        emit("SNAP clipboard focus responder=\(fr.map { String(describing: type(of: $0)) } ?? "nil")")
        // Không bấm canvas trước: chứng minh chuỗi responder + tiêu điểm tự động.
        let copied = NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        emit("SNAP clipboard copy handled=\(copied) hasInk=\(pb.data(forType: InkClipboard.type) != nil)")

        // Dán ở trang 2.
        ea.addPage(after: 0)
        ea.goToPage(1)
        ea.selection = nil
        await wait(0.8)
        // Canvas trang 1 vẫn giữ tiêu điểm; dán phải vào trang đang xem (trang 2).
        let pasted = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        await wait(0.6)
        let p2 = ea.notebook.pages[1]
        let newIDs = Set(p2.strokes.map(\.id) + p2.elements.map(\.id))
        let count = p2.strokes.count + p2.elements.count
        emit("SNAP clipboard page2 handled=\(pasted) count=\(count) ids-fresh=\(newIDs.isDisjoint(with: sourceIDs) && count == sourceIDs.count)")
        capture("clipboard-page.png", dir: dir)

        // Dán vào bảng trắng B.
        c.select(tabB.id)
        await wait(1)
        let boardFR = c.window.firstResponder
        let pastedB = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        await wait(0.8)
        let bp = eb.notebook.pages.first
        emit("SNAP clipboard board handled=\(pastedB) responder=\(boardFR.map { String(describing: type(of: $0)) } ?? "nil") count=\((bp?.strokes.count ?? 0) + (bp?.elements.count ?? 0))")
        capture("clipboard-board.png", dir: dir)

        // Chữ + PDF cùng clipboard → chữ thắng.
        pb.clearContents()
        pb.setString("Chữ thuần kèm PDF", forType: .string)
        pb.setData(Data(count: 8), forType: .pdf)
        let before = eb.notebook.pages.first?.elements.count ?? 0
        let pastedT = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        await wait(0.5)
        let els = eb.notebook.pages.first?.elements ?? []
        var kind = "none"
        if els.count == before + 1, let last = els.last { if case .text = last.content { kind = "text" } else { kind = "image" } }
        emit("SNAP clipboard text handled=\(pastedT) kind=\(kind)")

        // Phím ⌘V thật qua menu chính (có validateMenuItem), vẫn chỉ dùng pasteboard riêng của cảnh.
        func menuCmdV() -> Bool {
            let cg = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true)
            cg?.flags = [.maskCommand]
            return cg.flatMap(NSEvent.init(cgEvent:)).map { NSApp.mainMenu?.performKeyEquivalent(with: $0) ?? false } ?? false
        }
        pb.clearContents()
        pb.setString("Chữ qua menu ⌘V", forType: .string)
        pb.setData(Data(count: 8), forType: .pdf)
        let beforeM = eb.notebook.pages.first?.elements.count ?? 0
        let handledM = menuCmdV()
        await wait(0.5)
        let elsM = eb.notebook.pages.first?.elements ?? []
        var kindM = "none"
        if elsM.count == beforeM + 1, let last = elsM.last { if case .text = last.content { kindM = "text" } else { kindM = "image" } }
        emit("SNAP clipboard menu-cmdV handled=\(handledM) kind=\(kindM)")

        _ = c.window.makeFirstResponder(nil)
        let beforeU = eb.notebook.pages.first?.elements.count ?? 0
        let handledU = menuCmdV()
        await wait(0.5)
        let addedU = (eb.notebook.pages.first?.elements.count ?? 0) - beforeU
        emit("SNAP clipboard menu-cmdV-unfocused handled=\(handledU) added=\(addedU)")
    }

    /// Dời hộp chữ đang soạn bằng cách kéo dải lề (sự kiện chuột thật qua `NSWindow.sendEvent`) trên sổ tay và bảng trắng:
    /// log `SNAP textmove …`, ảnh `textmove-<loại>-hover.png` (con trỏ ở dải lề) và `textmove-<loại>-moved.png`.
    private static func textmoveScene(manager: WindowManager, dir: URL) async {
        guard let c = manager.windows.first else { emit("SNAP textmove no window"); return }
        let library = manager.library
        c.window.setContentSize(NSSize(width: 1280, height: 800))
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        guard let a = try? library.createNotebook(title: "Textmove — Sổ", style: .blank, size: .a4Portrait, paperColor: .white),
              let b = try? library.createWhiteboard(title: "Textmove — Bảng") else { emit("SNAP textmove setup ok=false"); return }
        for (kind, id) in [("page", a), ("board", b)] {
            let tab = TabModel()
            c.insertTabAfterSelected(tab)
            manager.open(id, in: tab)
            for _ in 0..<80 where tab.editor == nil { await wait(0.1) }
            guard let e = tab.editor, let pid = e.notebook.pages.first?.id else { emit("SNAP textmove \(kind) setup ok=false"); continue }
            c.select(tab.id)
            await wait(1)
            let el = PageElement(frame: CGRect(x: 200, y: 240, width: 260, height: 50),
                                 content: .text(TextContent(string: "Kéo lề để dời hộp chữ", fontSize: 20, color: .ink)))
            e.mutatePage(pid) { $0.elements.append(el) }
            e.tool = .text
            await wait(0.8)
            guard let root = selectedContentView(of: c.window) else { continue }
            var found: NSView?
            func walk(_ v: NSView) { if found == nil, v is PageCanvasView || v is WhiteboardView { found = v }; v.subviews.forEach(walk) }
            walk(root)
            guard let v = found, let window = v.window, let content = window.contentView else { emit("SNAP textmove \(kind) no canvas"); continue }
            let mid = CGPoint(x: el.frame.midX, y: el.frame.midY)
            (v as? PageCanvasView)?.beginTextEditing(existing: el, at: mid)
            (v as? WhiteboardView)?.beginTextEditing(existing: el, at: mid)
            let current: () -> NSTextView? = { (v as? PageCanvasView)?.textView ?? (v as? WhiteboardView)?.editingTextView }
            guard let tv = current(), let host = tv.superview else { emit("SNAP textmove \(kind) no text view"); continue }
            let range = NSRange(location: 3, length: 5)
            tv.setSelectedRange(range)
            await wait(0.5)
            func send(_ t: NSEvent.EventType, _ p: NSPoint) {
                guard let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                  pressure: t == .leftMouseUp ? 0 : 1) else { return }
                window.sendEvent(ev)
            }
            let before = tv.frame
            let bp = CGPoint(x: before.midX, y: before.minY + TextMetrics.boxPadding.height / 2)
            let start = host.convert(bp, to: nil)
            let hitBand = content.hitTest(content.superview?.convert(start, from: nil) ?? start).map { String(describing: type(of: $0)) } ?? "nil"
            // Con trỏ: gọi thẳng mouseMoved của text view (first responder nhận mouseMoved khi đang soạn) — dải lề giữ
            // bàn tay qua nhiều lần di chuột, vào vùng chữ về I-beam, quay lại dải lại là bàn tay.
            func cursorName() -> String {
                let c = NSCursor.current
                let known: [(String, NSCursor)] = [("openHand", .openHand), ("closedHand", .closedHand), ("iBeam", .iBeam),
                                                   ("arrow", .arrow), ("crosshair", .crosshair)]
                return known.first { $0.1 == c }?.0 ?? "other"
            }
            func move(_ p: NSPoint) {
                guard let ev = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
                else { return }
                tv.mouseMoved(with: ev)
            }
            for i in 0..<4 { move(NSPoint(x: start.x + CGFloat(i * 3), y: start.y)) }
            let bandCursor = cursorName()
            let textPoint = host.convert(CGPoint(x: before.minX + TextMetrics.boxPadding.width + 20, y: before.midY), to: nil)
            for i in 0..<3 { move(NSPoint(x: textPoint.x + CGFloat(i * 3), y: textPoint.y)) }
            let textCursor = cursorName()
            for i in 0..<3 { move(NSPoint(x: start.x + CGFloat(i * 3), y: start.y)) }
            emit("SNAP textmove \(kind) cursor band=\(bandCursor) text=\(textCursor) backToBand=\(cursorName())")
            send(.mouseMoved, start)
            await wait(0.3)
            capture("textmove-\(kind)-hover.png", dir: dir)
            send(.leftMouseDown, start)
            for i in 1...3 { send(.leftMouseDragged, NSPoint(x: start.x + CGFloat(40 * i), y: start.y - CGFloat(25 * i))) }
            send(.leftMouseUp, NSPoint(x: start.x + 120, y: start.y - 75))
            let after = tv.frame
            let editing = current() === tv && tv.superview != nil && window.firstResponder === tv && tv.selectedRange() == range
            await wait(0.4)
            capture("textmove-\(kind)-moved.png", dir: dir)
            (v as? PageCanvasHost)?.commitTextEditing()
            let committed = e.page(pid)?.elements.first { $0.id == el.id }?.frame ?? .null
            e.undo()
            let undone = e.page(pid)?.elements.first { $0.id == el.id }?.frame ?? .null
            let steps = undone == el.frame ? 1 : 0
            emit("SNAP textmove \(kind) hit=\(hitBand) before=\(before) after=\(after) editing=\(editing) committed=\(committed) undo=\(steps)")
            await wait(0.4)
        }
    }

    private static func emit(_ line: String) {
        print(line)
        fflush(stdout)
    }

    /// Hộp chữ mẫu: đang soạn có bôi đen (viền đứt, lề trong, tay nắm, tô nền) → đã chốt (không được xê dịch)
    /// → chọn bằng lasso (viền + tay nắm cùng khung có lề).
    private static func captureTextEditing(_ e: NotebookEditor, prefix: String, dir: URL) async {
        guard let root = selectedContentView(of: window) else { return }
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

    /// Thu cửa sổ để canvas cao ~320 pt, chụp `pens-rail-short.png` và kiểm tra thanh dọc vẫn nằm trọn trong canvas,
    /// không đè viên số trang (giữa dưới) và viên thu phóng (phải dưới). Khung các viên được dò bằng hit-test
    /// (mọi thứ không thuộc view canvas là chrome SwiftUI), rồi trả cửa sổ về 1280 × 800.
    private static func railShortWindowCheck(window: NSWindow, dir: URL, wait: (Double) async -> Void) async {
        func canvasView() -> NSView? {
            guard let tab = selectedContentView(of: window) else { return nil }
            var found: NSView?
            func walk(_ v: NSView) {
                if found == nil, v is WhiteboardView || v is NSScrollView && v.frame.width > 400 { found = v }
                v.subviews.forEach(walk)
            }
            walk(tab)
            return found
        }
        guard let canvas0 = canvasView() else { emit("SNAP pens rail items=\(RailItem.pens.count + RailItem.tools.count) short-fits=false"); return }
        let target: CGFloat = 320
        let delta = canvas0.bounds.height - target
        window.setContentSize(NSSize(width: 1280, height: 800 - delta))
        await wait(1)
        guard let canvas = canvasView(), let content = window.contentView else { return }
        let r = canvas.convert(canvas.bounds, to: nil)
        func isChrome(_ p: NSPoint) -> Bool {
            guard let v = content.hitTest(content.superview?.convert(p, from: nil) ?? p) else { return false }
            return !(v === canvas || v.isDescendant(of: canvas))
        }
        // Dò trong cả nội dung cửa sổ (không kẹp vào canvas): thanh tràn ra ngoài canvas sẽ đo được là tràn.
        let bounds = content.convert(content.bounds, to: nil)
        /// Khung chrome liền khối quanh `p` (bước 1 pt, trong nội dung cửa sổ).
        func extent(around p: NSPoint) -> CGRect? {
            guard isChrome(p) else { return nil }
            var x0 = p.x, x1 = p.x, y0 = p.y, y1 = p.y
            while x0 > bounds.minX, isChrome(NSPoint(x: x0 - 1, y: p.y)) { x0 -= 1 }
            while x1 < bounds.maxX, isChrome(NSPoint(x: x1 + 1, y: p.y)) { x1 += 1 }
            while y0 > bounds.minY, isChrome(NSPoint(x: p.x, y: y0 - 1)) { y0 -= 1 }
            while y1 < bounds.maxY, isChrome(NSPoint(x: p.x, y: y1 + 1)) { y1 += 1 }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        let rail = extent(around: NSPoint(x: r.minX + ToolbarLayout.railMargin + ToolbarLayout.railWidth / 2, y: r.midY))
        let zoom = extent(around: NSPoint(x: r.maxX - 16 - 20, y: r.minY + 16 + 14))
        let page = extent(around: NSPoint(x: r.midX, y: r.minY + 16 + 14))
        capture("pens-rail-short.png", dir: dir)
        var fits = false
        if let rail {
            // Thanh (cao đo được, hoặc co lại thành cuộn) phải cách mép trên/dưới canvas ≥ 16 pt và nằm trọn bên trong.
            let gapTop = rail.minY - r.minY, gapBottom = r.maxY - rail.maxY
            fits = gapTop >= 15.5 && gapBottom >= 15.5 && rail.height + 32 <= r.height + 0.5
                && rail.minX >= r.minX && rail.maxX <= r.maxX
                && !(zoom.map { rail.intersects($0) } ?? false) && !(page.map { rail.intersects($0) } ?? false)
        }
        NSLog("rail short: canvas=\(Int(r.width))x\(Int(r.height)) rail=\(String(describing: rail)) railH+32=\(Int((rail?.height ?? 0) + 32)) zoom=\(String(describing: zoom)) page=\(String(describing: page))")
        emit("SNAP pens rail items=\(RailItem.pens.count + RailItem.tools.count) short-fits=\(fits)")
        window.setContentSize(NSSize(width: 1280, height: 800))
        await wait(0.8)
    }

    /// Ghi vị trí viên tuỳ chọn (phải căn giữa canvas, nằm trên cùng) và thanh công cụ dọc (bên trái, căn giữa theo
    /// chiều cao), kèm hit-test cửa sổ tại giữa thanh dọc (phải là chrome SwiftUI) và tại giữa canvas ngay dưới viên tuỳ chọn
    /// (phải xuyên xuống canvas).
    private static func logToolbar(_ label: String) {
        guard let window, let content = window.contentView, let tabContent = selectedContentView(of: window) else { return }
        var canvas: NSView?
        func walk(_ v: NSView) {
            if canvas == nil, v is WhiteboardView || v is NSScrollView && v.frame.width > 400 { canvas = v }
            v.subviews.forEach(walk)
        }
        walk(tabContent)
        guard let canvas else { return }
        let r = canvas.convert(canvas.bounds, to: nil)
        func hit(_ p: NSPoint) -> String {
            guard let v = content.hitTest(content.superview?.convert(p, from: nil) ?? p) else { return "nil" }
            return String(describing: type(of: v))
        }
        let optionsCentre = NSPoint(x: r.midX, y: r.maxY - ToolbarLayout.topMargin - ToolbarLayout.capsuleHeight / 2)
        let railCentre = NSPoint(x: r.minX + ToolbarLayout.railMargin + ToolbarLayout.railWidth / 2, y: r.midY)
        let below = NSPoint(x: r.midX, y: r.maxY - ToolbarLayout.topInset - 4)
        NSLog("toolbar \(label): canvas=\(Int(r.width))x\(Int(r.height)) optionsCentre=(\(Int(optionsCentre.x)),\(Int(optionsCentre.y))) railCentre=(\(Int(railCentre.x)),\(Int(railCentre.y))) hit(rail)=\(hit(railCentre)) hit(belowOptions)=\(hit(below))")
    }

    /// Gốc để dò cây view của cửa sổ: view của tab đang chọn (view của tab nền ẩn không được tìm thấy).
    private static func selectedContentView(of window: NSWindow?) -> NSView? {
        (window as? InkWindow)?.controller?.selectedContentView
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

    /// `rect`: vùng cần chụp theo toạ độ màn hình (gốc trên-trái màn hình chính); `.null` = cả cửa sổ.
    static func capture(windowNumber: Int, rect: CGRect = .null) -> CGImage? {
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: CreateImage.self)
        let optionIncludingWindow: UInt32 = 1 << 3
        let boundsIgnoreFraming: UInt32 = 1 << 0
        let bestResolution: UInt32 = 1 << 3
        return fn(rect, optionIncludingWindow, UInt32(windowNumber), boundsIgnoreFraming | bestResolution)?.takeRetainedValue()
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
