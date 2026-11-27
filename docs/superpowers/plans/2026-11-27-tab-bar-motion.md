# Tab bar motion like Chrome — short design + plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:subagent-driven-development. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Nothing in the tab bar jumps. Opening, closing, reordering, tearing out and merging tabs animate the way Chrome's tab strip does. Selecting or renaming a tab moves nothing.

**Spec:** this file. The user approved the five behaviors below on 2026-11-27, after comparing a screen recording of Chrome's tab strip with InkNote's. The parent design is docs/superpowers/specs/2026-11-26-custom-tabs-design.md, sections "Thanh tab" and "Kéo tab".

**Tech:** Swift 5.9, SwiftUI + AppKit, macOS 14, XCTest. No dependencies.

## Design (short)

**Why:** the static look already matches Chrome. Only motion is wrong:
- `TabBarView.strip` animates tab `x` only on `drag.targetIndex` and `gap` changes.
- Opening or closing a tab changes `tabWidth` and every `x` instantly.
- The selected-tab cut-out (`TabBarBackground(selectedRect:)`), the separators and the ＋ button are not animated together with the tabs, so the cut-out snaps while its tab slides.
- On drop, the dragged tab snaps from the cursor to its slot.

**Behaviors (approved):**
1. **Open:** a new tab grows from width 0 to `tabWidth` at its slot. The tabs after it and ＋ slide right.
2. **Close:** the closed tab shrinks to width 0 and disappears, and the tabs after it slide left.
   - If the close came from the tab's ✕ (or a middle click), `tabWidth` stays frozen at its value before the close for as long as the pointer stays inside the tab bar. This keeps the next tab's ✕ under the pointer, as in Chrome.
   - Any of these unfreezes the width, and the change to the new width is animated: the pointer leaving the bar, a new tab, a window resize, a drag starting, or a frozen width that would overflow the bar.
3. **Drop after reorder:** the dragged tab slides from where the pointer left it into its slot. It does not snap.
4. **Tear-out / merge:**
   - While a tab is torn out, the tabs left in the source window slide to close its gap. If the source window's selection changes, its cut-out moves to the new selected tab with the same animation.
   - On merge, the floating window disappears, and the tab appears in the gap that has already opened at the pointer (index 0 included) with no jump.
   - The existing floating-window behavior otherwise stays as it is.
5. **Select / rename / hover / title change:** no tab changes `x` or width.

6. **One continuous drag (added by the user, 2026-11-27):** tearing out, joining another bar, reordering there, leaving again and joining any bar (the source bar included) all happen in one press, without releasing the mouse. This follows Chrome's model:
   - **Entering a bar attaches the tab for real.** The tab moves into that window at the pointer's index and becomes its selected tab, showing its content. The host is moved, not rebuilt. The floating window disappears.
   - From then on, the drag is a normal reorder in that bar. Its neighbors slide.
   - **Leaving the bar detaches again.** The tab goes back into a floating window under the pointer, and the window it left re-selects the tab it had selected before the attach.
   - **Release** keeps the tab wherever it is at that moment.
   - **Esc / cancel** puts the tab back in its original window at its original index and restores that window's selection.
   - A window left with no tabs is handled the same way as today: when a single-tab window's only tab is dragged, the window itself is the floating window.

7. **Tab search (added by the user, 2026-11-27):** like Chrome's Tab Search.
   - **Button:** a ⌄ button sits right after the traffic lights, at the leading edge of the tab bar. A click or ⇧⌘A (new menu item "Tìm tab") opens a popover styled like Chrome's tab search, in `Theme` colors. ⇧⌘A again, Esc or a click outside closes it.
   - **Search field:** "Tìm tab", with a "⇧⌘A" hint. Typing filters both sections by title, ignoring case and diacritics (đ = d, as in the library search). ↑/↓ move the highlight, Enter activates the highlighted row, Esc closes.
   - **"Tab đang mở":** the tabs of all windows, library tabs included, most recently viewed first. The selected tab of each window counts as viewed now.
     - Each row shows the kind icon (library, notebook or whiteboard), the title, and a subtitle with the last-viewed time ("vừa xem", "5 phút", "2 giờ", "3 ngày") from `TabModel.lastViewed`.
     - Clicking a row brings its window to the front and selects the tab.
     - Hovering a row shows ✕, which closes that tab the way ⌘W does. The popover stays open.
   - **"Đã đóng gần đây":** a section with a chevron that collapses or expands it (expanded by default).
     - It lists the 10 most recently closed notebook and whiteboard tabs, most recent first, with no duplicates, persisted across launches.
     - Closing a tab records it, whether by ✕, ⌘W, the context menu or closing its window. Library tabs are not recorded, since there is nothing to reopen. Quitting records nothing.
     - Clicking a row reopens the notebook in a new tab in the current window, right of its selected tab, and the item leaves the list. If the notebook is already open, its tab is focused instead. If it is no longer in the library, the current tab shows "Sổ này không còn trong thư viện." Either way, the item leaves the list.
   - **Overflow:** the trailing ▾ overflow button is removed, because tab search replaces it. The bar still scrolls.

Everything in the bar (tabs, the selected cut-out, separators, ＋) moves with **one** animation, `Theme.animation(reduceMotion)`. When Reduce Motion is on, that animation is nil and every change is instant, as today.

