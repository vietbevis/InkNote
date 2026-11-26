# Custom tabs and multiple windows — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every window gets its own custom-drawn, always-visible tab bar. Each tab holds the library or one notebook/whiteboard. Tabs drag like Chrome: reorder, tear out into a new window, merge into another window. Menus and shortcuts act on the front window's selected tab, and nothing is lost on close or quit.

**Architecture:**
- Pure logic lives in `InkNoteCore/Tabs/` and is unit-tested: the tab-strip model, the tab-bar geometry, `OpenNotebookRegistry` and the drag state machine. The editor also learns to remember the notebook view position.
- The app drops `WindowGroup`. A `WindowManager` creates `NSWindow`s, each owned by an `InkWindowController` that holds the window's `TabStrip` and its `TabModel`s, with SwiftUI content inside an `NSHostingView`. Menus stay SwiftUI `Commands`, attached to an empty `Settings` scene.
- Only the selected tab has a view. A `TabDragController` tracks the mouse with a local event monitor and drives `TabDragMachine`.

**Tech Stack:** Swift 5.9, SwiftPM, macOS 14, SwiftUI + AppKit (`NSWindow`, `NSHostingView`, `NSEvent` local monitors), Combine, XCTest. No dependencies.

**Spec:** docs/superpowers/specs/2026-11-26-custom-tabs-design.md (Vietnamese; the source of truth, including "Các điểm đã chốt sau bước đọc thử").

## Global Constraints

