# Nhiều cửa sổ và nhiều tab — kế hoạch triển khai

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Mở nhiều sổ/bảng cùng lúc, mỗi cái trong một tab gốc macOS hoặc một cửa sổ riêng, mỗi sổ chỉ mở ở một nơi, không mất dữ liệu khi đóng/thoát.

**Architecture:** Tách `AppState` (đang dùng chung cả app) thành `AppModel` (chung: thư viện, bảng sổ đang mở, trạng thái bận thư viện, danh sách cửa sổ) và `WindowState` (riêng mỗi cửa sổ: editor, sheet, lỗi). Bảng sổ đang mở (`OpenNotebookRegistry`) nằm trong InkNoteCore để test được. Tab là cửa sổ `WindowGroup` được gộp bằng tab hệ thống (AppKit `addTabbedWindow`); lệnh menu lấy `WindowState` của cửa sổ đang chọn qua `@FocusedObject`.

**Tech Stack:** Swift 5.9, SwiftUI + AppKit, macOS 14, SwiftPM, XCTest.

**Spec:** `docs/superpowers/specs/2026-11-25-multi-window-tabs-design.md`

## Global Constraints

- Nền tảng: macOS 14 (`platforms: [.macOS(.v14)]`), không thêm dependency.
- Chuỗi giao diện tiếng Việt, đúng nguyên văn: "Mở trong tab mới", "Mở trong cửa sổ mới", "Đang mở", "Đang mở — đóng sổ trước", "Đóng không lưu", "Tab mới", "Cửa sổ mới".
- Phím tắt: ⌘T = tab mới (thư viện); ⌃⌘N = cửa sổ mới (thư viện); giữ nguyên ⌘N "Sổ tay mới…", ⌥⌘N "Bảng trắng mới", ⇧⌘O nhập, ⇧⌘L "Về thư viện", ⇧⌘N "Thêm trang mới".
- Một sổ (cả sổ tay lẫn bảng trắng) chỉ mở ở một nơi; khoá là id sổ (`UUID`).
- Đóng cửa sổ cuối cùng vẫn thoát app (`applicationShouldTerminateAfterLastWindowClosed` = true).
- Không làm: khôi phục tab khi mở lại app, giới hạn số sổ mở, thanh tab tự vẽ, xử lý sổ bị xoá/đổi chỗ ngoài app.
- Build/test: `swift build --build-tests` và `swift test --skip-build`, ghi log ra file trong scratchpad, chỉ đọc dòng kết quả/lỗi.
- Công cụ DEBUG (`SnapshotDriver`, `ScrollBench`, `BoardPanBench`) tiếp tục chạy, trên cửa sổ đầu tiên.

## Review Focus

1. Bấm mở cùng một sổ hai lần thật nhanh (lần đầu còn đang đọc đĩa) → chỉ một editor, lần hai chỉ đưa tab đó lên. Test: `testClaimWhileLoadingReturnsExistingOwner` (Task 2).
2. ⌘W một tab trong lúc đang gõ dở trong hộp chữ → chữ đang gõ được chốt và lưu trước khi tab đóng. Kiểm tra tay ở Task 6, bước 4.
3. Kéo tab ra thành cửa sổ / gộp cửa sổ thành tab → sổ đi theo cửa sổ, thanh trên cùng và đèn giao thông bố cục lại ngay khi thanh tab hiện/ẩn. Kiểm tra tay ở Task 1 bước 4 và Task 6 bước 4.
4. Lệnh menu khi cửa sổ đang chọn là thư viện còn cửa sổ khác có sổ → các lệnh cần sổ bị tắt, không chạy sang cửa sổ kia. Kiểm tra tay ở Task 3 bước 5.
5. Nhân bản một sổ đang mở có thay đổi chưa lưu → bản sao có thay đổi đó. Test: `testFlushIfOpenSavesPendingChangesBeforeDuplicate` (Task 2).

---

### Task 1: Thanh tab hệ thống khớp với khung cửa sổ tự vẽ (CỔNG CHẶN)

Mục đích: chứng minh tab gốc macOS hiển thị đúng với cửa sổ ẩn tiêu đề + thanh trên cùng 48 pt + đèn giao thông tự đặt. Nếu không đạt, **dừng cả kế hoạch** và báo người dùng.