**Approaches considered:**
- (a) A third-party tab bar library. Rejected: none does custom styling plus tear-out plus merge (the user was told this on 2026-11-27).
- (b) Native SwiftUI `transition` on the `ForEach`. Rejected: tabs are placed by absolute `offset`, so transitions don't drive the slot math.
- (c) Chosen: a per-tab width factor (0…1) for appearing and disappearing tabs, plus a frozen width, both in pure `TabBarGeometry`. The view animates those values, and every position, including the cut-out, separators and ＋, is derived from the same per-tab widths.

## Global Constraints

- Constants:
  - Durations come only from `Theme.animation(reduceMotion)`. No new magic durations.
  - Never `@Observable`; `ObservableObject` only.
  - No new UI strings, except the Task 4 strings listed in that task.
- Tests:
  - Test only the tab bar. That means `TEST TabBarGeometryTests` and `TEST TabDragMachineTests`, plus SNAP scenes `tabanim` (new) and `drag`.
  - Task 4 tests only tab search: `TEST TabBarGeometryTests`, `TEST TabSearchTests`, `TEST RecentlyClosedStoreTests` and SNAP scene `tabsearch`.
  - No full suite and no other scenes, at the user's request ("test tập trung phần đó thôi").
- Commands:
  - `S=/private/tmp/claude-501/-Volumes-Data-Documents-InkNote/89ced170-ceaa-4f91-90b2-08ca8e53ba95/scratchpad`
  - BUILD = `swift build --build-tests > $S/build.log 2>&1; tail -5 $S/build.log`
  - TEST X = `swift test --skip-build --filter X > $S/test.log 2>&1; tail -15 $S/test.log`
  - SNAP VARS = `[ -d $S/samplelib ] || .build/debug/InkNote --generate-samples $S/samplelib > $S/samples.log 2>&1; rm -rf $S/snap; env INKNOTE_LIBRARY_ROOT=$S/samplelib INKNOTE_SNAPSHOT_DIR=$S/snap VARS .build/debug/InkNote > $S/snap.log 2>&1; ls $S/snap; grep -E '^(TABS|DRAG|TABANIM|TABSEARCH|PROBE)' $S/snap.log | tail -40`
  - Never two builds, or a build and a SNAP, at once.
- Commits: one per task, conventional (`feat(tabs): …` / `fix(tabs): …`). Explicit paths, no attribution lines, never `.codegraph/`.

---

### Task 1: Geometry for growing, shrinking and frozen tabs

**Files:** Modify `Sources/InkNoteCore/Tabs/TabBarGeometry.swift`. Test `Tests/InkNoteCoreTests/TabBarGeometryTests.swift`.

**Produces:**
```swift
// TabBarGeometry
public init(barWidth: CGFloat, leadingInset: CGFloat, slots: Int, frozenTabWidth: CGFloat? = nil)
// frozenTabWidth: used as tabWidth when 0 < frozen and slots * frozen + plusButtonWidth <= avail (no overflow);
// otherwise ignored (normal width). `isFrozen: Bool` tells which happened.
public let isFrozen: Bool
/// x of each tab's leading edge given per-tab width factors (1 = full tabWidth, 0 = collapsed), in order.
public func xPositions(widthFactors: [CGFloat]) -> [CGFloat]
/// Total width of tabs with these factors + plusButtonWidth (where ＋ and the end of the strip are).
public func contentWidth(widthFactors: [CGFloat]) -> CGFloat
```

- [ ] **Step 1: Tests** (add to TabBarGeometryTests):
  - `testFrozenWidthIsKeptWhileItFits`: barWidth 1000, inset 80, slots 3, frozen 220 → tabWidth 220, isFrozen true.
  - `testFrozenWidthIgnoredWhenItWouldOverflow`: barWidth 600, inset 80, slots 3, frozen 220 → isFrozen false, tabWidth == the init's value without frozen.
  - `testXPositionsAccumulateFactors`: slots 3, tabWidth w: factors [1, 0.5, 1] → [0, w, 1.5w]; contentWidth → 2.5w + plusButtonWidth.
  - `testAllFullFactorsMatchSlotX`: factors all 1 → xPositions == (0..<slots).map(slotX).
  - `testZeroFactorTabTakesNoSpace`: [1, 0, 1] → [0, w, w].
- [ ] **Step 2:** BUILD (red: missing members).
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** BUILD, then TEST TabBarGeometryTests (all pass, existing tests unchanged).
- [ ] **Step 5:** Commit `feat(tabs): tab bar geometry for growing, shrinking and frozen tabs`.

### Task 2: Animate the tab bar like Chrome

**Files:**
- Modify `Sources/InkNote/Tabs/TabBarView.swift`, `TabItemView.swift`, `TabShapes.swift` (if the cut-out needs it).
- Modify `Sources/InkNote/Windows/InkWindowController.swift` and `TabDragController.swift`, only where an event must mark close-by-✕, drop, tear-out or merge.
- Modify `Sources/InkNote/App/ViewBuildProbe.swift` (DEBUG recorder) and `Sources/InkNote/App/SnapshotDriver.swift` (new scene `tabanim`, run by `shouldRun("tabanim")`).