- macOS 14, Swift 5.9, SwiftPM, no dependencies. `ObservableObject`/`@Published` like the rest of the code; never `@Observable`.
- UI strings are Vietnamese. Strings the spec fixes are verbatim: "Đóng tab", "Đóng các tab khác", "Đóng các tab bên phải", "Chuyển sang cửa sổ mới", "Mở trong tab mới", "Mở trong cửa sổ mới", "Đang mở", "Đang mở — đóng sổ trước", "Đóng không lưu", "Thư viện" (library tab label), "InkNote" (window title of a library tab).
- Spec values: tab bar 36 pt, full window width, always visible (even with 1 tab); tab width equal shares in 120–220 pt, below 120 pt scroll + ⌄ menu; selected tab top corners ~8 pt; drag starts past 4 pt; tear-out past 24 pt vertically outside the bar; full screen: tabs start 12 pt from the left; windows min 980×640, `tabbingMode = .disallowed`, new windows cascade; launch = one window, one library tab.
- Theme tokens only (new ones go in `Theme.swift`); light and dark both checked; Reduce Motion = no sliding, only position changes.
- Invariants: one notebook in at most one tab (`OpenNotebookRegistry`); commands target `WindowManager.activeTab` (front window's selected tab); moving a tab between windows never closes or reopens its `NotebookEditor`; `close()` after a failed save only when the user chose "Đóng không lưu".
- Busy: editor busy is per tab (disables its notebook commands, its close, and moving it to another window; reorder still allowed). Closing the window (red button, ⇧⌘W, ⌘W on the last tab) and quitting are refused while any tab of that window / of the app is busy: select that tab, `NSSound.beep()`, show "Đang nhập/xuất tài liệu, đợi xong rồi đóng." (quit → `.terminateCancel`). An import/export is never killed mid-write. Library busy is global (disables create, import, rename, duplicate, delete everywhere; opening still works).
- Out of scope (spec "Không làm"): restoring tabs/windows or frames, tab limits, pinning/grouping, dragging to other apps, the native tab bar. `window.isRestorable = false`.
- Process:
  - `S=/private/tmp/claude-501/-Volumes-Data-Documents-InkNote/89ced170-ceaa-4f91-90b2-08ca8e53ba95/scratchpad` holds all logs.
  - **BUILD** = `swift build --build-tests > $S/build.log 2>&1; tail -5 $S/build.log`. Pass: ends with `Build complete!`.
  - **TEST X** = `swift test --skip-build --filter X > $S/test.log 2>&1; tail -15 $S/test.log`. Pass: `Executed N tests, with 0 failures`. Per cluster only; the full suite runs once, in Task 16.
  - **SNAP [VARS]** = `[ -d $S/samplelib ] || .build/debug/InkNote --generate-samples $S/samplelib > $S/samples.log 2>&1; rm -rf $S/snap; env INKNOTE_LIBRARY_ROOT=$S/samplelib INKNOTE_SNAPSHOT_DIR=$S/snap VARS .build/debug/InkNote > $S/snap.log 2>&1; ls $S/snap; grep -E '^(TABS|MENU|PROBE|DRAG|TERM|SWITCH)' $S/snap.log | tail -40`, then Read only the PNGs the step names. Scene log lines use `print(...)` + `fflush(stdout)` (not `NSLog`, whose prefix breaks the grep).
  - UI-only tasks verify with BUILD + SNAP. Never run two builds, or a build and SNAP, at once.
  - Red step: a compile error counts for a brand-new type; a change to existing behavior needs a failing assertion.
  - One commit per task, conventional style (`feat(window): …`), no attribution lines, explicit paths, never `.codegraph/`.

## Review Focus

1. **The notebook load races a close.** The tab closes, or the same notebook is opened again, while `NotebookEditor.open` is still decoding. Expected: no stale registry entry, the late editor is closed, and the second open reveals the first owner. Tests in Task 4: `testSecondOpenDuringLoadReportsOwnerAndSkipsLoad`, `testReleaseAllDuringLoadAbandonsAndFreesNotebook`.
2. **A failed save on close or back-to-library.** Today `close()` sets `isClosed` even when the write fails. A tab that keeps a closed editor would silently drop edits. Expected: the editor stays open and editable until the user picks "Đóng không lưu". Test in Task 4: `testCloseIfSavedKeepsEditorOpenWhenSaveFails`.
3. **Degenerate bar geometry.** Covers 0 tabs, a bar narrower than one tab, a drag x before the first tab or past the last, and a scrolled bar. Expected: finite widths and clamped indices and offsets. Tests in Task 3: `testZeroSlotsAndTinyWidthAreSafe`, `testInsertionIndexStartMiddleEnd`, `testInsertionIndexWithScroll`.
4. **Edge selection rules.** Closing the first or last tab, closing an unselected tab, ⌃5 with 3 tabs, ⌃Tab with one tab. Expected: right-then-left neighbor, selection unchanged, no-op, and the same tab. Tests in Task 2: `testRemoveLastSelectedSelectsLeft`, `testRemoveUnselectedKeepsSelection`, `testShortcutIndices`, `testNeighborWraps`.
5. **Drags that come back or get cancelled.** A torn-out tab dropped back on its own source bar, Esc while over a foreign bar, and a busy tab leaving the bar. Expected: merge back into the source, gap closed and drag cancelled, and the tab never leaves the window. Tests in Task 14: `testFloatingTabCanMergeBackIntoSource`, `testEscapeOverForeignBarLeavesThenCancels`, `testBusyTabOutsideBarKeepsReordering`.

## File map

- Core: new `Sources/InkNoteCore/Tabs/{TabStrip,TabBarGeometry,OpenNotebookRegistry,TabDragMachine}.swift`; changes in `Editor/{ViewportState,NotebookEditor}.swift`, `Storage/LibraryStore.swift`. Tests: one new class per Core file, plus `NotebookViewPositionTests`.
- App: new `Sources/InkNote/Windows/{WindowManager,InkWindowController,TabModel,WindowRootView,TabDragController}.swift`, `Sources/InkNote/Tabs/{TabBarView,TabItemView,TabMouseView,TabShapes}.swift`, `App/MenuProbe.swift` (DEBUG). `AppState` and `RootView` are deleted; the other touched files are named in each task.

---

## Stage 0 — remove native macOS tabs

### Task 1: Remove the native-tab code

Commits `4d9ca4b` and `23d6408` added this code. The rebase on `main` is already done.

**Files:**
- Modify: `Sources/InkNote/Theme/WindowChrome.swift`. Delete `TabBarInsetKey`/`EnvironmentValues.tabBarInset` and `enum WindowTabs`. In `WindowConfigurator`, delete `onTabBarInsetChange`, the tab-group KVO and inset refresh, and the `WindowTabs.adoptIfRequested` call; replace `tabbingIdentifier`/`.automatic` with `window.tabbingMode = .disallowed`. In `TrafficLights`, delete `isTabBarVisible`, `tabBarInset(in:)`, the system-row capture (only the native bar used it), `layoutWithTabBar` and `pinTabBarRow`; `layout(in:)` becomes "full screen → return; else `layoutTopBar`".
- Modify: `Sources/InkNote/Views/LibraryView.swift:8-9,20-21,29` (drop the `tabBarInset` state, environment and padding; `WindowConfigurator()`), `Sources/InkNote/Editor/EditorTopBar.swift:13,45` (leading padding back to `isFullScreen ? 12 : Theme.Chrome.trafficLightInset`), `Sources/InkNote/App/InkNoteApp.swift:187-189` (drop the temporary "Tab mới" button).

**Interfaces:**
- Consumes: nothing.
- Produces: `WindowDragArea`, `WindowConfigurator()` (no parameters), `TrafficLights.layout(in:)`/`layoutSoon(in:)` (centers the buttons in `Theme.Chrome.topBarHeight` for now), and `WindowTitle` keep their current signatures.

- [ ] **Step 1: Delete the code listed above.** Then `grep -rn -E "tabBarInset|WindowTabs|tabGroup|isTabBarVisible|tabbingIdentifier" Sources` must print nothing.
- [ ] **Step 2: BUILD.** Expected: `Build complete!`.
- [ ] **Step 3: SNAP** (no extra vars). Expected: `library.png`, `notebook.png`, `whiteboard.png` and `library-after.png` exist. Read `library.png` and `notebook.png`: the traffic lights are centered in the 48 pt top bar and there is no system tab bar.
- [ ] **Step 4: Commit** `refactor(window): drop native macOS tab bar support`.

---

## Stage 1 — Core models and tests

### Task 2: `TabStrip` model

**Files:**
- Create: `Sources/InkNoteCore/Tabs/TabStrip.swift`
- Test: `Tests/InkNoteCoreTests/TabStripTests.swift`

**Interfaces:**
- Produces (all `public`):
```swift
public struct TabStrip: Equatable, Sendable {
    public private(set) var ids: [UUID]
    public private(set) var selected: UUID?          // nil only when empty
    public init(ids: [UUID] = [], selected: UUID? = nil)   // nil + non-empty → first
    public var count: Int { get }
    public var isEmpty: Bool { get }
    public var selectedIndex: Int? { get }
    public func index(of id: UUID) -> Int?
    public mutating func insert(_ id: UUID, at index: Int, select: Bool = true)  // index clamped to 0...count
    public mutating func insertAfterSelected(_ id: UUID, select: Bool = true)    // selectedIndex+1, or end
    @discardableResult public mutating func remove(_ id: UUID) -> Int?          // old index; nil if unknown
    public mutating func move(_ id: UUID, to index: Int)                         // final index, clamped
    public mutating func select(_ id: UUID)                                      // unknown id: no-op
    public func neighbor(of id: UUID, offset: Int) -> UUID?                      // wraps around
    public func id(forShortcut n: Int) -> UUID?                                  // 1…8 → n-th, 9 → last, else nil
    public func ids(rightOf id: UUID) -> [UUID]
    public func ids(otherThan id: UUID) -> [UUID]
}
```
Selection rule: removing the selected tab selects the tab that was to its right; if there is none, the tab to its left; if the strip is now empty, `nil`. Removing an unselected tab leaves the selection alone.

- [ ] **Step 1: Write the failing tests** (`final class TabStripTests: XCTestCase`, ids `a b c d = UUID()`):
```swift
func testInsertAfterSelectedPlacesRightOfSelection()   // [a,b,c] sel b; insertAfterSelected(d) → ids [a,b,d,c], selected d
func testInsertClampsIndex()                           // insert(d, at: 99) → last; insert(d2, at: -3) → first
func testRemoveSelectedSelectsRightNeighbor()          // [a,b,c] sel b; remove(b) == 1; selected == c
func testRemoveLastSelectedSelectsLeft()               // sel c; remove(c); selected == b
func testRemoveOnlyTabLeavesEmpty()                    // [a]; remove(a); isEmpty, selected == nil
func testRemoveUnselectedKeepsSelection()              // sel b; remove(a); selected == b
func testMoveToFinalIndex()                            // move(a, to: 2) → [b,c,a]; move(c, to: 0) → [c,b,a]; selection unchanged
func testNeighborWraps()                               // neighbor(of: c, offset: 1) == a; (a, -1) == c; [a] → (a, 1) == a
func testShortcutIndices()                             // [a,b,c]: 1→a, 3→c, 5→nil, 9→c, 0→nil
func testTransferBetweenStrips()                       // A=[a,b] sel a, B=[c]; A.remove(a); B.insert(a, at: 1)
                                                       // → A.selected == b, B.ids == [c,a], B.selected == a
func testRightOfAndOthers()                            // ids(rightOf: b) == [c]; ids(otherThan: b) == [a,c]
```
- [ ] **Step 2: BUILD.** Expected: fails with `cannot find 'TabStrip' in scope`.
- [ ] **Step 3: Implement `TabStrip`** with the interface and selection rule above.
- [ ] **Step 4: BUILD, then TEST TabStripTests.** Expected: `Executed 11 tests, with 0 failures`.
- [ ] **Step 5: Commit** `feat(tabs): tab strip model`.

### Task 3: `TabBarGeometry`

**Files:**
- Create: `Sources/InkNoteCore/Tabs/TabBarGeometry.swift`
- Test: `Tests/InkNoteCoreTests/TabBarGeometryTests.swift`

**Interfaces:**
- Produces:
```swift
public struct TabBarGeometry: Equatable, Sendable {
    public static let height: CGFloat = 36
    public static let tabTopInset: CGFloat = 6          // tabs sit 6 pt below the top; the selected tab shape is 30 pt high
    public static let minTabWidth: CGFloat = 120, maxTabWidth: CGFloat = 220
    public static let plusButtonWidth: CGFloat = 32, overflowButtonWidth: CGFloat = 32, trailingPadding: CGFloat = 8
    public static let fullScreenLeadingInset: CGFloat = 12
    public static let dragStartDistance: CGFloat = 4, detachDistance: CGFloat = 24
    public let slots: Int, leadingInset: CGFloat
    public let tabWidth: CGFloat, overflows: Bool
    public let viewportWidth: CGFloat     // visible width for tabs + ＋ (⌄ excluded)
    public let contentWidth: CGFloat      // slots * tabWidth + plusButtonWidth
    public init(barWidth: CGFloat, leadingInset: CGFloat, slots: Int)
    public static func leadingInset(isFullScreen: Bool, trafficLightInset: CGFloat) -> CGFloat
    public func slotX(_ index: Int) -> CGFloat                       // index * tabWidth, viewport coordinates before scrolling
    public func insertionIndex(centerX: CGFloat, scrollOffset: CGFloat) -> Int
    public func clampedOffset(_ offset: CGFloat) -> CGFloat          // 0...max(0, contentWidth - viewportWidth)
    public func revealOffset(for index: Int, current: CGFloat) -> CGFloat
    public static func isOutsideBar(cursorY: CGFloat, barMinY: CGFloat, barMaxY: CGFloat) -> Bool
    public static func floatingWindowOrigin(cursor: CGPoint, grabInTab: CGPoint, tabMinXInWindow: CGFloat,
                                            windowSize: CGSize) -> CGPoint
    public static func displaySlot(index: Int, dragged: Int, target: Int) -> Int
    public static func gapSlot(index: Int, gap: Int?) -> Int
}
```
The tests do not fully pin down these algorithms, so here they are:
```text
avail = max(0, barWidth - leadingInset - trailingPadding)
fit   = slots == 0 ? maxTabWidth : (avail - plusButtonWidth) / slots
overflows = slots > 0 && fit < minTabWidth
tabWidth  = overflows ? minTabWidth : min(fit, maxTabWidth)
viewportWidth = max(0, overflows ? avail - overflowButtonWidth : avail)
insertionIndex = slots == 0 ? 0 : clamp(floor((centerX + scrollOffset) / tabWidth), 0, slots - 1)
revealOffset: x = slotX(i); x < current → x; x + tabWidth > current + viewportWidth → x + tabWidth - viewportWidth;
              otherwise current; result passed through clampedOffset
isOutsideBar = cursorY < barMinY - detachDistance || cursorY > barMaxY + detachDistance   // screen coords, y up
floatingWindowOrigin = (cursor.x - tabMinXInWindow - grabInTab.x, cursor.y + grabInTab.y - windowSize.height)
                       // grabInTab.y is measured down from the window top
displaySlot (dragged tab d heading for target t; i != d):
    d < t && d < i && i <= t → i - 1;   t < d && t <= i && i < d → i + 1;   else i
gapSlot = gap != nil && index >= gap! ? index + 1 : index
```
A foreign bar that shows a gap computes its geometry with `slots = tabCount + 1`. The source bar during a reorder uses `slots = tabCount`.

- [ ] **Step 1: Write the failing tests** (`TabBarGeometryTests`; `g(w, n) = TabBarGeometry(barWidth: w, leadingInset: 78, slots: n)`):
```swift
func testThreeTabsAt1280UseMaxWidth()        // g(1280,3): tabWidth 220, overflows false
func testEightTabsAt1280ShareEvenly()        // g(1280,8).tabWidth == 145.25 (accuracy 0.001)
func testTenTabsAt1280Overflow()             // overflows, tabWidth 120, viewportWidth 1162, contentWidth 1232
func testMinimumWindowWidth()                // g(980,7): !overflows (≈123.14); g(980,8): overflows
func testFullScreenInset()                   // leadingInset(isFullScreen: true, trafficLightInset: 78) == 12; false → 78
func testZeroSlotsAndTinyWidthAreSafe()      // g(1280,0): tabWidth 220, insertionIndex(…) == 0;
                                             // g(50,1): overflows, viewportWidth == 0, contentWidth == 152, clampedOffset(500) == 152, all finite
func testInsertionIndexStartMiddleEnd()      // g(1280,3), offset 0: centerX -40→0, 10→0, 330→1, 659→2, 5000→2
func testInsertionIndexWithScroll()          // g(1280,10): (10, offset 70)→0, (100, 70)→1
func testRevealAndClampOffset()              // g(1280,10): revealOffset(for: 9, current: 0) == 38; (for: 0, current: 70) == 0;
                                             // clampedOffset(500) == 70; clampedOffset(-5) == 0
func testDetachThreshold()                   // bar 700...736: y 676 → false, 675 → true, 761 → true, 718 → false
func testFloatingWindowOrigin()              // cursor (500,700), grab (30,18), tabMinX 78, size 1200×800 → (392, -82)
func testDisplaySlotDuringDrag()             // dragged 1 → target 3: i 0→0, 2→1, 3→2; dragged 2 → target 0: i 0→1, 1→2, 3→3
func testGapSlot()                           // gapSlot(0, gap: 1) == 0; (1, gap: 1) == 2; (3, nil) == 3
```
- [ ] **Step 2: BUILD.** Expected: fails, `TabBarGeometry` is missing.
- [ ] **Step 3: Implement `TabBarGeometry`** exactly as written above.
- [ ] **Step 4: BUILD, then TEST TabBarGeometryTests.** Expected: 13 tests, 0 failures.
- [ ] **Step 5: Commit** `feat(tabs): tab bar geometry`.

### Task 4: `OpenNotebookRegistry`, safe close, save event, duplicating an open notebook

**Files:**
- Create: `Sources/InkNoteCore/Tabs/OpenNotebookRegistry.swift`
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift`. Add `closeIfSaved()` next to `close()` (around line 998). Add `didSave` and emit it from `didSave(_:)` (around line 1055) when the generation matches.
- Modify: `Sources/InkNoteCore/Storage/LibraryStore.swift:136-145` (`duplicate`).
- Test: `Tests/InkNoteCoreTests/OpenNotebookRegistryTests.swift` (`@MainActor`; library from `LibraryStore(root: tempDir("lib"), moveToTrash: false)`).

**Interfaces:**
- Produces:
```swift
@MainActor public final class OpenNotebookRegistry: ObservableObject {
    @Published public private(set) var owners: [UUID: UUID]   // notebook id → tab id
    public init()
    public enum Claim: Equatable { case claimed, alreadyOpen(tab: UUID) }
    public func claim(_ notebook: UUID, for tab: UUID) -> Claim      // same tab claiming again → .claimed
    public func release(_ notebook: UUID, from tab: UUID)            // no-op unless the owner is `tab`
    public func releaseAll(tab: UUID)
    public func owner(of notebook: UUID) -> UUID?
    public enum OpenOutcome<Value> { case opened(Value), alreadyOpen(tab: UUID), failed(Error), abandoned(Value) }
    /// Claims synchronously before awaiting `load`. A load error releases the claim. If the claim was released
    /// during the load, the outcome is `.abandoned` and the caller closes what it loaded.
    public func open<Value>(_ notebook: UUID, in tab: UUID,
                            load: () async throws -> Value) async -> OpenOutcome<Value>
}
// NotebookEditor
public let didSave: PassthroughSubject<Void, Never>   // sent after a successful write of the current generation
/// `flushAll()`. Only if that succeeded, `close()`. On failure the editor stays open (isClosed == false).
@discardableResult public func closeIfSaved() -> Bool
// LibraryStore
/// When `editor` (same id) is given, `flushAll()` it first. A failed flush returns false and copies nothing.
@discardableResult public func duplicate(_ id: UUID, flushing editor: NotebookEditor? = nil) async -> Bool
```
Moving a tab to another window never touches the registry, because the owner is the tab id and the tab id never changes.

- [ ] **Step 1: Write the failing tests.** Suspend `load` with a `CheckedContinuation` gate stored in the test:
```swift
func testClaimThenSecondClaimReportsOwner()             // claim(n, tabA) == .claimed; claim(n, tabB) == .alreadyOpen(tab: tabA)
func testSecondOpenDuringLoadReportsOwnerAndSkipsLoad() // open(n, in: A) suspended in load; open(n, in: B) → .alreadyOpen(A);
                                                        // B's load closure never ran (counter == 0)
func testFailedLoadReleases()                           // load throws → .failed; owner(of: n) == nil
func testReleaseAllDuringLoadAbandonsAndFreesNotebook() // A suspended; releaseAll(tab: A); resume → .abandoned; owner == nil
func testReleaseByOtherTabIsNoOp()                      // claim(n, A); release(n, from: B); owner == A; release(n, from: A) → nil
func testCloseIfSavedKeepsEditorOpenWhenSaveFails()     // editor + stroke; chmod folder 0o500 → closeIfSaved() == false,
                                                        // isClosed == false, isDirty == true; chmod 0o700 → true, isClosed
func testDidSaveFiresOnSuccessfulSave()                 // sink count; addStroke; saveNow(sync: true) → count == 1
func testDuplicateOfOpenNotebookIncludesUnsavedStroke() // addStroke (unsaved); duplicate(id, flushing: e) == true;
                                                        // the other notebook in lib.notebooks loads with 1 stroke on page 0
func testDuplicateRefusesWhenFlushFails()               // chmod 0o500; duplicate(…, flushing: e) == false; notebooks.count unchanged
```
Use `Fixtures.line(from: 0, to: 100, y: 50)` with `editor.addStroke(_:to:)`. Restore permissions in `addTeardownBlock`, as `EditorTests` does.
- [ ] **Step 2: BUILD.** Expected: fails, `OpenNotebookRegistry`/`closeIfSaved`/`didSave` are missing.
- [ ] **Step 3: Implement the registry, `closeIfSaved`, `didSave` and `duplicate(_:flushing:)`.** The existing caller `await library.duplicate(nb.id)` still compiles because the result is `@discardableResult`.
- [ ] **Step 4: BUILD, then TEST OpenNotebookRegistryTests.** Expected: 9 tests, 0 failures. Then TEST LibraryStoreTests, because `duplicate` changed. Expected: 0 failures.
- [ ] **Step 5: Commit** `feat(tabs): open-notebook registry, safe close and duplicate of open notebooks`.

### Task 5: The notebook remembers its view position

**Files:**
- Modify: `Sources/InkNoteCore/Editor/ViewportState.swift` (add the struct)
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift:193` (next to `viewportCenter`)
- Modify: `Sources/InkNote/Canvas/NotebookCanvas.swift`. `CanvasCoordinator.detach()` saves the position. In `layoutPages`, the `!didInitialFit` branch (lines 232-239) restores it.
- Test: `Tests/InkNoteCoreTests/NotebookViewPositionTests.swift`

**Interfaces:**
- Produces:
```swift
public struct NotebookViewPosition: Equatable, Sendable {
    public var pageIndex: Int, offsetInPage: CGFloat, originX: CGFloat, magnification: CGFloat
    public init(pageIndex: Int, offsetInPage: CGFloat, originX: CGFloat, magnification: CGFloat)
    /// pageIndex = layout.pageIndex(atY: origin.y); offsetInPage = origin.y - frames[pageIndex].minY (may be negative in a gap)
    public init(layout: PageLayout, visibleOrigin: CGPoint, magnification: CGFloat)
    /// pageIndex clamped to the existing frames; empty layout → .zero
    public func visibleOrigin(in layout: PageLayout) -> CGPoint
}
// NotebookEditor
public var viewPosition: NotebookViewPosition?    // not @Published
```
- Canvas behavior:
  - `detach()`: if the layout is not empty and the initial fit has happened, set `editor.viewPosition` from `sv.contentView.bounds.origin` and `sv.magnification`. Do this before the existing teardown.
  - Initial layout: if `editor.viewPosition` is set, restore it: `sv.magnification = pos.magnification`, `magnificationChanged()`, then scroll the clip view to `constrainBoundsRect` of `visibleOrigin(in: layout)`, `reflectScrolledClipView`, `updateVisibleViews()`. Otherwise keep `fitWidth()` + `scroll(toPage: 0)`.
  - Restore as soon as the clip view's frame width is > 50: observe `frameDidChangeNotification` on `sv.contentView` once. Keep the existing 80 ms Task as the fallback, so the view never shows page 1 before jumping.

- [ ] **Step 1: Write the failing tests** (`layout = PageLayout(sizes: Array(repeating: CGSize(width: 595, height: 842), count: 10))`):
```swift
func testRoundTripMidPage()          // origin (12, frames[4].minY + 300), mag 1.5 → pageIndex 4, offsetInPage 300,
                                     // visibleOrigin(in: layout) == origin
func testRoundTripInGap()            // origin.y = frames[5].minY - 10 → visibleOrigin(in: layout) == origin
func testClampsWhenPagesShrink()     // pos.pageIndex 9 → layout of 3 pages: y == frames[2].minY + offsetInPage
func testEmptyLayoutGivesZero()      // PageLayout(sizes: []) → .zero
```
- [ ] **Step 2: BUILD.** Expected: fails, `NotebookViewPosition` is missing.
- [ ] **Step 3: Implement the struct, the editor property and the canvas save/restore.**
- [ ] **Step 4: BUILD, then TEST NotebookViewPositionTests.** Expected: 4 tests, 0 failures.
- [ ] **Step 5: Commit** `feat(editor): remember notebook scroll position and zoom across view rebuilds`.

---

## Stage 2 — window manager, custom tab bar in one window, per-tab commands

### Task 6: App shell — `WindowManager`, `InkWindowController`, `TabModel`, menus on a `Settings` scene

**Files:**
- Create: `Sources/InkNote/Windows/TabModel.swift`, `InkWindowController.swift` (it also holds `final class InkWindow: NSWindow`), `WindowManager.swift`, `WindowRootView.swift`
- Create: `Sources/InkNote/App/MenuProbe.swift` (`#if DEBUG`)
- Modify: `Sources/InkNote/App/InkNoteApp.swift`. Delete `AppState`. `AppDelegate` becomes `@MainActor`. Replace the `WindowGroup`. `InkNoteCommands` reads from the manager.
- Modify: `Sources/InkNote/Views/LibraryView.swift`. Delete `RootView`; its sheet and alert move into `TabContentView`. `LibraryView` takes `@ObservedObject var tab: TabModel`. `section`, `query` and `sort` become bindings into the tab (`$tab.librarySection`, `$tab.libraryQuery`, `$tab.librarySort`). Keep `debouncedQuery`, `renaming` and `pendingDelete` as `@State`.
- Modify: `Sources/InkNote/App/{SnapshotDriver,ScrollBench,BoardPanBench}.swift`. The new signature is `runIfRequested(manager: WindowManager)`. They work on `manager.windows.first`: its `window` and its `selectedTab` (`tab.editor`, `manager.open(_:in:)`, `manager.backToLibrary(_:)`, `tab.showNewNotebookSheet`).

**Interfaces:**
- Consumes: `TabStrip` (Task 2), `OpenNotebookRegistry`, `closeIfSaved()` and `didSave` (Task 4).
- Produces:
```swift
@MainActor final class TabModel: ObservableObject, Identifiable {
    enum Content { case library, opening(UUID), editor(NotebookEditor) }
    enum Kind { case library, notebook, whiteboard; var symbol: String }  // "square.grid.2x2" / "book.closed" / "scribble.variable"
    enum PendingClose { case backToLibrary, closeTab, closeWindow, quit }
    let id: UUID
    @Published private(set) var content: Content
    @Published private(set) var title: String     // "Thư viện" | notebook title | "Không tên"
    @Published private(set) var kind: Kind
    @Published private(set) var isBusy: Bool       // mirrors editor.$busyMessage != nil
    @Published var showNewNotebookSheet: Bool
    @Published var errorMessage: String?
    @Published var closeFailure: (message: String, action: PendingClose)?   // the "Đóng không lưu" alert; action = the action that failed
    @Published var librarySection: LibrarySection, libraryQuery: String
    @Published var librarySort: LibrarySort        // initial value and writes go through UserDefaults key "librarySort"
    var editor: NotebookEditor? { get }
    var isLibrary: Bool { get }                    // content == .library
    init(id: UUID = UUID())
    func setOpening(_ notebook: UUID, title: String)
    func setEditor(_ editor: NotebookEditor)       // subscribes to busy and title (title updated on the next runloop turn)
    func setLibrary()
}
final class InkWindow: NSWindow { weak var controller: InkWindowController? }
@MainActor final class InkWindowController: NSObject, ObservableObject, NSWindowDelegate {
    let id: UUID
    let window: InkWindow
    unowned let manager: WindowManager
    @Published private(set) var strip: TabStrip
    @Published private(set) var isFullScreen: Bool
    @Published var scrollOffset: CGFloat            // tab bar scroll (Task 7)
    private(set) var tabs: [UUID: TabModel]
    var selectedTab: TabModel? { get }
    var orderedTabs: [TabModel] { get }
    init(manager: WindowManager, tabs: [TabModel], frame: NSRect)
    func select(_ tabID: UUID)
    func insertTab(_ tab: TabModel, at index: Int, select: Bool = true)
    func insertTabAfterSelected(_ tab: TabModel, select: Bool = true)
    func takeTab(_ tabID: UUID) -> TabModel?        // remove without saving and without touching the registry (for transfers)
}
@MainActor final class WindowManager: ObservableObject {
    static let shared: WindowManager                // lazy: LibraryStore() is created on first access, not in App.init
    struct LibraryBusy: Equatable { let message: String; let tab: UUID }
    let library: LibraryStore
    let registry: OpenNotebookRegistry
    @Published private(set) var windows: [InkWindowController]
    @Published private(set) var front: InkWindowController?
    @Published var libraryBusy: LibraryBusy?
    var activeTab: TabModel? { get }                // front?.selectedTab
    var activeEditor: NotebookEditor? { get }
    @discardableResult func newWindow(tabs: [TabModel] = [], frame: NSRect? = nil,
                                      cascadeFrom: InkWindowController? = nil,
                                      activate: Bool = true) -> InkWindowController   // activate false: orderFront only, not key, manager.front unchanged
    func ensureFront() -> InkWindowController
    func controller(containing tabID: UUID) -> InkWindowController?
    func open(_ notebook: UUID, in tab: TabModel)   // registry.open; .alreadyOpen → reveal(tabID:)
    func reveal(tabID: UUID)
    @discardableResult func backToLibrary(_ tab: TabModel, force: Bool = false) -> Bool
    func runLibraryTask(_ message: String, from tab: TabModel, _ work: @escaping @MainActor () async -> Void)
    func requestNewNotebook()                       // activeTab.showNewNotebookSheet = true (no closing)
    func createNotebook(title: String, style: PaperStyle, size: PageSizePreset, color: RGBA, from tab: TabModel)
    func newWhiteboard(from tab: TabModel)
    func importDocument(from tab: TabModel)
    func targetTab(for source: TabModel) -> TabModel   // source if isLibrary, else a new tab right of source, same window
}
struct WindowRootView: View { @ObservedObject var controller: InkWindowController }   // ZStack(top): TabContentView(.id(tab.id)) [+ tab bar in Task 7]
struct TabContentView: View { @ObservedObject var tab: TabModel }  // library / opening (LibraryView + BusyOverlay("Đang mở sổ tay…")) / EditorView; owns sheet and alerts
```
- Behavior:
  - `open`: `.opened(e)` → `tab.setEditor(e)`; `.failed` → `setLibrary()` + `errorMessage = "Không mở được sổ tay: \(error.localizedDescription)"`; `.abandoned(e)` → `e.close()`. Card `open` calls `manager.open(nb.id, in: tab)`.
  - `backToLibrary`: `closeIfSaved()` (`close()` when `force`). Failure → `closeFailure = ("Không lưu được “\(title)”. Kiểm tra dung lượng đĩa hoặc quyền ghi, các thay đổi gần nhất có thể bị mất.", .backToLibrary)`, return false. Success → release the registry entry, `library.reload()`, `setLibrary()`. The `closeFailure` alert is titled "Có lỗi" with "Đóng không lưu" (destructive; repeats the action with `force: true`) and "OK" (cancel). Write its dispatch once in `TabContentView` as a switch over all four `PendingClose` cases: `.backToLibrary` → `manager.backToLibrary(tab, force: true)`; `.closeTab` → `controller.closeTab(tab.id, force: true)`; `.closeWindow` / `.quit` → controller methods that Task 11 fills in (stubs until then). `closeTab` overwrites `closeFailure.action` with `.closeTab` when its `backToLibrary` call fails (`backToLibrary` itself stores `.backToLibrary`).
  - `createNotebook`/`newWhiteboard`/`importDocument` open the result in `targetTab(for:)`, re-evaluated after the await (if `source` is gone, a new tab in `ensureFront()`). `LibraryView` shows `BusyOverlay` only when `libraryBusy?.tab == tab.id` and disables mutations while `libraryBusy != nil`.
  - Switching tabs needs no extra flush: the existing `dismantleNSView` paths already commit text and write the camera.
- `InkWindow`: style mask `[.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]`, transparent title bar, hidden title, `tabbingMode = .disallowed`, `isReleasedWhenClosed = false`, `isRestorable = false`, `contentMinSize` 980×640. Content is an `NSHostingView` with `sizingOptions = [.minSize]` (so it does not pin the window size) carrying `manager`, `manager.library`, `.tint(Theme.accent)`, `.environment(\.hostWindow, window)` (new `EnvironmentValues.hostWindow: NSWindow?`) and `.background { WindowConfigurator() }`.
- Delegate: `windowDidBecomeMain` sets `manager.front`; `windowWillClose` removes the controller, calls `registry.releaseAll(tab:)` for every tab of that window (Task 11 replaces this with `closeAllTabs`), and picks the next `InkWindow` in `NSApp.orderedWindows`; `windowWillEnter/ExitFullScreen` set `isFullScreen`. The manager forwards `objectWillChange` of `front` and `front.selectedTab` (re-wired when either changes) so `Commands` update.
- Window title: the controller sets `window.title` to `"InkNote"` for a library tab, else `tab.title`, on selection and title changes. Delete `WindowTitle` and its use at `EditorView.swift:31`; `WindowConfigurator`'s title KVO still re-lays-out the traffic lights.
- Scene: `Settings { EmptyView() }.commands { InkNoteCommands(manager: WindowManager.shared) }`, plus `CommandGroup(replacing: .appSettings) {}`. Every existing command keeps its title and shortcut but reads `manager.activeTab`/`activeEditor`:
  - "Sổ tay mới…" → `requestNewNotebook()`; "Bảng trắng mới" → `newWhiteboard(from:)`. Both are disabled only while `libraryBusy != nil` ("luôn bật" = independent of tab content); with no window, `ensureFront()` first.
  - "Nhập PDF / Word / tài liệu…": editor → `importDocumentsWithPanel()`, else `importDocument(from:)`. Notebook commands are disabled when `activeEditor == nil || activeTab.isBusy`. "Về thư viện" → `backToLibrary(activeTab)`. `performUndo` reads the first responder of `manager.front?.window`.
- `AppDelegate.applicationDidFinishLaunching`: `WindowManager.shared.newWindow()`, then the DEBUG drivers (`SnapshotDriver`, `MenuProbe`; `ScrollBench`/`BoardPanBench` under `DEBUG || INKNOTE_PROBE`). Until Task 11, keep today's safety: `flushAll()` every editor in `windowWillClose` (plus the `releaseAll` above) and `applicationWillTerminate`.
- Fallback if Step 1 fails: an AppKit `MainMenu.swift` whose items call closures on `WindowManager.shared`, with `validateMenuItem` using the same enable rules, titles and shortcuts. Report the switch in the task summary.

- [ ] **Step 1: Prove the menu approach with a spike.** Write the scene, `AppDelegate`, a minimal `WindowManager.newWindow()` and `MenuProbe`. `MenuProbe` runs when `INKNOTE_MENU_PROBE=1`. After 1 s it prints one line per main-menu item, `MENU <menu> | <title> | <modifiers+key>`. It then posts a synthetic ⌘N `keyDown` through `NSApp.mainMenu!.performKeyEquivalent(with:)`, prints `PROBE cmdN handled=<Bool> sheet=<activeTab.showNewNotebookSheet>` and terminates. Run BUILD, then `env INKNOTE_MENU_PROBE=1 INKNOTE_LIBRARY_ROOT=$S/samplelib .build/debug/InkNote > $S/menu.log 2>&1; grep -E '^(MENU|PROBE)' $S/menu.log`. Pass: a `Sổ tay mới…` line with ⌘n, no Settings item, and `PROBE cmdN handled=true sheet=true`. Otherwise switch to the fallback.
- [ ] **Step 2: Implement the full interfaces and behavior above.** Port `RootView` into `TabContentView` and the DEBUG drivers onto the manager.
- [ ] **Step 3: BUILD.** Then `grep -rnw -E "AppState|RootView" Sources` and `grep -rn "NSApp\.windows\.first" Sources` must print nothing.
- [ ] **Step 4: SNAP.** Expected: the same PNG set as Task 1. Read `notebook.png` and `library-after.png`; they look like Task 1 (no tab bar yet).
- [ ] **Step 5: Commit** `refactor(window): AppKit window manager with per-tab state replaces WindowGroup`.

### Task 7: Custom tab bar and layout under it

**Files:**
- Create: `Sources/InkNote/Tabs/TabShapes.swift`, `TabMouseView.swift`, `TabItemView.swift`, `TabBarView.swift`
- Modify: `Sources/InkNote/Theme/Theme.swift`. Add `import InkNoteCore`. Add `NS.tabBar = dynamic(light: hex(0xDFDCD5), dark: hex(0x131316))` and `Theme.tabBar`; these are starting values, tune them from the snapshots so the bar reads one step deeper than `chrome`, `sidebar` and `canvasBackground` in both appearances. Add `Chrome.tabBarHeight = TabBarGeometry.height`.
- Modify: `Sources/InkNote/Theme/WindowChrome.swift`. `layoutTopBar` centers the buttons in `Theme.Chrome.tabBarHeight` (x positions unchanged, `18 + i * 20`). Extend `WindowDragArea.DragView` with `var onScroll: ((CGFloat) -> Void)?`, called from `scrollWheel`.
- Modify: `Sources/InkNote/Windows/WindowRootView.swift`. Put `TabBarView(controller:)` on top of the content: height 36, top-aligned. The content fills the whole window.
- Modify: `Sources/InkNote/Editor/EditorTopBar.swift`:
  - leading padding is a fixed 12; remove `isFullScreen` and its `NSApp.keyWindow` and notification code
  - add `.padding(.top, Theme.Chrome.tabBarHeight)` after `.frame(height: topBarHeight)` and before `.background(Theme.chrome)`, so the chrome fill runs up behind the bar
- Modify: `Sources/InkNote/Library/LibrarySidebar.swift:13`: the spacer becomes `Theme.Chrome.tabBarHeight + 12`.
- Modify: `Sources/InkNote/Library/LibraryHeader.swift:35`: `.padding(.top, Theme.Chrome.tabBarHeight + 18)`.
- Modify: `Sources/InkNote/App/SnapshotDriver.swift`. Add `INKNOTE_SNAPSHOT_ONLY=<scene>`, which runs only that scene, and a `tabs` scene.

**Interfaces:**
- Consumes: `TabBarGeometry` (Task 3), `InkWindowController`/`TabModel` (Task 6).
- Produces:
```swift
struct SelectedTabShape: Shape { var radius: CGFloat = 8; var flare: CGFloat = 6 }   // rounded top corners, concave bottom flares
struct TabBarBackground: View { let selectedRect: CGRect?; let viewport: ClosedRange<CGFloat> }
// fills the 36 pt band with Theme.tabBar minus SelectedTabShape(selectedRect) (even-odd); hairline at the bottom
// except under selectedRect ± flare; the cutout is clipped to the viewport (flares only when fully visible)
struct TabMouseView: NSViewRepresentable {
    var onPress: (NSEvent) -> Void; var onMiddleClick: () -> Void; var onHover: (Bool) -> Void
    var onScroll: (CGFloat) -> Void; var menu: () -> NSMenu?
}   // NSView: mouseDownCanMoveWindow = false, acceptsFirstMouse = true, otherMouseUp(button 2) → onMiddleClick,
    // menu(for:) → menu(), tracking area → onHover, scrollWheel → onScroll(deltaX != 0 ? deltaX : deltaY)
struct TabItemView: View { @ObservedObject var tab: TabModel; let selected: Bool; let width: CGFloat
                           let onClose: () -> Void; let mouse: TabMouseView }
struct TabBarView: View { @ObservedObject var controller: InkWindowController }
```
- Bar: geometry `TabBarGeometry(barWidth:, leadingInset: .leadingInset(isFullScreen: controller.isFullScreen, trafficLightInset: Theme.Chrome.trafficLightInset), slots: count)`. Layers back to front:
  - `WindowDragArea` (empty-area drag, system double-click; its scroll updates `scrollOffset` through `clampedOffset`), then `TabBarBackground`.
  - Tabs placed absolutely at `x = leadingInset + slotX(i) - scrollOffset`, `y = tabTopInset`, height 30, clipped to the viewport.
  - ＋ after the last tab: `IconButton(symbol: "plus", size: 28, help: "Tab mới (⌘T)")`. ⌄ only when `overflows`: `IconMenu(symbol: "chevron.down", help: "Tất cả tab")` listing `Label(title, systemImage: kind.symbol)`.
  - On selection change: `scrollOffset = revealOffset(for: selectedIndex, current:)`.
- Tab item: icon, or `ProgressView().controlSize(.mini)` while `.opening` or `isBusy`; title in `Theme.Fonts.body`, one line, tail-truncated, `.help(full title)`. Selected: `.medium`, `textPrimary`. Others: `textSecondary`, `Theme.hover` fill on hover.
  - Trailing 16×16 accessory: ✕ (`xmark` 9 pt semibold, help "Đóng tab (⌘W)") when selected or hovered; otherwise a 6 pt dot for `saveStatus` `.unsaved`/`.saving` (`textSecondary`), `Theme.danger` for `.failed` (a child view observes `SaveStatus`).
  - 1×16 pt `Theme.hairline` separators at trailing edges, hidden next to the selected or hovered tab. Labels use `.allowsHitTesting(false)` so clicks reach `TabMouseView`. In this task `onPress` only selects; dragging comes in Task 13.

- [ ] **Step 1: Add the Theme tokens and `TrafficLights` at 36 pt.**
- [ ] **Step 2: Implement `SelectedTabShape`, `TabBarBackground`, `TabMouseView`, `TabItemView` and `TabBarView`, and wire them into `WindowRootView`.**
- [ ] **Step 3: Adjust the top insets** of `EditorTopBar`, `LibrarySidebar` and `LibraryHeader` as listed.
- [ ] **Step 4: Add the `tabs` snapshot scene.**
  - Window at 1280×800. Tab 1 is the library. Open the first `.notebook` in a new tab (`insertTabAfterSelected` + `open`). Add one stroke so it shows the dot. Open the whiteboard in a third tab. Select the notebook, wait 3 s, capture `tabs.png`.
  - Select the library tab, capture `tabs-library.png`.
  - Add 10 more library tabs, capture `tabs-overflow.png`. Print `TABS overflow=<Bool> count=<n>`.
  - Toggle full screen, wait 2 s, capture `tabs-fullscreen.png`, toggle back.
- [ ] **Step 5: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=tabs`.** Expected: `TABS overflow=true count=13`. Read `tabs.png` and `tabs-library.png`:
  - the traffic lights are centered in the 36 pt bar and the tabs start after them
  - the selected tab blends into the top bar or library below it, with no hairline under it
  - the dot shows on the notebook tab
  - the sidebar runs up behind the bar
- [ ] **Step 6: SNAP `INKNOTE_SNAPSHOT_ONLY=tabs INKNOTE_SNAPSHOT_APPEARANCE=dark`.** Read `tabs.png`; the dark appearance has the same structure. Tune the `tabBar` color if the bar does not read as sunken.
- [ ] **Step 7: Commit** `feat(tabs): custom tab bar drawn under the title bar`.

### Task 8: Tab commands and interactions in one window

**Files:**
- Modify: `Sources/InkNote/Windows/InkWindowController.swift`: closing, navigation, `sendEvent`.
- Modify: `Sources/InkNote/Windows/WindowRootView.swift` (`TabContentView`): the `closeFailure` alert dispatch for `.closeTab`.
- Modify: `Sources/InkNote/Windows/TabModel.swift`: `closeFailure.action` is set by the caller.
- Modify: `Sources/InkNote/App/InkNoteApp.swift` (`InkNoteCommands`)
- Modify: `Sources/InkNote/Tabs/TabBarView.swift`, `TabItemView.swift`: ✕, ＋, ⌄ actions, middle click, context menu.
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`tabs` scene)

**Interfaces:**
- Consumes: `TabStrip.neighbor/id(forShortcut:)/ids(rightOf:)/ids(otherThan:)` (Task 2); `WindowManager.backToLibrary`, `targetTab(for:)` (Task 6).
- Produces:
```swift
// InkWindowController
func newLibraryTab()                                  // insertTabAfterSelected(TabModel())
@discardableResult func closeTab(_ tabID: UUID, force: Bool = false) -> Bool
// editor tab: manager.backToLibrary(tab, force:) must succeed (on failure closeTab sets closeFailure.action = .closeTab), then registry.releaseAll,
// strip.remove; an empty strip → window.performClose(nil)
func closeOtherTabs(_ tabID: UUID)                    // stops at the first failure
func closeTabsRight(of tabID: UUID)
func selectNeighbor(_ offset: Int)                    // ±1, wraps
func selectShortcut(_ n: Int)                         // 1…9 via strip.id(forShortcut:)
```
- Menu (`InkNoteCommands`):
  - `CommandGroup(replacing: .newItem)`: "Tab mới" ⌘T (`ensureFront().newLibraryTab()`), "Cửa sổ mới" ⌃⌘N (stub calling `newWindow()`; cascading arrives in Task 9), `Divider()`, then the existing "Sổ tay mới…" and "Bảng trắng mới".
  - `CommandGroup(replacing: .saveItem)`: "Đóng tab" ⌘W (disabled when `activeTab.isBusy`), "Đóng cửa sổ" ⇧⌘W (`front?.window.performClose(nil)`; refused while a tab is busy, see Task 11).
  - `CommandGroup(before: .windowList)`: "Tab kế" ⌃⇥ and "Tab trước" ⌃⇧⇥.
- `InkWindow.sendEvent(_:)`: for `.keyDown`, handle these before `super`:
  - ⌃Tab and ⌃⇧Tab
  - ⇧⌘] (keyCode 30) and ⇧⌘[ (keyCode 33)
  - ⌃1…⌃9, matched on `charactersIgnoringModifiers` with exactly `.control`
  This makes them work even if a text view would swallow ⌃Tab. ⌘1–⌘9 are not touched, because ⌘0 and ⌘1 are zoom.
- Tab UI:
  - ✕ and middle click call `closeTab`; both do nothing while the tab is busy.
  - ＋ calls `newLibraryTab()`.
  - The ⌄ menu selects the chosen tab.
  - Context menu (`NSMenu`): "Đóng tab", "Đóng các tab khác", "Đóng các tab bên phải" ("Chuyển sang cửa sổ mới" comes in Task 9).
- Registry within one window: opening a notebook that another tab owns calls `reveal(tabID:)`, which selects that tab. No second editor is created.

- [ ] **Step 1: Implement the controller methods, menu groups, `sendEvent` shortcuts and tab actions.**
- [ ] **Step 2: Extend the `tabs` scene.** After `tabs-fullscreen.png`:
  - close the 10 extra library tabs through `closeTab`
  - `selectShortcut(9)` and print `TABS shortcut9=<title>`
  - `selectNeighbor(1)` and print `TABS next=<title>`
  - open the same notebook from the library tab via `manager.open(_:in:)` and print `TABS reopen count=<n> selected=<title>`
  - close the notebook tab and print `TABS after-close count=<n> selected=<title>`
- [ ] **Step 3: BUILD, then TEST TabStripTests** (regression check). Expected: 0 failures.
- [ ] **Step 4: SNAP `INKNOTE_SNAPSHOT_ONLY=tabs`.** Expected:
  - `TABS shortcut9=<whiteboard title>`
  - `TABS next=Thư viện`
  - `TABS reopen count=3 selected=<notebook title>`
  - `TABS after-close count=2 selected=<whiteboard title>`
- [ ] **Step 5: Commit** `feat(tabs): tab commands, shortcuts, close semantics and tab menus`.

---

## Stage 3 — several windows, library rules, close and quit

### Task 9: Multiple windows, open in a new tab or window, panels on the right window

**Files:**
- Modify: `Sources/InkNote/Windows/WindowManager.swift`, `InkWindowController.swift`
- Modify: `Sources/InkNote/Library/NotebookCard.swift`: `CardActions`, `CardMenuItems`, ⌘-click.
- Modify: `Sources/InkNote/Views/LibraryView.swift`: `actions(for:)` is the single producer of `CardActions`, including `isOpenElsewhere` (`manager.registry.owner(of: id) != nil`).
- Modify: `Sources/InkNote/Tabs/TabBarView.swift`: the 4th context-menu item.
- Modify: `Sources/InkNote/Editor/EditorPanels.swift`: every `…WithPanel` function and `exportCurrentPagePNG` gain an `in window: NSWindow?` parameter. With a window, use `beginSheetModal(for:)`; without one, keep `runModal()`. Update every caller (`grep -rn "WithPanel(\|exportCurrentPagePNG(" Sources`): `EditorTopBar` uses `@Environment(\.hostWindow)`, the commands use `manager.front?.window`.
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`windows` scene)

**Interfaces:**
- Consumes: `takeTab`/`insertTab` (Task 6), `registry.owner(of:)` (Task 4).
- Produces:
```swift
// WindowManager
func openInNewTab(_ notebook: UUID, from controller: InkWindowController)  // owner exists → reveal; else new tab right of selected
func openInNewWindow(_ notebook: UUID)                                      // owner exists → reveal; else newWindow(cascadeFrom: front)
func moveTabToNewWindow(_ tabID: UUID)            // takeTab + newWindow(tabs: [tab], cascadeFrom: source); not when count == 1 or busy
// reveal(tabID:) now: select in its controller; deminiaturize if needed; makeKeyAndOrderFront; NSApp.activate(ignoringOtherApps: true)
// newWindow(cascadeFrom: c): frame = c.window.frame offset (+28, -28), kept inside c's screen visibleFrame, else centered;
//   default size 1200×780 centered when there is no window
struct CardActions { let open, openInNewTab, openInNewWindow, rename, duplicate, delete: () -> Void; let isOpenElsewhere: Bool }
```
- Behavior:
  - Card ⌘-click (`NSEvent.modifierFlags.contains(.command)` inside the tap handler) calls `openInNewTab`.
  - `CardMenuItems`: "Mở", "Mở trong tab mới", "Mở trong cửa sổ mới", then the existing items.
  - The import panel in `importDocument(from:)` uses `beginSheetModal(for:)` on the tab's window.
  - "Cửa sổ mới" ⌃⌘N calls `newWindow(cascadeFrom: front)`.
  - Tab context menu "Chuyển sang cửa sổ mới" calls `moveTabToNewWindow`. It is disabled when the window has 1 tab or the tab is busy.

- [ ] **Step 1: Implement the manager methods, cascading, reveal, card actions and panel windows.**
- [ ] **Step 2: Add the `windows` scene.**
  - Open a notebook in tab 2.
  - `moveTabToNewWindow(tab2)` and print `TABS windows=<n> w1=<count> w2=<count> w2front=<Bool>`.
  - Minimize window 2 (the notebook's owner), call `openInNewWindow(<same notebook>)` and print `TABS reveal windows=<n> miniaturized=<window 2 isMiniaturized>`.
  - Add a stroke to that notebook before the move. After the move, print `TABS undo-after-move=<editor.canUndo>`.
- [ ] **Step 3: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=windows`.** Expected:
  - `TABS windows=2 w1=1 w2=1 w2front=true`
  - `TABS reveal windows=2 miniaturized=false`
  - `TABS undo-after-move=true`
- [ ] **Step 4: Commit** `feat(window): multiple windows, open in new tab or window, move tab to new window`.

### Task 10: Library rules for open notebooks

**Files:**
- Modify: `Sources/InkNote/Library/NotebookCard.swift`: the "Đang mở" badge; rename and delete disabled.
- Modify: `Sources/InkNote/Library/LibraryGrid.swift`: drop any `isOpenElsewhere` pass-through (it only forwards `CardActions`).
- Modify: `Sources/InkNote/Views/LibraryView.swift`: observe `manager.registry` (so `isOpenElsewhere` refreshes); duplicate uses `flushing:`.
- Modify: `Sources/InkNote/Windows/WindowManager.swift`: reload on save.

**Interfaces:**
- Consumes: `CardActions.isOpenElsewhere` (Task 9, produced by `LibraryView.actions(for:)`), `registry.owners`, `LibraryStore.duplicate(_:flushing:)`, `NotebookEditor.didSave` (Task 4).
- Produces: `WindowManager.editor(for notebook: UUID) -> NotebookEditor?`.
- Behavior:
  - **Card of an open notebook:** a small capsule "Đang mở" (`Theme.accentSoft` fill, `Theme.accent` text, 10 pt semibold) in the cover's top-leading corner. Clicking the card reveals the owner tab.
  - **Disabled actions:** in the context menu and `CardMoreButton`, "Đổi tên…" and "Xoá…" are disabled, and a first disabled item reads "Đang mở — đóng sổ trước". The card also gets `.help("Đang mở — đóng sổ trước")`. Renaming from the editor's title field is untouched.
  - **Duplicate:** `runLibraryTask("Đang nhân bản…", from: tab) { if !(await library.duplicate(id, flushing: manager.editor(for: id))) { tab.errorMessage = "Không lưu được “\(title)” nên chưa nhân bản được." } }`.
  - **Reload on save:** the manager subscribes to each editor's `didSave` in `open`. It calls a debounced (0.5 s) `library.reload()`, so library tabs in every window show fresh thumbnails. It also reloads in `backToLibrary` (already there).

- [ ] **Step 1: Implement the badge, disabled states, duplicate wiring and reload on save.**
- [ ] **Step 2: Extend the `windows` scene.** With the notebook open in window 2, select window 1's library tab and capture `library-open-badge.png`. Print `TABS duplicate ok=<Bool> count-delta=<n>` after duplicating the open notebook.
- [ ] **Step 3: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=windows`.** Expected: `TABS duplicate ok=true count-delta=1`. Read `library-open-badge.png`: the badge shows on exactly one card.
- [ ] **Step 4: Commit** `feat(library): open-notebook badge, guarded rename/delete, duplicate saves first`.

### Task 11: Closing windows and quitting

**Files:**
- Modify: `Sources/InkNote/Windows/InkWindowController.swift`: `windowShouldClose`, `closeAllTabs`.
- Modify: `Sources/InkNote/Windows/WindowManager.swift`: `shouldTerminate`. Remove the temporary `windowWillClose`/`willTerminate` flush from Task 6.
- Modify: `Sources/InkNote/App/InkNoteApp.swift`: `applicationShouldTerminate`.
- Modify: `Sources/InkNote/Windows/TabModel.swift` / `TabContentView`: the "Đóng không lưu" action for `.closeWindow` and `.quit` (the dispatch switch exists since Task 6; fill the controller methods).
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`lifecycle` scene)

**Interfaces:**
- Consumes: `closeIfSaved()` (Task 4), `closeTab(_:force:)` (Task 8).
- Produces:
```swift
// InkWindowController
func windowShouldClose(_ sender: NSWindow) -> Bool   // = closeAllTabs()
func closeAllTabs() -> Bool       // closeIfSaved every editor tab; saved tabs are removed; first failure → select it,
                                  // closeFailure action .closeWindow, return false; all ok → registry.releaseAll per tab, true
func closeWithoutSaving()         // only for an empty strip (after transfers): window.close(), no windowShouldClose
// WindowManager
func shouldTerminate() -> NSApplication.TerminateReply
// flushAll() EVERY editor in every window first (never stop early), remember the first failing tab; any failure →
// reveal(tabID:), closeFailure action .quit, .terminateCancel; only when all succeed close() every editor and return .terminateNow
```
- "Đóng không lưu" follow-ups: for `.closeWindow`, `closeTab(id, force: true)`, then `performClose` again only if the controller is still in `manager.windows` and its strip is non-empty (`closeTab` already called `performClose` when it emptied the strip; no double close). For `.quit`, `closeTab(id, force: true)`, then `NSApp.terminate(nil)` unconditionally (it re-enters `shouldTerminate`).
- Busy guard (F10): `closeAllTabs()` first checks every tab of the window and `shouldTerminate()` every tab of every window; if any `isBusy`, select/reveal it, `NSSound.beep()`, set that tab's `errorMessage = "Đang nhập/xuất tài liệu, đợi xong rồi đóng."`, and return `false` / `.terminateCancel` before flushing or closing anything. This covers the red button, ⇧⌘W, ⌘W on the last tab (already guarded in Task 8) and quit. No Core seam exists, so it is checked by the `lifecycle` scene.
- Closing the last window still quits (`applicationShouldTerminateAfterLastWindowClosed` stays `true`). Minimized windows count as open.

- [ ] **Step 1: Implement the window and quit close paths, and remove the `willClose`/`willTerminate` observers.** Then `grep -rn "willCloseNotification\|willTerminateNotification" Sources` must print nothing.
- [ ] **Step 2: Add the `lifecycle` scene.** Run the parts in this order, because a `.terminateNow` reply closes every editor:
  - (z) Busy guard: in a new window, open a notebook and set its editor busy (`editor.busyMessage = "x"`). Call `window.performClose(nil)` and `manager.shouldTerminate()`; print `TABS busy-close windows=<n> selected=<title>` and `TERM busy=<reply>`. Clear `busyMessage`.
  - (a) Open a notebook in a new window and add a stroke. Call `window.performClose(nil)` and print `TABS closed-window windows=<n>`. Reload the library and print `TABS saved-strokes=<n>`, the stroke count on disk.
  - (b) Open that notebook in a new tab of window 1 and add a stroke. chmod `library.folder(for: id)` to `0o500` and print `TERM first=<reply> selected=<title> failure=<Bool>` from `manager.shouldTerminate()`.
  - (c) chmod it back to `0o700` and print `TERM second=<reply>`.
  - (d) `NSApp.terminate(nil)`.
- [ ] **Step 3: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=lifecycle`.** Expected:
  - `TABS busy-close windows=2 selected=<notebook title>` and `TERM busy=terminateCancel`
  - `TERM first=terminateCancel selected=<notebook title> failure=true`
  - `TERM second=terminateNow`
  - `TABS closed-window windows=1`
  - `TABS saved-strokes=` equal to the number of strokes added
- [ ] **Step 4: Commit** `feat(window): per-window close and quit save every tab and stop on errors`.

---

## Stage 4 — reorder inside the bar

### Task 12: `TabDragMachine` — press and reorder phases

**Files:**
- Create: `Sources/InkNoteCore/Tabs/TabDragMachine.swift`
- Test: `Tests/InkNoteCoreTests/TabDragMachineTests.swift`

**Interfaces:**
- Produces (the full signature; Task 14 adds behavior, not API):
```swift
public struct TabDragMachine: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case idle, pressed(start: CGPoint), reordering(index: Int),
                                             floating, overBar(window: UUID, index: Int) }
    public struct BarHit: Equatable, Sendable { public var window: UUID; public var index: Int; public init(window:index:) }
    public enum Effect: Equatable, Sendable {
        case reorder(index: Int), detach, enterBar(window: UUID, index: Int), moveGap(index: Int), leaveBar(window: UUID)
        case commitReorder(index: Int), commitFloating, commitMerge(window: UUID, index: Int), cancel
    }
    public let tab: UUID, sourceWindow: UUID, singleTab: Bool, canLeaveWindow: Bool
    public private(set) var phase: Phase
    public init(tab: UUID, sourceWindow: UUID, singleTab: Bool, canLeaveWindow: Bool, start: CGPoint)
    /// `sourceIndex`: insertion index in the source bar. `outsideSourceBar`: TabBarGeometry.isOutsideBar for the source bar.
    /// `hit`: the bar under the cursor of the topmost other InkNote window (never the floating window, never full screen).
    public mutating func move(to point: CGPoint, sourceIndex: Int, outsideSourceBar: Bool, hit: BarHit?) -> [Effect]
    public mutating func release() -> [Effect]
    public mutating func cancel() -> [Effect]
}
```
Transitions in this task (`floating`/`overBar` come in Task 14):
```text
pressed(s):    distance(point, s) <= dragStartDistance → []
               singleTab                                → []                    (Task 14 changes this)
               otherwise                                → reordering(sourceIndex), [.reorder(index: sourceIndex)]
reordering(i): sourceIndex != i → reordering(sourceIndex), [.reorder(index: sourceIndex)]; else []
release:  pressed → idle, [] (a click)   reordering(i) → idle, [.commitReorder(index: i)]
cancel:   pressed → idle, []             reordering    → idle, [.cancel]
idle: every call returns [] and leaves the phase unchanged
```
- [ ] **Step 1: Write the failing tests** (`TabDragMachineTests`; start `(100, 20)`):
```swift
func testSmallMoveStaysPressed()              // move to (103, 20) → [], phase .pressed
func testPastStartDistanceStartsReordering()  // move to (105, 20), sourceIndex 0 → [.reorder(index: 0)], phase .reordering(index: 0)
func testReorderEmitsOnlyOnIndexChange()      // then sourceIndex 0 → []; sourceIndex 2 → [.reorder(index: 2)]
func testReleaseWhilePressedIsClick()         // release() == []; phase .idle
func testReleaseCommitsReorder()              // …index 2; release() == [.commitReorder(index: 2)]
func testCancelReorderingCancels()            // cancel() == [.cancel]; phase .idle
func testIdleIgnoresEverything()              // after release: move(…) == [], release() == [], cancel() == []
```
- [ ] **Step 2: BUILD.** Expected: fails, `TabDragMachine` is missing.
- [ ] **Step 3: Implement the transitions above.** For `floating` and `overBar`, temporarily return `[]`.
- [ ] **Step 4: BUILD, then TEST TabDragMachineTests.** Expected: 7 tests, 0 failures.
- [ ] **Step 5: Commit** `feat(tabs): drag state machine for press and reorder`.

### Task 13: Drag to reorder in the bar

**Files:**
- Create: `Sources/InkNote/Windows/TabDragController.swift`
- Modify: `Sources/InkNote/Windows/WindowManager.swift`: owns `let drag = TabDragController()`.
- Modify: `Sources/InkNote/Windows/InkWindowController.swift`: `@Published var dragVisual: TabDragVisual?`, `func moveTab(_:to:)`.
- Modify: `Sources/InkNote/Tabs/TabBarView.swift`, `TabItemView.swift`: `onPress` selects and then calls `manager.drag.begin`; slot layout.
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`drag` scene)