**Files:**
- Modify: `Sources/InkNote/Theme/WindowChrome.swift` (`WindowConfigurator.Probe`, `TrafficLights`)
- Modify: `Sources/InkNote/Views/LibraryView.swift` (`RootView`: lề trên khi thanh tab hiện)
- Modify: `Sources/InkNote/App/InkNoteApp.swift` (tạm thời: nút ⌘T để thử)

**Interfaces:**
- Produces: `TrafficLights.isTabBarVisible(in: NSWindow) -> Bool`; `WindowConfigurator` gán `window.tabbingIdentifier = "InkNote.main"`; `RootView` đọc chiều cao thanh tab qua `@State var tabBarInset: CGFloat` do `WindowConfigurator` báo lên (closure `onTabBarInsetChange: (CGFloat) -> Void`).

- [ ] **Step 1: Bật gộp tab.** Trong `WindowConfigurator.Probe.viewDidMoveToWindow` đặt `window.tabbingIdentifier = "InkNote.main"` (giữ `tabbingMode = .automatic`). Thêm tạm nút "Tab mới" ⌘T trong `InkNoteCommands` gọi cơ chế mở tab (thử `NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil)`; nếu SwiftUI không đáp, dùng `@Environment(\.openWindow)` rồi `keyWindow.addTabbedWindow(new, ordered: .above)` khi cửa sổ mới xuất hiện). Ghi lại cơ chế chạy được — Task 4 dùng lại.
- [ ] **Step 2: Bố cục khi thanh tab hiện.** `TrafficLights.layout(in:)`: nếu `isTabBarVisible(in:)` thì không dời vùng chứa nút (để hệ thống đặt đèn ở hàng tiêu đề); ngược lại giữ nguyên cách căn giữa thanh 48 pt hiện tại. `WindowConfigurator` theo dõi thay đổi thanh tab (KVO `window.tabGroup?.isTabBarVisible` và `\.windows`, cộng `didBecomeKey`), báo `tabBarInset` = khoảng từ đỉnh cửa sổ tới đáy thanh tab (0 khi ẩn). `RootView` thêm `.padding(.top, tabBarInset)` để thanh trên cùng nằm dưới thanh tab.
- [ ] **Step 3: Build.** Run: `swift build > $SCRATCH/build.log 2>&1; grep -E "error:" $SCRATCH/build.log` — Expected: không có dòng nào.
- [ ] **Step 4: Kiểm tra bằng mắt.** Chạy app với thư viện mẫu (`INKNOTE_LIBRARY_ROOT=<thư mục tạm> swift run InkNote`), mở 1 sổ, ⌘T 2 lần, chụp cửa sổ bằng `screencapture -l <windowid>` (lấy id bằng `osascript`/CGWindowList) ở: chế độ sáng, tối, toàn màn hình, sau khi đóng bớt còn 1 tab (thanh tab ẩn → giao diện như trước), sau khi kéo một tab ra thành cửa sổ. Đạt khi: thanh trên cùng không bị che, đèn giao thông không chồng lên nút của app, không có khoảng trống thừa khi thanh tab ẩn.
- [ ] **Step 5: Cổng chặn.** Gửi ảnh cho người dùng. Chỉ làm tiếp Task 2 khi người dùng đồng ý. Không đạt → dừng, báo lại để cân nhắc thanh tab tự vẽ.
- [ ] **Step 6: Commit**
```bash
git add Sources/InkNote/Theme/WindowChrome.swift Sources/InkNote/Views/LibraryView.swift Sources/InkNote/App/InkNoteApp.swift
git commit -m "feat(window): native tab bar fits the custom title bar"
```

### Task 2: Bảng sổ đang mở (`OpenNotebookRegistry`)

**Files:**
- Create: `Sources/InkNoteCore/Editor/OpenNotebookRegistry.swift`
- Test: `Tests/InkNoteCoreTests/OpenNotebookRegistryTests.swift`

**Interfaces:**
- Produces (tất cả `@MainActor public`):
  - `final class OpenNotebookRegistry: ObservableObject`
  - `enum ClaimResult: Equatable { case claimed, alreadyOpen(owner: UUID) }`
  - `@Published private(set) var owners: [UUID: UUID]` (id sổ → id cửa sổ)
  - `func claim(_ notebookID: UUID, by owner: UUID) -> ClaimResult` — chưa ai giữ hoặc chính `owner` giữ → `.claimed`; người khác giữ → `.alreadyOpen(owner:)`.
  - `func attach(_ editor: NotebookEditor, by owner: UUID)` — gắn editor vào mục đã claim (giữ yếu).
  - `func release(_ notebookID: UUID, by owner: UUID)` — chỉ gỡ khi đúng `owner`.
  - `func releaseAll(by owner: UUID)`
  - `func owner(of notebookID: UUID) -> UUID?`
  - `func isOpen(_ notebookID: UUID) -> Bool`
  - `func flushIfOpen(_ notebookID: UUID) -> Bool` — có editor đang mở thì `flushAll()` và trả kết quả; không mở → `true`.
  - `var openEditors: [NotebookEditor]` — các editor còn sống (dùng khi thoát app).