**Consumes:** Task 1's `frozenTabWidth`, `isFrozen`, `xPositions(widthFactors:)`, `contentWidth(widthFactors:)`.

**Behavior:** Design behaviors 1–5.
- Opening and closing tabs keep a per-tab width factor. Use a closing "ghost" for a removed tab until its shrink finishes; it is drawn but takes no clicks.
- Tab positions, the selected cut-out rect, the separators and ＋ all derive from `xPositions` and `contentWidth` of the current factors, and all animate with the same `Theme.animation(reduceMotion)`.
- The frozen width is set on close via ✕ or middle click. It is cleared by the bar's pointer-exit tracking and by the other unfreeze events in behavior 2.
- Drop: animate the dragged tab from its pointer x to its slot.

**Probe (DEBUG):**
- Add an `Animatable` recorder modifier, e.g. `TabAnimProbe`, on each tab's x and on the cut-out's x. It appends each frame's interpolated value to `ViewBuildProbe`, keyed by tab id and `"cutout"`.
- For each scene step, reset the recorder, perform the action, wait 0.6 s, then print one line:
  `TABANIM <event> frames=F maxJump=J cutoutLag=L moved=M`
  - `F` is the most frames recorded for any key.
  - `J` is the largest per-frame change of any key, in points.
  - `L` is the largest per-frame |cutout.x − selectedTab.x|.
  - `M` is the number of tabs whose final x differs from their start.
- Also save a 6-frame strip `tabanim-<event>.png`: the bar cropped and captured every ~50 ms after the action, stacked vertically.

**Scene `tabanim`** (window with 4 library tabs; `INKNOTE_SNAPSHOT_ONLY=tabanim`). Steps and expected lines (with Reduce Motion off):

| Event | Action | Expected |
|---|---|---|
| `open` | `newLibraryTab()` | `frames>=4 maxJump<=60 cutoutLag<=1` |
| `close-x` | close tab 2 the way its ✕ does, pointer stays in the bar | `frames>=4 maxJump<=60 cutoutLag<=1 frozen=true`; after a simulated pointer exit, `TABANIM unfreeze frames>=4 maxJump<=60 frozen=false` |
| `close-menu` | ⌘W on the selected tab | `frames>=4 maxJump<=60 cutoutLag<=1`, no freeze |
| `select` | select another tab | `moved=0 cutoutLag` irrelevant: the cut-out may jump to the new tab, since Chrome does not slide it either |
| `rename` | change a tab's title | `moved=0` |
| `drop` | reorder by dragging (existing `dragScene`-style posted events) and drop | `frames>=4 maxJump<=60` for the dragged tab after mouse-up |
| `tearout` | tear a tab out (existing helpers) | in the source bar, `frames>=4 maxJump<=60 cutoutLag<=1` |
| `merge-start` | merge it back at index 0 | `frames>=4 maxJump<=60 cutoutLag<=1`, the tab ends at index 0 |

`maxJump<=60` means no single frame moves anything by more than about a quarter of a tab. `frames>=4` proves that it animated.

- [ ] **Step 1:** Add the recorder and the `tabanim` scene. BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=tabanim`.
  - Expected (red): `open`, `close-x` and `close-menu` show `frames<=1` or large `maxJump`, and `cutoutLag` is above 1 where tabs slide.
  - Record the red lines.
- [ ] **Step 2:** Implement the behaviors.
- [ ] **Step 3:** BUILD, SNAP `tabanim`. Every line must be as expected. Read the `tabanim-open.png`, `tabanim-close-x.png` and `tabanim-merge-start.png` strips: they should show smooth in-between frames, with the cut-out attached to its tab in every frame.
- [ ] **Step 4:** TEST `TabBarGeometryTests`, then TEST `TabDragMachineTests`. Then SNAP `INKNOTE_SNAPSHOT_ONLY=drag`: the `DRAG` lines and `PROBE titlebar-drag tab=false empty=true` and `PROBE drag-merge-start … ok=true` are unchanged.
- [ ] **Step 5:** Commit `feat(tabs): tab bar opens, closes, drops, tears out and merges tabs smoothly`.

### Task 3: One continuous drag — attach, reorder, detach, re-attach

**Files:**
- Modify `Sources/InkNoteCore/Tabs/TabDragMachine.swift` and `Tests/InkNoteCoreTests/TabDragMachineTests.swift`.
- Modify `Sources/InkNote/Windows/TabDragController.swift`, plus `InkWindowController.swift` / `WindowManager.swift` only where attaching and detaching need a hook.
- Modify `Sources/InkNote/App/SnapshotDriver.swift` (new `drag` scene step).

**Behavior:** Design behavior 6.
- **Machine:** while `.floating`, a bar hit moves to an attached phase in that window, e.g. `.attached(window:index:)`.
  - Its effects are `attach(window:index:)`, then `reorder(index:)` as the pointer moves along the bar, then `detachFrom(window:)` when the pointer leaves the bar (`isOutsideBar` for that window's bar).
  - Release in `.attached` commits in place. Release in `.floating` keeps today's floating commit.
  - `cancel` from any phase returns `restore(originWindow:originIndex:)`.
  - The source bar is a valid attach target when its window still exists.
  - Keep `canLeaveWindow` and the single-tab rules.
- **Controller:**
  - `attach` moves the tab into the target with the existing `takeTab` / `insertTab` path. It selects the tab and hides the floating window. The tab's host moves; no rebuild.
  - `detachFrom` moves the tab back into the floating window under the pointer, then restores the left window's previous selection.
  - Every bar involved animates with Task 2's motion.

**Tests:**
- `TabDragMachineTests`:
  - `testFloatingOverBarAttaches`
  - `testAttachedMoveReorders`
  - `testAttachedLeaveBarDetaches`
  - `testReattachToSourceBar`
  - `testReleaseWhileAttachedCommitsInPlace`
  - `testCancelWhileAttachedRestoresOrigin`
  - Existing machine tests stay green. Update any whose old `enterBar`/`moveGap` expectations this behavior replaces, and say which in the report.
- SNAP `drag`: one posted-event gesture with no mouse-up in between: press a tab in window A, pull it down out of A, move over window B's bar, slide 2 slots right inside B, pull out of B, move over A's bar at index 0, release. Lines:
  - `DRAG chain attachB=true floatingHiddenInB=true selectedInB=true reorderInB=2`
  - `DRAG chain detachB=true bRestoredSelection=true`
  - `DRAG chain endA index=0 hosts=0 canvases=0 ok=true`
  - In a second gesture, press Esc while the tab is attached to B: `DRAG chain-cancel restored=true index=<original> window=A`.
- [ ] **Step 1:** Machine tests (red), then BUILD.
- [ ] **Step 2:** Implement the machine. TEST TabDragMachineTests.
- [ ] **Step 3:** Add the SNAP step (red), then implement the controller. BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=drag`. The new lines must be as listed. The existing `DRAG`, `PROBE titlebar-drag tab=false empty=true` and `PROBE drag-merge-start … ok=true` lines stay unchanged, or are updated only where behavior 6 replaces them (list each one in the report).
- [ ] **Step 4:** SNAP `INKNOTE_SNAPSHOT_ONLY=tabanim`: Task 2's lines are unchanged.
- [ ] **Step 5:** Commit `feat(tabs): tear out, join another bar and keep sorting in one drag`.