**Interfaces:**
- Consumes: `TabDragMachine` (Task 12), `TabBarGeometry.insertionIndex/displaySlot/slotX` (Task 3).
- Produces:
```swift
struct TabDragVisual: Equatable { var tab: UUID; var leftX: CGFloat; var targetIndex: Int }  // leftX: viewport coordinates
@MainActor final class TabDragController {
    var isActive: Bool { get }
    func begin(tab: TabModel, in source: InkWindowController, event: NSEvent)
    // records the grab point inside the tab and the start index; installs
    // NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown])
    // drag → machine.move; up → release; keyDown keyCode 53 (Esc) → cancel and swallow; any terminal effect removes the monitor
}
// InkWindowController
func moveTab(_ tabID: UUID, to index: Int)    // strip.move
```
- Screen point of an event: `event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? event.locationInWindow`. Never use `NSEvent.mouseLocation`, so synthetic events work.
- Source index: `geometry.insertionIndex(centerX: p.x - frame.minX - leadingInset - grab.x + tabWidth / 2, scrollOffset:)`.
- Effects:
  - On every move while reordering, set `dragVisual.leftX = clamp(p.x - frame.minX - leadingInset - grab.x, 0, max(0, viewportWidth - tabWidth))` without animation.
  - `.reorder(i)` sets `dragVisual.targetIndex = i`. Other tabs sit at `slotX(displaySlot(index:dragged:target:))`, animated with `Theme.animation(reduceMotion)` keyed on `targetIndex`.
  - `.commitReorder(i)`: `moveTab(tab, to: i)`, then `dragVisual = nil`. The dragged tab animates into its slot.
  - `.cancel`: `dragVisual = nil`, and the tab returns to its original slot.