- [ ] **Step 1: Viết test (thất bại)** trong `OpenNotebookRegistryTests` (`@MainActor`, dùng `LibraryStore(root: tempDir("lib"), moveToTrash: false)` và `Fixtures` như `WhiteboardSupportTests`):
```swift
func testClaimWhileLoadingReturnsExistingOwner() {
    let r = OpenNotebookRegistry(), nb = UUID(), w1 = UUID(), w2 = UUID()
    XCTAssertEqual(r.claim(nb, by: w1), .claimed)          // claim trước khi đọc đĩa
    XCTAssertEqual(r.claim(nb, by: w2), .alreadyOpen(owner: w1))
    XCTAssertEqual(r.claim(nb, by: w1), .claimed)          // cùng cửa sổ: không chặn
}
func testReleaseOnlyByOwner() {
    let r = OpenNotebookRegistry(), nb = UUID(), w1 = UUID(), w2 = UUID()
    _ = r.claim(nb, by: w1)
    r.release(nb, by: w2); XCTAssertEqual(r.owner(of: nb), w1)
    r.release(nb, by: w1); XCTAssertFalse(r.isOpen(nb))
    XCTAssertEqual(r.claim(nb, by: w2), .claimed)
}
func testReleaseAllByOwner() {
    let r = OpenNotebookRegistry(), a = UUID(), b = UUID(), c = UUID(), w1 = UUID(), w2 = UUID()
    _ = r.claim(a, by: w1); _ = r.claim(b, by: w1); _ = r.claim(c, by: w2)
    r.releaseAll(by: w1)
    XCTAssertEqual(r.owners, [c: w2])
}
func testFlushIfOpenSavesPendingChangesBeforeDuplicate() async throws {
    // tạo bảng trắng, mở editor, claim+attach, addStroke (chưa lưu — trong 1,2 s debounce)
    // XCTAssertTrue(r.flushIfOpen(id)); await lib.duplicate(id)
    // bản sao (id mới trong lib.notebooks) load lên có đúng 1 nét
}
func testFlushIfOpenWhenNotOpenIsTrue() { XCTAssertTrue(OpenNotebookRegistry().flushIfOpen(UUID())) }
```
- [ ] **Step 2: Chạy để thấy thất bại.** Run: `swift build --build-tests 2>&1 | grep -E "error:" | head` — Expected: lỗi "cannot find 'OpenNotebookRegistry'".
- [ ] **Step 3: Viết `OpenNotebookRegistry`** theo Interfaces. Mục: `struct Entry { let owner: UUID; weak var editor: NotebookEditor? }` (bọc lớp hộp yếu nếu cần); `owners` cập nhật cùng lúc với từ điển mục.
- [ ] **Step 4: Chạy test.** Run: `swift test --skip-build --filter OpenNotebookRegistryTests > $SCRATCH/t.log 2>&1; grep -E "Executed|error" $SCRATCH/t.log` — Expected: `Executed 5 tests, with 0 failures`.
- [ ] **Step 5: Commit**
```bash
git add Sources/InkNoteCore/Editor/OpenNotebookRegistry.swift Tests/InkNoteCoreTests/OpenNotebookRegistryTests.swift
git commit -m "feat(core): registry of open notebooks"
```

### Task 3: Tách trạng thái theo cửa sổ + lệnh menu theo cửa sổ đang chọn

Kết quả: app hoạt động như cũ với một cửa sổ, nhưng mỗi cửa sổ/tab có sổ riêng; mở sổ đang mở ở cửa sổ khác thì đưa cửa sổ đó lên.