### Task 4: Tab search

**Files:**
- Create `Sources/InkNoteCore/Tabs/TabSearch.swift` and `Sources/InkNoteCore/Tabs/RecentlyClosed.swift`.
- Create `Tests/InkNoteCoreTests/TabSearchTests.swift` and `Tests/InkNoteCoreTests/RecentlyClosedStoreTests.swift`.
- Modify `Sources/InkNoteCore/Tabs/TabBarGeometry.swift` and `Tests/InkNoteCoreTests/TabBarGeometryTests.swift`.
- Create `Sources/InkNote/Tabs/TabSearchModel.swift` (popover state) and `Sources/InkNote/Tabs/TabSearchView.swift` (button + popover content).
- Modify:
  - `Sources/InkNote/Tabs/TabBarView.swift`: remove `overflowMenu` and `OverflowMenuItem`, add the search button, and update the header comment.
  - `Sources/InkNote/Windows/TabModel.swift`: add `notebookID`.
  - `Sources/InkNote/Windows/InkWindowController.swift`: add `tabSearch`, and record closes.
  - `Sources/InkNote/Windows/WindowManager.swift`: add `recentlyClosed`, `openTabItems(now:)` and `reopenClosed(_:in:)`.
  - `Sources/InkNote/Windows/TabDragController.swift`: `begin` closes the popover.
  - `Sources/InkNote/App/InkNoteApp.swift`: add the menu item.
  - `Sources/InkNote/App/SnapshotDriver.swift`: add scene `tabsearch`, run by `shouldRun("tabsearch")`, and add it to the scene list in the header comment.

**Behavior:** Design behavior 7.

**Codebase facts this task must respect:**
- `InkWindowController.closeTab` and `closeSavableTabs` call `WindowManager.backToLibrary`, which runs `tab.setLibrary()` *before* `removeTab`. By the time the tab is removed, it is a library tab. The closed record (notebook id, title, kind) must be captured before `backToLibrary`, and recorded only after the close succeeds.
- `TabModel.lastViewed` changes only on select and deselect (`InkWindowController.strip.didSet`). The selected tab's value is the time it was selected, so selected tabs are reported as `now`.
- `TabBarGeometry.leadingInset(isFullScreen:trafficLightInset:)` is the single source for the inset. It is used by `InkWindowController.tabBarGeometry(barWidth:slots:)`, `TabDragController.floatingOrigin` (static call), `WindowManager.barHit` (through the geometry) and the `tabs` scene. Grow the inset *there*, not at the call sites, so tear-out and merge math stay consistent.
- The only existing persistence is `UserDefaults` (`TabModel.librarySort`). The closed list stores library notebook ids, so it lives with the library: `library.root/recently-closed.json`.
  - `LibraryStore.reload` only reads entries whose names are UUIDs, so the file is ignored there.
  - SNAP runs stay isolated through `INKNOTE_LIBRARY_ROOT`.