- In this task, `outsideSourceBar` and `hit` are passed as `false`/`nil`.

- [ ] **Step 1: Implement `TabDragController` for reordering, and the slot layout in `TabBarView`.**
- [ ] **Step 2: Add the `drag` scene.**
  - Three tabs (library, notebook, whiteboard).
  - Post synthetic events with `NSApp.postEvent(_:atStart: false)`, built with `NSEvent.mouseEvent(... windowNumber: window.windowNumber ...)`. Do `leftMouseDown` on tab 0's center, 8 drags 50 pt apart to the right (400 pt, so the tab's center lands in slot 2), then `leftMouseUp`, with a 30 ms pause between events. Print `DRAG reorder order=<titles joined by ,>`.
  - Repeat with Esc (`keyDown` keyCode 53) before mouse-up and print `DRAG esc order=<…>`.
  - Capture `drag-mid.png` in the middle of one drag.
- [ ] **Step 3: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=drag`.** Expected: `DRAG reorder order=<notebook>,<whiteboard>,Thư viện` and `DRAG esc order=` the same as before that drag. Read `drag-mid.png`: the dragged tab sits between slots and the others have slid.
- [ ] **Step 4: Commit** `feat(tabs): drag tabs to reorder`.

---

## Stage 5 — tear out and merge

### Task 14: `TabDragMachine` — floating and merging

**Files:**
- Modify: `Sources/InkNoteCore/Tabs/TabDragMachine.swift`
- Test: `Tests/InkNoteCoreTests/TabDragMachineTests.swift` (add tests)

**Interfaces:**
- Consumes and produces: the same API as Task 12.
- Added transitions:
```text
pressed(s), moved past dragStartDistance:
    singleTab && canLeaveWindow  → floating, [.detach]          (the whole window moves)
    singleTab && !canLeaveWindow → stays pressed, []