**Files:**
- Create: `Sources/InkNote/App/AppModel.swift`
- Create: `Sources/InkNote/App/WindowState.swift`
- Modify: `Sources/InkNote/App/InkNoteApp.swift` (bỏ `AppState`; `InkNoteApp` giữ `@StateObject var model: AppModel`; `InkNoteCommands` dùng `@FocusedObject var window: WindowState?`)
- Modify: `Sources/InkNote/Views/LibraryView.swift` (`RootView`, `LibraryView`: `@EnvironmentObject WindowState` + `AppModel`; bỏ `NSApp.windows.first`, dùng cửa sổ của chính view)
- Modify: `Sources/InkNote/Theme/WindowChrome.swift` (`WindowConfigurator` báo `NSWindow` của nó cho `WindowState`)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift`, `ScrollBench.swift`, `BoardPanBench.swift` (tham số `state: AppState` → `state: WindowState`)

**Interfaces:**
- Consumes: `OpenNotebookRegistry` (Task 2).
- Produces:
  - `@MainActor final class AppModel: ObservableObject` — `let library: LibraryStore`, `let registry: OpenNotebookRegistry`, `@Published var libraryBusyMessage: String?`, `func register(_ w: WindowState)`, `func unregister(_ w: WindowState)`, `func window(for id: UUID) -> WindowState?`, `func focus(_ w: WindowState)` (bỏ thu nhỏ, chọn tab, `makeKeyAndOrderFront`), `func runLibraryTask(_ message: String, _ work: @escaping @MainActor () async -> Void)`, `var isFirstWindowClaimed: Bool` cho công cụ DEBUG.
  - `@MainActor final class WindowState: ObservableObject, Identifiable` — `let id: UUID`, `unowned let app: AppModel`, `weak var window: NSWindow?`, `@Published var editor: NotebookEditor?`, `@Published var showNewNotebookSheet: Bool`, `@Published var errorMessage: String?`, `@Published private(set) var editorBusy: Bool`, `var isBusy: Bool` (= `editorBusy || app.libraryBusyMessage != nil`), `func open(_ notebookID: UUID)`, `func openAsync(_ notebookID: UUID) async`, `func newWhiteboard()`, `func importAsNotebook()`, `@discardableResult func closeEditor() -> Bool` (trả `false` nếu lưu lỗi; lỗi → `errorMessage`, editor vẫn được gỡ như hiện nay — Task 6 đổi phần đóng cửa sổ).
  - `openAsync`: `registry.claim` **trước** khi đọc đĩa; `.alreadyOpen(owner)` → `app.focus(app.window(for: owner)!)` và không làm gì thêm; đọc lỗi → `registry.release`; thành công → `registry.attach`. `closeEditor` gọi `registry.release`.

- [ ] **Step 1: Tạo `AppModel`, `WindowState`** theo Interfaces, chuyển thân hàm từ `AppState` cũ sang (`open/openAsync/newWhiteboard/importAsNotebook/closeEditor/runLibraryTask`). Quan sát `willCloseNotification` giờ nằm trong `WindowState`, chỉ phản ứng khi `note.object === window` (gọi `editor?.flushAll()`, rồi `registry.releaseAll(by: id)`, `app.unregister(self)`). `willTerminate` nằm trong `AppModel`: `endAllTextEditing()` + `saveNow(sync: true)` cho mọi `registry.openEditors`.
- [ ] **Step 2: Nối vào cảnh.** `WindowGroup` tạo một view gốc `WindowRoot` giữ `@StateObject var state: WindowState` (khởi tạo bằng `AppModel` từ môi trường), `.environmentObject(state)`, `.environmentObject(model)`, `.environmentObject(model.library)`, `.focusedSceneObject(state)`. Công cụ DEBUG chỉ chạy ở cửa sổ đầu tiên (`model.isFirstWindowClaimed`).
- [ ] **Step 3: Lệnh menu.** `InkNoteCommands` dùng `@FocusedObject var window: WindowState?`; mọi chỗ `state.editor` → `window?.editor`; các lệnh cần sổ `.disabled(window?.editor == nil || window?.isBusy ?? true)`. Tạm thời ⌘N/⌥⌘N/nhập khi `window == nil` thì không làm gì (Task 4 bổ sung).
- [ ] **Step 4: Build + toàn bộ test.** Run: `swift build --build-tests > $SCRATCH/build.log 2>&1; grep -E "error:" $SCRATCH/build.log; swift test --skip-build > $SCRATCH/test.log 2>&1; grep -E "Executed .* tests" $SCRATCH/test.log | tail -1` — Expected: không lỗi build; `with 0 failures`.
- [ ] **Step 5: Kiểm tra tay.** Mở sổ A ở tab 1, ⌘T, mở sổ B ở tab 2: hai tab hiện hai sổ khác nhau. Chọn tab thư viện → menu Trang/Xuất/Thu phóng bị tắt. Trong tab 2 bấm mở A → tab 1 được đưa lên, không có editor thứ hai. ⌘E ở tab 2 xuất đúng sổ B. Chạy `INKNOTE_SNAPSHOT_DIR=<tạm>` → ảnh chụp như trước.
- [ ] **Step 6: Commit**
```bash
git add Sources/InkNote
git commit -m "feat(window): per-window state; menu commands follow the focused window"
```

### Task 4: Tab mới, cửa sổ mới, mở sổ trong tab/cửa sổ mới

**Files:**
- Modify: `Sources/InkNote/App/AppModel.swift`, `Sources/InkNote/App/InkNoteApp.swift`, `Sources/InkNote/App/WindowState.swift`
- Modify: `Sources/InkNote/Library/NotebookCard.swift` (`CardActions` + menu chuột phải + ⌘-bấm + dấu "Đang mở")
- Modify: `Sources/InkNote/Views/LibraryView.swift` (`actions(for:)`)

**Interfaces:**
- Consumes: `AppModel`, `WindowState` (Task 3); cơ chế mở tab đã ghi ở Task 1.
- Produces:
  - `enum WindowPlacement { case tab, window }`
  - `AppModel.openNewWindow(_ placement: WindowPlacement, notebook: UUID? = nil)` — sổ đang mở ở nơi khác → chỉ `focus`; ngược lại mở cửa sổ mới (thư viện), `.tab` gắn vào nhóm tab của cửa sổ đang chọn (`addTabbedWindow(_:ordered: .above)`), `.window` là cửa sổ độc lập; có `notebook` thì cửa sổ mới tự `open` sổ đó. Truyền yêu cầu sang cửa sổ mới qua hàng đợi `pendingRequests` trong `AppModel` mà `WindowState` mới lấy ra khi gắn vào cửa sổ.
  - `CardActions` thêm `openInNewTab: () -> Void`, `openInNewWindow: () -> Void`, `isOpenElsewhere: Bool`.

- [ ] **Step 1: Lệnh menu.** Trong `CommandGroup(replacing: .newItem)` thêm "Tab mới" ⌘T → `openNewWindow(.tab)`; "Cửa sổ mới" ⌃⌘N → `openNewWindow(.window)`; cả hai luôn bật. Bỏ nút tạm của Task 1. "Sổ tay mới…", "Bảng trắng mới", "Nhập PDF / Word / tài liệu…": nếu `window == nil` → mở cửa sổ mới rồi chạy lệnh trong đó; nếu `window?.editor != nil` → mở tab mới rồi chạy lệnh trong tab mới; ngược lại chạy trong cửa sổ hiện tại. Bỏ `state.closeEditor` ở "Sổ tay mới…".
- [ ] **Step 2: Thẻ thư viện.** Menu chuột phải thêm "Mở trong tab mới", "Mở trong cửa sổ mới"; ⌘-bấm thẻ = mở trong tab mới; thẻ có `isOpenElsewhere` hiện nhãn nhỏ "Đang mở" (theo `Theme`, cạnh dòng phụ). Bấm thường vẫn `state.open` (tự đưa lên nếu đang mở nơi khác — Task 3).
- [ ] **Step 3: Build + test.** Như Task 3 bước 4.
- [ ] **Step 4: Kiểm tra tay.** ⌘T, ⌃⌘N mở thư viện đúng kiểu; "Mở trong tab mới" vào cùng nhóm tab; "Mở trong cửa sổ mới" ra cửa sổ riêng; ⌘N khi đang trong sổ → sheet sổ mới hiện ở tab mới, sổ cũ vẫn mở; đóng hết cửa sổ bằng nút vàng (thu nhỏ) rồi ⌘N → app mở cửa sổ mới.
- [ ] **Step 5: Commit**
```bash
git add Sources/InkNote
git commit -m "feat(window): new tab/window and open notebook in tab or window"
```

### Task 5: Quy tắc thư viện khi sổ đang mở ở nơi khác

**Files:**
- Modify: `Sources/InkNote/Views/LibraryView.swift` (`actions(for:)`, đổi tên/xoá/nhân bản)
- Modify: `Sources/InkNote/Library/NotebookCard.swift` (vô hiệu mục menu + gợi ý)

**Interfaces:**
- Consumes: `OpenNotebookRegistry.isOpen`, `flushIfOpen` (Task 2); `CardActions.isOpenElsewhere` (Task 4); `AppModel.runLibraryTask`.

- [ ] **Step 1:** Khi `registry.isOpen(nb.id)`: mục "Đổi tên" và "Xoá" bị tắt, có `.help("Đang mở — đóng sổ trước")`. "Nhân bản": gọi `registry.flushIfOpen(nb.id)` trước `library.duplicate`; flush trả `false` → `errorMessage` "Không lưu được “<tên>” nên chưa nhân bản." và không nhân bản.
- [ ] **Step 2:** `libraryBusyMessage` khác nil → tắt tạo mới/nhập/đổi tên/nhân bản/xoá ở mọi cửa sổ; mở sổ (bấm, tab mới, cửa sổ mới) vẫn bật.
- [ ] **Step 3: Build + test.** Như Task 3 bước 4.
- [ ] **Step 4: Kiểm tra tay.** Sổ A mở ở tab 1; ở tab 2 (thư viện): đổi tên/xoá A bị tắt; vẽ một nét trong A rồi ngay lập tức nhân bản A từ tab 2 → bản sao có nét đó.
- [ ] **Step 5: Commit**
```bash
git add Sources/InkNote
git commit -m "feat(library): protect notebooks open in another tab"
```

### Task 6: Lưu khi đóng tab/cửa sổ và khi thoát app

**Files:**
- Create: `Sources/InkNote/App/WindowCloseGuard.swift`
- Modify: `Sources/InkNote/App/WindowState.swift`, `Sources/InkNote/App/AppModel.swift`, `Sources/InkNote/App/InkNoteApp.swift` (`AppDelegate`)

**Interfaces:**
- Consumes: `WindowState`, `AppModel`, `OpenNotebookRegistry.openEditors`.
- Produces:
  - `final class WindowCloseGuard: NSObject, NSWindowDelegate` — proxy: giữ delegate gốc của SwiftUI, chuyển tiếp mọi selector (`responds(to:)` + `forwardingTarget(for:)`), tự xử lý `windowShouldClose(_:)`. Gắn một lần trong `WindowConfigurator` (không gắn lại nếu delegate đã là guard).
  - `WindowState.prepareToClose() -> Bool` — `editor?.flushAll()`; `true` nếu không có sổ hoặc lưu được.
  - `AppModel.prepareToTerminate() -> NSApplication.TerminateReply` — flush mọi editor; có sổ lỗi → `focus` cửa sổ đó, hiện lỗi, trả `.terminateCancel`; ngược lại `.terminateNow`.

- [ ] **Step 1: Đóng tab/cửa sổ.** `windowShouldClose`: `prepareToClose()` đúng → cho đóng (rồi `releaseAll`, `unregister` như Task 3). Sai → không đóng, hiện `NSAlert` (sheet trên cửa sổ đó) "Không lưu được “<tên>”…" với nút "Thử lại", "Đóng không lưu", "Huỷ". "Đóng không lưu" → `editor.close()` bỏ qua kết quả, release, rồi `window.close()`.
- [ ] **Step 2: Thoát app.** `AppDelegate.applicationShouldTerminate(_:)` gọi `model.prepareToTerminate()` (AppDelegate nhận `AppModel` khi `InkNoteApp` khởi tạo). Alert lỗi có "Thử lại", "Thoát không lưu", "Huỷ". Xoá phần lưu trong `willTerminate` nếu đã trùng lặp (giữ một chỗ).
- [ ] **Step 3: Build + test.** Như Task 3 bước 4.
- [ ] **Step 4: Kiểm tra tay.**
  - Mở 3 sổ (2 tab + 1 cửa sổ), vẽ mỗi sổ một nét, ⌘Q ngay → mở lại app, cả 3 sổ có nét mới.
  - Đang gõ dở trong hộp chữ, ⌘W tab đó → mở lại sổ, chữ có đủ.
  - Làm thư mục một sổ không ghi được (`chmod a-w <thư mục sổ>`), vẽ một nét, ⌘W → tab không đóng, có alert; "Đóng không lưu" đóng được. Trả quyền lại (`chmod u+w`).
  - Kéo tab ra thành cửa sổ, gộp lại (Window ▸ Merge All Windows) → sổ vẫn đúng chỗ, giao diện thanh tab đúng như Task 1.
- [ ] **Step 5: Commit**
```bash
git add Sources/InkNote
git commit -m "feat(window): save on tab/window close and on quit, keep open on failure"
```