**Produces (core):**
```swift
// TabBarGeometry — remove `overflowButtonWidth`; `viewportWidth` is the whole `avail` (overflow or not); `overflows` stays.
public static let searchButtonWidth: CGFloat = 32
/// (isFullScreen ? fullScreenLeadingInset : trafficLightInset) + searchButtonWidth. The ⌄ button fills the last
/// `searchButtonWidth` points of the inset, so it sits right after the traffic lights (full screen: 12 pt from the edge).
public static func leadingInset(isFullScreen: Bool, trafficLightInset: CGFloat) -> CGFloat

// RecentlyClosed.swift
public struct ClosedTab: Codable, Equatable, Sendable {
    public var notebook: UUID
    public var title: String
    public var kind: NotebookKind
    public var closedAt: Date
    public init(notebook: UUID, title: String, kind: NotebookKind, closedAt: Date)
}
public protocol RecentlyClosedStorage: AnyObject {
    func load() -> Data?
    func save(_ data: Data)
}
/// Atomic write; a missing or unreadable file loads nil.
public final class FileRecentlyClosedStorage: RecentlyClosedStorage { public init(url: URL) }
public final class MemoryRecentlyClosedStorage: RecentlyClosedStorage {
    public private(set) var data: Data?
    public init(data: Data? = nil)
}
@MainActor
public final class RecentlyClosedStore: ObservableObject {
    public static let limit = 10
    /// Most recently closed first, unique by `notebook`, at most `limit`.
    @Published public private(set) var items: [ClosedTab]
    /// Decodes `storage.load()` (JSON `[ClosedTab]`); nil or undecodable → []. Extra items beyond `limit` are dropped.
    public init(storage: RecentlyClosedStorage)
    /// Removes any item with the same notebook, inserts at 0, truncates to `limit`, saves.
    public func record(_ tab: ClosedTab)
    /// Saves only if something was removed.
    public func remove(notebook: UUID)
    public func removeAll()
}

// TabSearch.swift
public enum TabSearch {
    public struct OpenItem: Equatable, Sendable {
        public var id: UUID            // tab id
        public var window: UUID        // InkWindowController.id
        public var title: String
        public var kind: NotebookKind? // nil = library tab
        public var lastViewed: Date
        public init(id: UUID, window: UUID, title: String, kind: NotebookKind?, lastViewed: Date)
    }
    /// Every token of `query` (`LibraryFilter.searchTokens`) must occur in `LibraryFilter.normalize(title)`; blank query
    /// matches all. Sorted by `lastViewed`, newest first; equal dates keep input order.
    public static func open(_ items: [OpenItem], query: String) -> [OpenItem]
    /// Same matching; keeps input order (the store's order).
    public static func closed(_ items: [ClosedTab], query: String) -> [ClosedTab]
    /// nil when count == 0. From nil: +1 → 0, −1 → count − 1. Otherwise current + delta clamped to 0...count − 1 (no wrap).
    public static func movedHighlight(_ current: Int?, by delta: Int, count: Int) -> Int?
    /// now − date < 60 s (or negative) → "vừa xem"; < 1 h → "N phút"; < 24 h → "N giờ"; else "N ngày". N rounds down.
    public static func lastViewedLabel(_ date: Date, now: Date) -> String
}
```

**Produces (app):**
```swift
// TabModel
/// `.opening(id)` → id, `.editor(e)` → `e.id`, `.library` → nil.
var notebookID: UUID? { get }

// WindowManager
static let recentlyClosedFile = "recently-closed.json"
/// FileRecentlyClosedStorage(url: library.root.appendingPathComponent(recentlyClosedFile)), built in `init`.
let recentlyClosed: RecentlyClosedStore
/// `front` first, then the rest of `windows` in order; each window's tabs in strip order. kind: `.library` → nil,
/// `.whiteboard` → .whiteboard, `.notebook` → .notebook. lastViewed: `now` for each window's selected tab, else `tab.lastViewed`.
func openTabItems(now: Date) -> [TabSearch.OpenItem]
/// Not in `library.notebooks` → `controller.selectedTab?.errorMessage = Self.missingNotebookMessage`. Otherwise
/// `openInNewTab(item.notebook, from: controller)`, which already reveals the owner tab when the notebook is open.
/// The item leaves `recentlyClosed` in both cases, except when `libraryBusy?.notebook == item.notebook`: then
/// `openInNewTab` shows the busy message and the item stays.
func reopenClosed(_ item: ClosedTab, in controller: InkWindowController)
static let missingNotebookMessage = "Sổ này không còn trong thư viện."

// InkWindowController
lazy var tabSearch = TabSearchModel(controller: self)
/// nil for a tab with no `notebookID`; closedAt = manager.tabViews.now(). Captured before `backToLibrary` in
/// `closeTab` and in `closeSavableTabs`, passed to `manager.recentlyClosed.record` after `removeTab`.
private func closedRecord(of tab: TabModel) -> ClosedTab?

// TabSearchModel.swift
@MainActor
final class TabSearchModel: ObservableObject {
    /// true → `refresh()`, query = "", highlight = first row (or nil).
    @Published var isOpen = false
    /// Change → `refresh()`, highlight = first row (or nil).
    @Published var query = ""
    @Published var closedExpanded = true
    @Published private(set) var highlight: Int?
    @Published private(set) var openRows: [TabSearch.OpenItem] = []
    @Published private(set) var closedRows: [ClosedTab] = []
    /// Holds `controller` unowned (the controller owns the model).
    init(controller: InkWindowController)
    /// Ignored (stays closed) while `manager.drag.isActive`.
    func toggle()
    /// openRows = TabSearch.open(manager.openTabItems(now:), query); closedRows = TabSearch.closed(recentlyClosed.items, query).
    func refresh()
    /// Over openRows + (closedExpanded ? closedRows : []), with `TabSearch.movedHighlight`.
    func moveHighlight(_ delta: Int)
    /// The highlighted open row → `activate`; a closed row → `reopen`.
    func activateHighlighted()
    /// isOpen = false, then manager.reveal(tabID: id).
    func activate(openTab id: UUID)
    /// manager.controller(containing: id)?.closeTabFromCommand(id), then refresh(); the popover stays open.
    func close(openTab id: UUID)
    /// isOpen = false, then manager.reopenClosed(item, in: controller).
    func reopen(_ item: ClosedTab)
}
```
- While `isOpen`, `refresh()` also runs on the next main-queue turn after any of these: `manager.recentlyClosed.$items`, every window's `$strip`, or `manager.menu.objectWillChange` (the window list or front window changed). Changes are coalesced. The subscriptions are dropped on close.