reordering(i): outsideSourceBar && canLeaveWindow → floating, [.detach]
               outsideSourceBar && !canLeaveWindow → stays reordering (index rule from Task 12)
floating:      hit h → overBar(h.window, h.index), [.enterBar(window: h.window, index: h.index)]; nil → []
overBar(w, i): nil → floating, [.leaveBar(window: w)]
               h.window == w → (h.index != i ? [.moveGap(index: h.index)] : []), overBar(w, h.index)
               h.window != w → [.leaveBar(window: w), .enterBar(window: h.window, index: h.index)]
release:  floating → [.commitFloating]   overBar(w, i) → [.commitMerge(window: w, index: i)]
cancel:   floating → [.cancel]           overBar(w, _) → [.leaveBar(window: w), .cancel]
A hit whose window == sourceWindow is valid (merging back into the source).
```
- [ ] **Step 1: Write the failing tests:**
```swift
func testLeavingBarDetaches()                    // reordering + outsideSourceBar → [.detach], phase .floating
func testBusyTabOutsideBarKeepsReordering()      // canLeaveWindow false + outsideSourceBar → no .detach, phase .reordering
func testSingleTabDetachesOnFirstMove()          // singleTab, move 5 pt → [.detach]
func testSingleBusyTabDoesNothing()              // singleTab, !canLeaveWindow → [], phase .pressed
func testEnteringForeignBarOpensGap()            // floating + hit(w2, 1) → [.enterBar(window: w2, index: 1)]
func testMovingWithinForeignBarMovesGap()        // overBar(w2,1) + hit(w2, 3) → [.moveGap(index: 3)]; same index → []
func testSwitchingBarsLeavesThenEnters()         // overBar(w2,1) + hit(w3, 0) → [.leaveBar(window: w2), .enterBar(window: w3, index: 0)]
func testLeavingForeignBarShowsFloatingAgain()   // overBar + nil → [.leaveBar(window: w2)], phase .floating
func testReleaseOverBarMerges()                  // → [.commitMerge(window: w2, index: 1)]
func testReleaseFloatingCommitsWindow()          // → [.commitFloating]
func testEscapeOverForeignBarLeavesThenCancels() // cancel() == [.leaveBar(window: w2), .cancel]
func testFloatingTabCanMergeBackIntoSource()     // floating + hit(sourceWindow, 2) → [.enterBar(window: sourceWindow, index: 2)]
```
- [ ] **Step 2: BUILD, then TEST TabDragMachineTests.** Expected: the new tests fail on their assertions.
- [ ] **Step 3: Implement the added transitions.**
- [ ] **Step 4: BUILD, then TEST TabDragMachineTests.** Expected: 19 tests, 0 failures.
- [ ] **Step 5: Commit** `feat(tabs): drag state machine for tear-out and merge`.

### Task 15: Tear out, merge, Esc — in the app

**Files:**
- Modify: `Sources/InkNote/Windows/TabDragController.swift`
- Modify: `Sources/InkNote/Windows/InkWindowController.swift`: `@Published var gapIndex: Int?`, `@Published var floatingSnapshot: NSImage?`, `func contentSnapshot() -> NSImage?`.
- Modify: `Sources/InkNote/Windows/WindowManager.swift`: `func barHit(at screenPoint: CGPoint, excluding: InkWindowController?, current: UUID?) -> TabDragMachine.BarHit?`.
- Modify: `Sources/InkNote/Windows/WindowRootView.swift`: snapshot content while floating.
- Modify: `Sources/InkNote/Tabs/TabBarView.swift`: the gap, laid out with `slots = count + 1` and `gapSlot`.
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`drag` scene)

**Interfaces:**
- Consumes: `TabDragMachine` (Task 14); `TabBarGeometry.isOutsideBar/floatingWindowOrigin/gapSlot` (Task 3); `takeTab`/`insertTab`/`closeWithoutSaving`/`newWindow` (Tasks 6, 9, 11).
- `barHit`: walk `NSWindow.windowNumbers(options: [])` front to back, skipping non-`InkWindow`s, `excluding`, invisible or alpha-0, miniaturized and full-screen windows. The first window whose frame contains the point is a hit if the point is in its top 36 pt band (for `current`, the band grows by `detachDistance` vertically, as hysteresis). Index = `insertionIndex(centerX: p.x - frame.minX - leadingInset, scrollOffset:)` with `slots = count + 1`.
- Effects:
  - `.detach`, 2+ tabs: `contentSnapshot()` of the source (`cacheDisplay` below the band), `takeTab` (source selects a neighbor), then `newWindow(tabs: [tab], frame:, activate: false)` at the source size and `floatingWindowOrigin(…)`, with `floatingSnapshot` set, ordered front without becoming key (`activate: false`, so `manager.front` and menus keep targeting the source until drop). Single tab: the source itself floats (snapshot set, original frame remembered). Every later move: `setFrameOrigin(floatingWindowOrigin(…))`.
  - `.enterBar(w, i)`: floating `alphaValue = 0`, `w.gapIndex = i`. `.moveGap(i)`: update it. `.leaveBar(w)`: `gapIndex = nil`, alpha 1.
  - `.commitMerge(w, i)`: `takeTab` from the floating window, `w.insertTab(tab, at: i)` (selected), `gapIndex = nil`, `w.window.makeKeyAndOrderFront`, floating `closeWithoutSaving()`. `.commitFloating`: `floatingSnapshot = nil` (real content rebuilds), `makeKeyAndOrderFront`.
  - `.cancel`: 2+ tabs → `source.insertTab(tab, at: originalIndex)`, close the floating window without saving; single tab → original frame, alpha 1, `floatingSnapshot = nil`. Registry and editor are untouched throughout.
- While floating, `WindowRootView` shows the live tab bar over `Image(nsImage: floatingSnapshot)` below the band; the band shows `Theme.chrome` for editor tabs, `VisualEffectBackground(.sidebar)` 220 pt + `canvasBackground` for library tabs.
- `canLeaveWindow = !tab.isBusy && !(singleTab && source.isFullScreen)`.

- [ ] **Step 1: Implement `barHit`, the snapshot, the floating window and the effect handling above.**
- [ ] **Step 2: Extend the `drag` scene** (window 1 has 3 tabs; positions in screen coordinates):
  - Build every synthetic event with `windowNumber: 0` so `locationInWindow` is in screen coordinates (the moving floating window would otherwise shift window-relative points). Drag tab 1 down 120 pt and release. Print `DRAG tearout windows=<n> w1=<count> w2=<count>`. Capture `drag-floating.png` of the floating window during that drag.
  - Drag window 2's only tab into window 1's bar at slot 1 and release. Print `DRAG merge windows=<n> order=<…> selected=<title>`.
  - Tear out again, press Esc over window 1's bar (gap shown), and print `DRAG esc-tearout windows=<n> order=<…>`.
- [ ] **Step 3: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=drag`.** Expected:
  - `DRAG tearout windows=2 w1=2 w2=1`
  - `DRAG merge windows=1` with the moved tab at index 1 and selected
  - `DRAG esc-tearout windows=1` with the original order
  - Read `drag-floating.png`: a live tab bar over the snapshot.