**UI:**
- `TabBarView.bar`:
  - Delete the `if g.overflows { overflowMenu … }` block, `overflowMenu(_:)` and `OverflowMenuItem`.
  - Add `TabSearchButton(model: controller.tabSearch)` at `.position(x: g.leadingInset - TabBarGeometry.searchButtonWidth / 2, y: Self.rowMidY)`. It goes *after* the leading `WindowDragArea` in the `ZStack`, so the drag area does not swallow its clicks.
  - It is a separate view with `@ObservedObject var model`, so typing re-renders only the popover, not the bar.
- `TabSearchButton`: `IconButton(symbol: "chevron.down", size: 28, help: "Tìm tab (⇧⌘A)") { model.toggle() }` with `.popover(isPresented: $model.isOpen, arrowEdge: .bottom) { TabSearchView(model: model) }`.
- `TabSearchView`, 360 pt wide, list area up to 420 pt tall and scrolling:
  - Field: `TextField("Tìm tab", text: $model.query)`, focused on open, with trailing "⇧⌘A" in `Theme.textTertiary`. Use `.onKeyPress` for ↑/↓ (`moveHighlight(∓1)`) and Return (`activateHighlighted()`). Esc uses the popover's own cancel.
  - Section headers "Tab đang mở" and "Đã đóng gần đây": `Theme.Fonts.caption`, `Theme.textSecondary`. The second header is a button with `chevron.down` / `chevron.right` that toggles `closedExpanded`. It is hidden when `closedRows` is empty.
  - Rows:
    - The icon is `TabModel.Kind.symbol` for the mapped kind (nil → `.library`).
    - The title uses `Theme.Fonts.body` and `Theme.textPrimary`, truncated at the tail.
    - The subtitle is `TabSearch.lastViewedLabel(lastViewed or closedAt, now: Date())`, in `Theme.Fonts.caption` and `Theme.textSecondary`.
    - The highlight is `Theme.accentSoft` and hover is `Theme.hover`. Hovering also sets the highlight.
    - Open rows show `IconButton(symbol: "xmark", size: 20, help: "Đóng tab")` on hover. Clicking a row runs `activate` or `reopen`.
  - Both sections empty for a non-blank query: "Không có tab nào khớp", in `Theme.textSecondary`.
  - Background `Theme.surfaceElevated`, dividers `Theme.hairline`.
- `InkNoteCommands`, in `CommandGroup(before: .windowList)` after "Tab trước": `Button("Tìm tab") { manager.ensureFront().tabSearch.toggle() }.keyboardShortcut("a", modifiers: [.command, .shift])`.
- `TabDragController.begin`: set `source.tabSearch.isOpen = false` before anything else.

**New UI strings (the only exception to "No new UI strings"):**
- "Tìm tab", "Tìm tab (⇧⌘A)", "⇧⌘A"
- "Tab đang mở", "Đã đóng gần đây", "Không có tab nào khớp"
- "vừa xem", "N phút", "N giờ", "N ngày"
- "Sổ này không còn trong thư viện."
- "Đóng tab" already exists; reuse it.

**Tests (core):**
- `TabBarGeometryTests`. The helper `g(_:_:)` keeps a raw `leadingInset: 78`.
  - `testTenTabsAt1280Overflow`: `viewportWidth` 1162 → **1194**. `tabWidth` 120, `contentWidth` 1232 and `overflows` true are unchanged.
  - `testRevealAndClampOffset`: `revealOffset(for: 9, current: 0)` 38 → **6**, and `clampedOffset(500)` 70 → **38**. `revealOffset(for: 0, current: 70)` stays 0, and `clampedOffset(-5)` stays 0.
  - `testFullScreenInset`: `leadingInset(isFullScreen: true, trafficLightInset: 78)` → **44**, and `false` → **110**.
  - New `testOverflowUsesWholeBarWidth`: `g(1280, 10).viewportWidth == 1280 - 78 - TabBarGeometry.trailingPadding`.
  - New `testSearchButtonInsetNarrowsTabs`: `TabBarGeometry(barWidth: 1280, leadingInset: TabBarGeometry.leadingInset(isFullScreen: false, trafficLightInset: 78), slots: 8).tabWidth == 141.25` (accuracy 0.001).
  - Every other existing test is unchanged.
- `TabSearchTests`. Fixture: `now = Date(timeIntervalSinceReferenceDate: 10_000)`, windows `w1` and `w2`, and these items in input order:
  - `a` "Ghi chép viết tay" (w1, .notebook, now−100)
  - `b` "Thư viện" (w1, nil, now−10)
  - `c` "Bảng trắng 50k nét" (w2, .whiteboard, now−10)
  - `d` "Giáo trình mẫu (300 trang)" (w2, .notebook, now−500)
  - `testBlankQueryListsAllMostRecentFirst`: `open(items, query: "")` ids → `[b, c, a, d]`. Same for `"   "`.
  - `testQueryIgnoresCaseAndDiacritics`: `"GHI CHEP"` → `[a]`; `"bang trang"` → `[c]`; `"tay ghi"` → `[a]`; `"THƯ VIỆN"` → `[b]`.
  - `testQueryWithNoMatchIsEmpty`: `"xyz"` → `[]`.
  - `testOpenListSpansWindows`: `Set(open(items, query: "").map(\.window)) == [w1, w2]`.
  - `testClosedFilterKeepsStoreOrder`: closed items `[k1 "Ghi chép viết tay", k2 "Giáo trình mẫu (300 trang)", k3 "Ghi nhớ"]`. `"ghi"` → `[k1, k3]`, and `""` → `[k1, k2, k3]`.
  - `testMovedHighlight`, as `(current, delta, count) → result`:
    - `(nil, 1, 3) → 0`, `(nil, -1, 3) → 2`, `(0, -1, 3) → 0`, `(1, 1, 3) → 2`
    - `(2, 1, 3) → 2`, `(5, -1, 3) → 2`, `(0, 1, 0) → nil`
  - `testLastViewedLabel`, as `now − date` in seconds → label:
    - 0 → "vừa xem", 59 → "vừa xem", −30 → "vừa xem"
    - 60 → "1 phút", 310 → "5 phút", 3599 → "59 phút"
    - 3600 → "1 giờ", 86399 → "23 giờ"
    - 86400 → "1 ngày", 259200 → "3 ngày"
- `RecentlyClosedStoreTests` (`@MainActor`). Use fixed ids `id(n) = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!` and `closedAt = Date(timeIntervalSinceReferenceDate: 1000 + n)`.
  - `testRecordPutsMostRecentFirst`: record 1, 2, 3 → notebooks `[id(3), id(2), id(1)]`.
  - `testRecordSameNotebookMovesToFrontWithoutDuplicate`: record 1 "A", 2 "B", then 1 "A2" → `[id(1), id(2)]`, and `items[0].title == "A2"`.
  - `testKeepsOnlyTenMostRecent`: record 1…12 → count 10, first `id(12)`, last `id(3)`.
  - `testRemoveDropsOnlyThatNotebook`: record 1, 2, 3, then `remove(notebook: id(2))` → `[id(3), id(1)]`. `remove(notebook: id(9))` leaves it unchanged.
  - `testReloadsWhatWasSaved`: one `MemoryRecentlyClosedStorage`. Store 1 records 1 (`.whiteboard`) and 2. Then `RecentlyClosedStore(storage: same).items == store1.items`.
  - `testUnreadableDataStartsEmpty`: `MemoryRecentlyClosedStorage(data: Data("nope".utf8))` → `items == []`.
  - `testFileStorageRoundTrip`: `url = tempDir("closed").appendingPathComponent("recently-closed.json")`. `FileRecentlyClosedStorage(url:).load() == nil` at first. Record 1 through one store; a new store over a new `FileRecentlyClosedStorage(url: url)` has equal items.
  - `testRemoveAllClearsAndSaves`: record 1, `removeAll()` → `[]`, and a reloaded store → `[]`.

**Scene `tabsearch`** (`INKNOTE_SNAPSHOT_ONLY=tabsearch`, sample library):
- Setup:
  - `manager.recentlyClosed.removeAll()`. The file in `samplelib` survives runs.
  - Window A = `manager.windows.first`, with its library tab plus "Ghi chép viết tay" opened in a new tab. Window B = `manager.newWindow()`, with "Bảng trắng 50k nét" opened in its tab. Wait for both editors, as `tabsScene.openInNewTab` does.
  - Finish with `manager.reveal(tabID: <A's library tab>)`.
- Find the popover window with `NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }`. Capture it with `capture(_:dir:window:)`.
- Keys are `NSEvent.keyEvent` events posted to the popover's window number: ↓ 125, ↑ 126, Return 36, Esc 53.
- Wait about 0.4 s after each action.