- [ ] **Step 4: Commit** `feat(tabs): tear tabs out into windows and merge them into other windows`.

---

## Stage 6 — snapshots, shortcuts, docs

### Task 16: Snapshot matrix, shortcut help, README, full run

**Files:**
- Modify: `Sources/InkNote/App/SnapshotDriver.swift`. The default run, without `INKNOTE_SNAPSHOT_ONLY`, also runs `tabs` at 1280×800 and 1024×768, with file suffix `-1024` for the second size. It also adds a `switch` measurement.
- Modify: `Sources/InkNote/Editor/ShortcutHelp.swift`
- Modify: `README.md`: the "Phím tắt" table and the `INKNOTE_SNAPSHOT_ONLY` row in "Biến môi trường".

**Interfaces:**
- Consumes: everything above. Produces nothing new.
- `ShortcutHelp` gets a new group, "Tab và cửa sổ":
  - ("⌘ T", "Tab mới")
  - ("⌃ ⌘ N", "Cửa sổ mới")
  - ("⌘ W", "Đóng tab")
  - ("⇧ ⌘ W", "Đóng cửa sổ")
  - ("⌃ Tab  /  ⌃ ⇧ Tab", "Tab kế / tab trước")
  - ("⇧ ⌘ ]  /  ⇧ ⌘ [", "Tab kế / tab trước")
  - ("⌃ 1 … ⌃ 8,  ⌃ 9", "Tab thứ 1…8, tab cuối")