| Step | Action | Expected line |
|---|---|---|
| `shortcut` | ⇧⌘A through `NSApp.mainMenu?.performKeyEquivalent` (keyCode 0, as `MenuProbe` does) | `TABSEARCH shortcut handled=true open=true` |
| `open` | read `A.tabSearch`; capture `tabsearch-empty.png` | `TABSEARCH open rows=3 windows=2 first=Thư viện closed=0` |
| `filter` | `query = "GHI CHEP"`; capture `tabsearch-filtered.png` | `TABSEARCH filter rows=1 title=Ghi chép viết tay highlight=0` |
| `keys` | `query = ""`, ↓, ↑, Esc | `TABSEARCH keys down=1 up=0 esc-closed=true` |
| `activate` | ⇧⌘A, `query = "bang trang"`, Return | `TABSEARCH activate front=B selected=Bảng trắng 50k nét open=false` |
| `close-x` | `manager.reveal` A's library tab, ⇧⌘A, `close(openTab:)` on the "Ghi chép viết tay" row | `TABSEARCH close-x closed=true tabsA=1 rows=2 open=true` |
| `recent` | read `manager.recentlyClosed` and a fresh `RecentlyClosedStore` over the same file; capture `tabsearch-closed.png` (section expanded) | `TABSEARCH recent count=1 first=Ghi chép viết tay persisted=true` |
| `reopen` | `reopen(closedRows[0])`, then wait for the editor | `TABSEARCH reopen window=A selected=Ghi chép viết tay tabsA=2 listed=false open=false` |
| `reopen-open` | `record` a `ClosedTab` for the board (open in B), then reopen it from A | `TABSEARCH reopen-open front=B tabsA=2 tabsB=1 listed=false` |
| `reopen-missing` | `record` a `ClosedTab` with a fresh `UUID()`, then reopen it from A (clear the error afterwards) | `TABSEARCH reopen-missing tabsA=2 listed=false error=true` |
| `drag` | ⇧⌘A in A, then `press(A, tabCenter(A, 0))` and a mouse-up at the same point | `TABSEARCH drag-start open=false` |
| `inset` | `A.tabBarGeometry.leadingInset`, then `toggleFullScreen`, wait 2 s, read it again, toggle back | `TABSEARCH inset normal=110 fullscreen=44` |

- Clean up at the end: close B and the reopened tab.

- [ ] **Step 1:** Write the core tests above (red), then BUILD. Expect failures for the missing `TabSearch`, `ClosedTab`, `RecentlyClosedStore`, `FileRecentlyClosedStorage`, `MemoryRecentlyClosedStorage` and `searchButtonWidth`, and for the changed values.
- [ ] **Step 2:** Implement `TabSearch.swift`, `RecentlyClosed.swift` and the `TabBarGeometry` change. BUILD (no errors from `overflowButtonWidth`: `TabBarView` is its only user, so delete that block now). Then run, expecting each output:
  - TEST `TabBarGeometryTests` → `Executed 21 tests, with 0 failures`
  - TEST `TabSearchTests` → `Executed 7 tests, with 0 failures`
  - TEST `RecentlyClosedStoreTests` → `Executed 8 tests, with 0 failures`
- [ ] **Step 3:** Implement the app side: `notebookID`, `closedRecord(of:)` in both close paths, the `WindowManager` members, `TabSearchModel`, `TabSearchButton` / `TabSearchView`, the menu item and the `begin` change. BUILD.
- [ ] **Step 4:** Add scene `tabsearch`. BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=tabsearch` (run `grep '^TABSEARCH' $S/snap.log`).
  - Every line must match the table exactly.
  - `ls $S/snap` shows `tabsearch-empty.png`, `tabsearch-filtered.png` and `tabsearch-closed.png`.
  - Read the three PNGs. Check:
    - the field with its hint, both section headers and the kind icons
    - `Theme` colors, legible in the current appearance
    - no ▾ at the trailing edge of the bar
    - the ⌄ just right of the traffic lights, not overlapping them or the first tab
- [ ] **Step 5:** Commit `feat(tabs): tab search with open and recently closed tabs`. Use explicit paths: the 6 created files and the 9 modified files above.

**Review focus:**
- **Deleted notebook:** a closed tab whose notebook was deleted must not open an empty or `.failed` tab. It shows `missingNotebookMessage` and leaves the list. A notebook deleted *while* it is listed is the same case.
- **Already open:** reopening a notebook that is already open (in any window, including a floating or minimized one) focuses that tab through `reveal`. It adds no second tab and no `registry` conflict, and the item still leaves the list.
- **Empty query:** a blank or whitespace query lists everything and highlights row 0. A query matching nothing shows the empty text with `highlight == nil`, and Return then does nothing.
- **Drag while open:** the popover is closed by `TabDragController.begin`, and `toggle()` is refused while `drag.isActive`. During an attach or detach, a window can lose its last tab or close (the floating window). The model's `unowned controller` must never outlive its window, so drop subscriptions on close.
- **Full-screen inset:** `leadingInset` is 44 in full screen and 110 otherwise. `TabDragController.floatingOrigin`, `barHit`, `begin`'s grab math and the snapshot `tabCenter` helpers all read it, so tear-out and merge points shift by 32 pt together. The `drag` and `tabanim` scenes are not rerun (test-only-this-part rule). Their "lead" points use `leadingInset / 2` (now 55 pt, still left of the tabs), so the reviewer checks them by reading.
- **Close-path recording:** `closeTab`, `closeOtherTabs`, `closeTabsRight` (through `closeTab`), and window close through `closeSavableTabs` record the tab. A tab whose save failed is *not* recorded, `takeTab` (a move) is not recorded, and quit (`shouldTerminate`) is not recorded. Recording happens before `backToLibrary` changes the content.