- README gets matching rows, plus `INKNOTE_SNAPSHOT_ONLY` | "Chỉ bản debug: chỉ chụp một cảnh (`tabs`, `windows`, `lifecycle`, `drag`)."
- `switch` measurement:
  - Open the 300-page sample PDF notebook in a tab, `goToPage(5)` and wait 2 s.
  - Select the library tab, then select the PDF tab again. Measure `ContinuousClock` from `select` to the first `displayIfNeeded()` after the canvas restored its position, and print `SWITCH ms=<n> page=<n>`, where page is derived from the rebuilt canvas scroll offset: `NotebookViewPosition(layout:visibleOrigin:magnification:).pageIndex` of the clip view origin (not `editor.currentPageIndex`, which `goToPage(5)` already set).
  - The spec's 100 ms target is soft and not an acceptance criterion; record the number in the commit message body.

- [ ] **Step 1: Implement the snapshot matrix, the `switch` measurement, `ShortcutHelp` and the README.**
- [ ] **Step 2: BUILD, then SNAP** (full run). Expected:
  - `SWITCH ms=<n> page=5`; page 5 (index) shows the position was restored
  - `tabs.png`, `tabs-1024.png`, `tabs-overflow.png`, `tabs-fullscreen.png` exist
  Read `tabs-1024.png` and `tabs-fullscreen.png`: in full screen there are no traffic lights and the tabs start at 12 pt.
- [ ] **Step 3: SNAP `INKNOTE_SNAPSHOT_APPEARANCE=dark INKNOTE_SNAPSHOT_ONLY=tabs`.** Read `tabs.png` and `tabs-overflow.png` (dark appearance).
- [ ] **Step 4: Run the full suite once:** `swift test --skip-build > $S/test-all.log 2>&1; tail -15 $S/test-all.log`. Expected: `with 0 failures`.
- [ ] **Step 5: Commit** `docs(tabs): tab snapshots, shortcut help and README`, with the body `Tab switch to 300-page PDF: <n> ms`.
- [ ] **Step 6: Hand the spec's manual checklist ("Kiểm tra trong app thật") to the user.** It cannot be automated here: real-mouse drags across two windows, quitting with 3 changed notebooks and reopening, and full-screen behavior.
