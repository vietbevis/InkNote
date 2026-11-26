# Keep tab views alive — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every tab keeps its own `NSHostingView`. Switching tabs hides one view and shows another, so nothing is rebuilt or reloaded. A background tab's view is discarded after 10 minutes unselected, when more than 6 tabs app-wide hold views (least recently viewed first), or under memory pressure. Discarding keeps the `NotebookEditor`. A view moves with its tab between windows, and a background tab never presents or takes the keyboard.

**Architecture:**
- **Policy.** `TabViewRetention` in `InkNoteCore/Tabs/` is pure and unit-tested. Given the live tabs (selected, busy, last viewed) and `now`, it answers which views to discard and when to check again. `TabViewKeeper` (app, owned by `WindowManager`) feeds it, runs a one-shot `Timer` and a `DispatchSource.makeMemoryPressureSource`, and asks controllers to discard.
- **Hosting.** A `TabViewHost` holds a tab's `NSHostingView` and is stored on the `TabModel`, so it travels with the tab through `takeTab`/`insertTab`/`newWindow(tabs:)`. Each `InkWindowController` owns a plain `tabLayer: NSView`. `WindowRootView` keeps its `ZStack`, but the old `switch` becomes `TabLayerView` (an `NSViewRepresentable` that returns `tabLayer`). The floating snapshot and `TabBarView` stay above it in the same `ZStack`, so the bar overlay, cut-out and hit-testing behave exactly as today.
- **Background tabs stay quiet.** Hidden means `isHidden = true` in the same window. Presentations are gated on `\.tabIsSelected`, and first responder moves out on hide.

**Tech Stack:** Swift 5.9, SwiftPM, macOS 14, SwiftUI + AppKit (`NSHostingView`, `NSViewRepresentable`, `DispatchSource`), Combine, XCTest. No dependencies.

**Spec:** docs/superpowers/specs/2026-11-26-custom-tabs-design.md. The binding sections are "### View của tab: giữ sống, giải phóng khi lâu không xem (sửa đổi 2026-11-27)" and "### Vị trí xem khi dựng lại view", plus "### Kéo tab" and "### Đóng và lưu" where they touch views.

## Global Constraints

- macOS 14, Swift 5.9, SwiftPM, no dependencies. `ObservableObject`/`@Published` like the rest of the code; never `@Observable`.
- Spec values: idle limit **10 phút** = `600` s; cap **6** tabs holding views app-wide (selected tabs count); memory pressure = `.warning` and `.critical` → discard every background view. Both constants live only in `TabViewRetention.defaultIdleLimit` / `.defaultMaxLiveViews`.
- Invariants:
  - The selected tab of any window, minimized or floating included, is never discarded. A busy tab (`TabModel.isBusy`) is never discarded either.
  - Discarding never closes the editor, never saves on its own, and never touches `OpenNotebookRegistry`.
  - Moving a tab between windows never builds a new host or canvas.
  - Only the selected tab's host is visible, holds first responder, and presents sheets, alerts, dialogs and popovers.
  - Changing the front window or minimizing one builds nothing.
- No new UI strings. Theme tokens only. Light and dark both still checked on `tabs` snapshots.
- Process:
  - `S=/private/tmp/claude-501/-Volumes-Data-Documents-InkNote/89ced170-ceaa-4f91-90b2-08ca8e53ba95/scratchpad` holds all logs.
  - **BUILD** = `swift build --build-tests > $S/build.log 2>&1; tail -5 $S/build.log`. Pass: ends with `Build complete!`.
  - **TEST X** = `swift test --skip-build --filter X > $S/test.log 2>&1; tail -15 $S/test.log`. Pass: `Executed N tests, with 0 failures`. Per cluster only; the full suite runs once, in Task 5.
  - **SNAP [VARS]** = `[ -d $S/samplelib ] || .build/debug/InkNote --generate-samples $S/samplelib > $S/samples.log 2>&1; rm -rf $S/snap; env INKNOTE_LIBRARY_ROOT=$S/samplelib INKNOTE_SNAPSHOT_DIR=$S/snap VARS .build/debug/InkNote > $S/snap.log 2>&1; ls $S/snap; grep -E '^(TABS|MENU|PROBE|DRAG|TERM|SWITCH)' $S/snap.log | tail -40`, then Read only the PNGs the step names. Scene log lines use `print(...)` + `fflush(stdout)` (the existing `emit`), never `NSLog`.
  - UI-only tasks verify with BUILD + SNAP. Never run two builds, or a build and SNAP, at once.
  - Red step: a compile error counts for a brand-new type. A change to existing behavior needs a failing assertion, which for UI tasks is a SNAP `PROBE` line showing the wrong value before the fix.
  - One commit per task, conventional style (`feat(tabs): …`), no attribution lines, explicit paths, never `.codegraph/`.

## Review Focus

1. **Memory with 6 heavy tabs (the 300-page PDF sample among them).** Expected: a hidden notebook canvas keeps only the page views it already had (≤ 16 live + pool 6) and starts no new work, live hosts never exceed 6, and memory pressure drops every background host so the footprint does not grow. Tests: Task 1 `testCapDiscardsLeastRecentlyViewedFirst`; Task 4 `PROBE keep-cap live=6` and `PROBE keep-pressure` (`after<=before`).
2. **Hidden views still doing work.** Covers an editor that publishes while its tab is hidden (a stroke added, a window resize) and front/drag publishes re-rendering every tab. Expected: no build, no tile render for a hidden whiteboard, and no `TabContentView` body runs on front changes. Tests: Task 3 `PROBE keep-hidden-work tiles=0 hosts=0 canvases=0`; Task 5 `PROBE keep-front … bodies=0`.
3. **Keyboard focus or menu commands reaching a hidden tab.** Covers a canvas or text box as first responder, the library search field (field editor), and menu items after a front change. Expected: switching away commits typing and leaves nothing of the hidden tab as first responder, switching back restores the canvas, and menus follow the front window's selected tab. Tests: Task 3 `PROBE keep-focus hidden=false restored=true` and `PROBE keep-focus-search hidden=false`; Task 5 `PROBE keep-menu editorFront=true libraryFront=false`.
4. **A discard racing a save, a close or a reselect.** Expected: the view position and board camera are written by the canvas `detach()` before the host leaves the window. Reselecting while a discard is pending revives the host without a rebuild. Closing a tab with a pending discard tears it down once, and busy tabs are skipped. Tests: Task 1 `testCapNeverDropsSelectedOrBusy`; Task 4 `PROBE keep-rebuild … restored=true`, `PROBE keep-revive hosts=0 canvases=0 live=true` and `PROBE keep-discard-close hostRemoved=true closed=true`.
5. **A tab closing while hidden.** Expected: its notebook is saved and closed, the registry entry is gone, the host is removed and released (the `TabModel` ↔ host cycle is broken), and the selection is unchanged. Test: Task 2 `PROBE keep-close-hidden hostRemoved=true closed=true released=true freed=true selected=same`.
6. **Busy overlay and "Đang mở" on hidden tabs.** Covers a notebook that finishes opening, or fails to open, in a tab that is not selected. Expected: a never-selected tab builds nothing until selected, and a failed open's "Có lỗi" waits until the tab is selected and then shows once. Tests: Task 3 `PROBE keep-open-hidden editor=true hosts=0 canvases=0 sheet=false` and `PROBE keep-open-fail hidden=false shown=true`.

## Decisions

1. **Policy in Core** (`TabViewRetention`) is a value type with an injected `now: Date`. The app's `TabViewKeeper` holds `var now: () -> Date` and a replaceable `retention` for DEBUG scenes.
2. **Hosting.** Per-tab `NSHostingView`s live in a controller-owned `tabLayer`, which is embedded in `WindowRootView` through `TabLayerView`. The tab bar and the floating snapshot stay in the root `ZStack` above it. While `floatingSnapshot != nil`, the selected host is hidden under the snapshot (it is already attached to the floating window), and it is unhidden on land. "Hidden" is `isHidden` rather than removal from the window: layers keep their contents, so showing is instant and does not fire `onDisappear`/`viewDidMoveToWindow`.
3. **Gating.** `TabHostRoot` injects `\.tabIsSelected`. Every presentation in a tab's tree uses `Binding<Bool>.whenSelected(_:)`: its getter is false while hidden, and its setter is ignored while hidden, so a message that arrives in the background waits and then shows on reselect. `hide()` commits text editing (`endAllTextEditing()`, as the spec's "chốt chữ đang nhập") and moves first responder out. `show()` restores the saved responder.
4. **Moving** needs no drag-code changes. The host is on `TabModel`, and `insertTab` and `InkWindowController.init` re-parent any existing host into their `tabLayer`.
5. **Probe** `ViewBuildProbe` (DEBUG) counts host creations, canvas `makeNSView`s, `TabContentView` bodies and hidden-whiteboard tile updates. The new SNAP scene `keep` (`PROBE keep-*` lines) proves the behaviors.
6. **Front re-render.** Today a `front` change does **not** rebuild anything, because `.id(tab.id)` and `.id(editor.id)` are stable. It does re-run every window's `TabContentView`/`LibraryView` body and `updateNSView`, because `WindowManager.objectWillChange` fires on `front`, `windows`, every change of the front controller (including tab-bar `scrollOffset` and `dragVisual` at drag rate) and its selected tab. With kept-alive tabs that multiplies, and the fix is cheap: Task 5 moves that forwarding to a `MenuTarget` that only `InkNoteCommands` observes.

---

### Task 1: `TabViewRetention` — which views to discard

**Files:**
- Create: `Sources/InkNoteCore/Tabs/TabViewRetention.swift`
- Test: `Tests/InkNoteCoreTests/TabViewRetentionTests.swift`

**Interfaces:**
- Produces:
```swift
public struct TabViewRetention: Equatable, Sendable {
    public static let defaultIdleLimit: TimeInterval = 600     // 10 phút
    public static let defaultMaxLiveViews = 6
    public struct Entry: Equatable, Sendable {
        public var id: UUID
        public var isSelected: Bool      // selected in its window (any window, minimized or floating included)
        public var isBusy: Bool          // editor importing/exporting: kept like a selected tab
        public var lastViewed: Date      // last select or deselect of this tab
        public init(id: UUID, isSelected: Bool, isBusy: Bool = false, lastViewed: Date)
    }
    public var idleLimit: TimeInterval
    public var maxLiveViews: Int
    public init(idleLimit: TimeInterval = defaultIdleLimit, maxLiveViews: Int = defaultMaxLiveViews)
    /// `live` = tabs holding a view. Idle background tabs (now − lastViewed ≥ idleLimit), then, while the remaining
    /// count (selected tabs included) > maxLiveViews, the least recently viewed background tabs. Oldest first; ties keep input order.
    public func discards(among live: [Entry], now: Date) -> [UUID]
    /// Every background (not selected, not busy) entry, oldest first.
    public func pressureDiscards(among live: [Entry]) -> [UUID]
    /// Earliest lastViewed + idleLimit over background entries; nil when there are none.
    public func nextCheck(among live: [Entry], now: Date) -> Date?
}
```

- [ ] **Step 1: Write the failing tests.** Fixtures: `now = Date(timeIntervalSinceReferenceDate: 1_000_000)`, and a helper `e(_ n: Int, selected: Bool = false, busy: Bool = false, ago: TimeInterval) -> Entry` with a fixed `UUID` per `n` and `lastViewed = now - ago`.
```swift
func testDefaultsAreTenMinutesAndSixTabs()        // 600, 6; TabViewRetention() uses them
func testSelectedTabsAreNeverDiscarded()          // [e(1,selected,ago 3600), e(2,selected,ago 3600)] → discards [], pressureDiscards []
func testIdleLimitIsInclusive()                   // [e(1, ago 600)] → [id1]; [e(1, ago 599)] → []
func testCapDiscardsLeastRecentlyViewedFirst()    // e(0,selected,ago 0) + e(1…7, ago n) → [id7, id6]
func testIdleDiscardsCountTowardCap()             // e(0,selected) + e(1…5, ago n) + e(6, ago 700) → [id6]
func testCapNeverDropsSelectedOrBusy()            // 7 selected + e(8,busy,ago 900) → []; 7 selected + e(8, ago 1) → [id8]
func testPressureDiscardsEveryBackgroundTabOldestFirst() // e(0,selected), e(1,ago 5), e(2,ago 50), e(3,busy,ago 9) → [id2, id1]
func testNextCheckIsEarliestBackgroundDeadline()  // e(0,selected,ago 10_000), e(1,ago 100), e(2,ago 500) → now + 100; only selected/busy → nil
func testEmptyInputIsSafe()                       // [] → [], [], nil
```
- [ ] **Step 2: BUILD.** Expected: fails, `TabViewRetention` is missing.
- [ ] **Step 3: Implement `TabViewRetention`** with the signatures above.
- [ ] **Step 4: BUILD, then TEST TabViewRetentionTests.** Expected: 9 tests, 0 failures.
- [ ] **Step 5: Commit** `feat(tabs): pure retention policy for tab views`.

---

### Task 2: One hosting view per tab, kept across switches and moves

**Files:**
- Create: `Sources/InkNote/Windows/TabViewHost.swift` (`TabViewContext`, `TabViewHost`, `TabHostRoot`, `TabLayerView`)
- Create: `Sources/InkNote/App/ViewBuildProbe.swift` (`#if DEBUG`)
- Modify: `Sources/InkNote/Windows/WindowRootView.swift:23-36`. In the `ZStack`, replace the `if/else` with `TabLayerView(layer: controller.tabLayer)`, then `if let snapshot { FloatingSnapshotView(…) }`, then `TabBarView`. In `TabContentView.body`, the DEBUG probe adds `bodies += 1`.
- Modify: `Sources/InkNote/Windows/TabModel.swift` (`var view: TabViewHost?`)
- Modify: `Sources/InkNote/Windows/InkWindowController.swift` (`tabLayer`, `init`, `strip` didSet, `floatingSnapshot` didSet, `insertTab`, `insertTabAfterSelected`, `removeTab`, `selectedContentView`)
- Modify: `Sources/InkNote/Canvas/NotebookCanvas.swift:109` and `Sources/InkNote/Whiteboard/WhiteboardView.swift:13`. The DEBUG probe adds `canvases += 1` in each `makeNSView`.
- Modify: `Sources/InkNote/Windows/TabDragController.swift:210` (doc comment of `land`: the content is shown again, not rebuilt)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (the `switchScene` walker, the canvas walker at :759, `windowsScene`, `dragScene`, the new `keepScene`), `Sources/InkNote/App/ScrollBench.swift:85`, `Sources/InkNote/App/BoardPanBench.swift:123`. All view-tree walks start at `selectedContentView`, not `window.contentView`, so hidden tabs are never found.

**Interfaces:**
- Produces:
```swift
// TabModel
var view: TabViewHost?                     // not @Published; travels with the tab
// TabViewHost.swift
@MainActor final class TabViewContext: ObservableObject {
    @Published var isSelected = false
    @Published var isLive = true           // false → TabHostRoot renders nothing (SwiftUI dismantles the canvas)
    weak var window: NSWindow? { willSet { objectWillChange.send() } }
}
@MainActor final class TabViewHost {
    let context: TabViewContext
    let hostingView: NSHostingView<TabHostRoot>   // sizingOptions = [], autoresizingMask [.width, .height]
    init(tab: TabModel, manager: WindowManager)   // DEBUG: ViewBuildProbe.hosts += 1
    func attach(to layer: NSView, in window: NSWindow)  // addSubview if superview !== layer (moves windows), frame = layer.bounds, context.window = window
    func show()                                   // isHidden = false, context.isSelected = true
    func hide()                                   // isHidden = true, context.isSelected = false
    func tearDown()                               // closing the tab: context.isLive = false, removeFromSuperview
}
struct TabHostRoot: View {   // let tab, let manager, @ObservedObject var context
    // if context.isLive: TabContentView(tab:) .environmentObject(manager) .environmentObject(manager.library)
    //   .tint(Theme.accent) .environment(\.hostWindow, context.window)
}
struct TabLayerView: NSViewRepresentable { let layer: NSView }   // makeNSView returns `layer`; updateNSView does nothing
// InkWindowController
let tabLayer: NSView
var selectedContentView: NSView? { selectedTab?.view?.hostingView }
// ViewBuildProbe.swift (DEBUG)
@MainActor enum ViewBuildProbe { static var hosts = 0, canvases = 0, bodies = 0 }
```
- Controller behavior:
  - **Selection change** (`strip` didSet, next to `watchTitle`): the old tab, if still in `tabs`, gets `view?.hide()`. The new selected tab gets `view ?? TabViewHost(tab:manager:)` (stored on the tab), then `attach(to: tabLayer, in: window)`, then `show()`.
  - **`init`:** attach every tab's existing host hidden, then show the selected one.
  - **`insertTab` / `insertTabAfterSelected`:** before the strip changes, attach an existing host hidden. The didSet then shows it if the tab is selected.
  - **`floatingSnapshot` didSet,** and right after any `show()`: `selectedTab?.view?.hostingView.isHidden = floatingSnapshot != nil`.
  - **`removeTab`:** after the strip removal, `view?.tearDown()` and `view = nil`.
  - **`takeTab`** is unchanged. The didSet hides the leaving tab, and the next `attach` moves its host.

- [ ] **Step 1: Add the probe and the `keep` scene's first steps** (`keepScene(manager:)`, run by `if shouldRun("keep")` after `drag`). Setup in window 1: the library tab L, tab A with the notebook whose title contains "300", and tab B with the whiteboard. Each is opened with `insertTabAfterSelected` + `manager.open`, waiting for the editor. Counters are reset before each measured action. Lines:
  - `PROBE keep-switch hosts=0 canvases=0 page=P before=P ms=M`. Select A, `goToPage(5)`, wait 2 s, select L, wait 1 s, then select A and measure `page` like `switchScene`. Expected: `M < 100`.
  - `PROBE keep-switch-board hosts=0 canvases=0`. Select B, then A.
  - `PROBE keep-front hosts=0 canvases=0 bodies=N`. `w2 = manager.newWindow(cascadeFrom: c1)`, wait 1 s, reset, bring c1 then w2 to the front, `w2.window.miniaturize`, wait 1.5 s, `deminiaturize`, wait 1.5 s. `bodies` is informational until Task 5.
  - `PROBE windows-move sameHost=true hosts=0 canvases=0`. In `windowsScene`, around `moveTabToNewWindow`, compare `ObjectIdentifier` of `tab.view` before and after.
  - `PROBE drag-host tearout same=true hosts=0 canvases=0` after the `DRAG tearout` line, and `PROBE drag-host merge same=true hosts=0 canvases=0` after `DRAG merge`. Before the tear-out, `dragScene` selects each of its three tabs once and then restores the selection, so every tab already holds a view.
  - `PROBE keep-close-hidden hostRemoved=true closed=true released=true freed=true selected=same`. This is the last step of the scene. Open the lined notebook in tab C, select C once, select A, then `c1.closeTab(C.id)`. `released` means `registry.owner(of:) == nil`. `freed` means a weak reference to C's old host is nil after 0.5 s.
- [ ] **Step 2: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=keep`.** Expected (red): `keep-switch … canvases=1`, because today's `switch` rebuilds the canvas (`hosts` stays 0 until `TabViewHost` exists).
- [ ] **Step 3: Implement `TabViewHost.swift`, the `TabModel` property and the controller behavior above.** Switch the debug walkers to `selectedContentView`.
- [ ] **Step 4: BUILD, then SNAP for each of `keep`, `switch`, `windows` and `drag`.**
  - `keep`: every `keep-*` line as listed.
  - `switch`: `SWITCH … restored=true` with `ms` below 100.
  - `windows` and `drag`: the `TABS`/`DRAG` lines are the same as before the change, and the new `PROBE` lines read `same=true hosts=0 canvases=0`.
- [ ] **Step 5: SNAP `INKNOTE_SNAPSHOT_ONLY=tabs`.** Read `tabs.png` and `drag-floating.png`. The tab bar, the selected tab's cut-out (with the content background showing through) and the floating snapshot should look as before.
- [ ] **Step 6: Commit** `feat(tabs): keep one hosting view per tab across switches and window moves`.

---

### Task 3: Background tabs stay quiet — presentations, focus, hidden work

**Files:**
- Modify: `Sources/InkNote/Windows/TabViewHost.swift` (`hide`/`show` focus protocol, `\.tabIsSelected`, `Binding.whenSelected`)
- Modify: `Sources/InkNote/Windows/WindowRootView.swift:91-113` (sheet + two alerts)
- Modify: `Sources/InkNote/Views/EditorView.swift:31` (alert), `Sources/InkNote/Views/LibraryView.swift:87,101` (rename alert, delete dialog), `Sources/InkNote/Editor/ShortcutHelp.swift:10` (popover)
- Modify: `Sources/InkNote/Whiteboard/WhiteboardView.swift:316`. `updateTiles` guards `!isHiddenOrHasHiddenAncestor`, and a new `override func viewDidUnhide()` calls `scheduleTileUpdate()`.
- Modify: `Sources/InkNote/App/ViewBuildProbe.swift` (`static var hiddenTileUpdates = 0`, incremented in `updateTiles` past its guard when `isHiddenOrHasHiddenAncestor`)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`keepScene` steps, inserted before `keep-close-hidden`)

**Interfaces:**
- Consumes: `TabViewHost`, `TabViewContext.isSelected` (Task 2).
- Produces:
```swift
extension EnvironmentValues { var tabIsSelected: Bool }        // default true; TabHostRoot injects context.isSelected
extension Binding where Value == Bool {
    /// get: wrappedValue && selected. set: forwarded only while selected (a dismissal caused by hiding keeps the value pending).
    func whenSelected(_ selected: Bool) -> Binding<Bool>
}
// TabViewHost
func hide()   // 1. tab.editor?.endAllTextEditing()  2. if window.firstResponder belongs to hostingView: remember its owning view
              //    (weak), window.makeFirstResponder(nil)  3. isHidden = true, context.isSelected = false
func show()   // isHidden = false, context.isSelected = true; remembered view still under hostingView and accepting → makeFirstResponder(it)
private func owningView(of responder: NSResponder?) -> NSView?   // NSView itself, or for a field editor (NSTextView.isFieldEditor) its delegate as NSView
```

- [ ] **Step 1: Add the scene steps.**
  - `PROBE keep-focus hidden=false restored=true`. Select A, find a `PageCanvasView` under `selectedContentView` and make it first responder, then select L. `hidden` means the first responder's owning view is under A's host. Select A again. `restored` means the first responder is that same canvas.
  - `PROBE keep-focus-search hidden=false`. Select L and make its search `NSTextField` first responder, then select A.
  - `PROBE keep-alert hidden=false shown=true dismissed=true`. With L selected, set `A.errorMessage = "Thử"` and `B.editor?.errorMessage = "Thử"`, then wait 0.5 s. `hidden` = `attachedSheet != nil`. Select A and wait 0.5 s for `shown`. Press "OK" with `button(titled:in:)` and check `A.errorMessage == nil` for `dismissed`. Then select B, press "OK", and select L.
  - `PROBE keep-hidden-work tiles=0 hosts=0 canvases=0`. With L selected, add a stroke to B's first page, `setContentSize(1100×760)`, then back to 1280×800, and wait 1 s. Then select B, wait 1 s, and `capture("keep-board-after-hidden.png")`.
  - `PROBE keep-open-hidden editor=true hosts=0 canvases=0 sheet=false`. Create tab D with `insertTab(D, at: c1.strip.count, select: false)` and open the lined notebook in it. Wait for the editor, and close D afterwards.
  - `PROBE keep-open-fail hidden=false shown=true`. Create a hidden library tab E and call `manager.open(UUID(), in: E)`, then wait. `hidden` = `attachedSheet != nil`. Select E for `shown`, press "OK", and close E.
- [ ] **Step 2: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=keep`.** Expected (red): `keep-focus hidden=true`, `keep-alert hidden=true` and `keep-hidden-work tiles>0`.
- [ ] **Step 3: Implement** the environment key, `whenSelected`, the focus protocol, the gating of all seven presentations and the whiteboard hidden gate.
- [ ] **Step 4: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=keep`.** Expected: every `keep-*` line as listed. Read `keep-board-after-hidden.png`: the board shows its strokes, with no blank tiles.
- [ ] **Step 5: SNAP `INKNOTE_SNAPSHOT_ONLY=lifecycle`.** Expected: the `TABS close-failed`, `discarded`, `multi-*` and `TERM` lines are unchanged. The "Đóng không lưu" alerts still present, because the failing tab is selected first.
- [ ] **Step 6: Commit** `feat(tabs): background tabs never present, focus or render`.

---

### Task 4: Discard idle, excess and memory-pressured views

**Files:**
- Create: `Sources/InkNote/Windows/TabViewKeeper.swift`
- Modify: `Sources/InkNote/Windows/TabViewHost.swift` (`discard`, `revive`, `isDiscarding`)
- Modify: `Sources/InkNote/Windows/TabModel.swift` (`var lastViewed = Date()`)
- Modify: `Sources/InkNote/Windows/InkWindowController.swift`. On a selection change, set `lastViewed = manager.tabViews.now()` on the old and new tabs, revive a discarding host before `show()`, and call `manager.tabViews.scheduleEvaluation()`. Add `discardView(of:)`.
- Modify: `Sources/InkNote/Windows/WindowManager.swift` (`lazy var tabViews = TabViewKeeper(manager: self)`, touched once in `newWindow` so the pressure source starts with the first window)
- Modify: `Sources/InkNote/App/ViewBuildProbe.swift` (`static func footprintMB() -> Int`: `task_info(TASK_VM_INFO)` `phys_footprint` / 1 MiB)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`keepScene` steps, inserted before `keep-close-hidden`)

**Interfaces:**
- Consumes: `TabViewRetention` (Task 1), `TabViewHost`, `TabModel.view` (Task 2).
- Produces:
```swift
@MainActor final class TabViewKeeper {
    init(manager: WindowManager)          // unowned manager; DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical],
                                          // queue: .main), handler → discardForMemoryPressure(), resumed
    var retention = TabViewRetention()    // DEBUG scenes swap it (e.g. idleLimit: 1)
    var now: () -> Date = Date.init
    func scheduleEvaluation()             // coalesced: one evaluate() on the next main-queue turn
    func evaluate()                       // discards(among: entries, now: now()) → controller(containing:)?.discardView(of:);
                                          // re-arm one-shot Timer at nextCheck (.common mode, tolerance idleLimit / 10)
    func discardForMemoryPressure()       // pressureDiscards(among: entries) → discardView(of:)
    var liveCount: Int                    // tabs whose host exists and is not discarding
}
// entries: manager.windows.flatMap(\.orderedTabs) where view != nil && !view.isDiscarding →
//   Entry(id, isSelected: controller.strip.selected == id, isBusy: tab.isBusy, lastViewed: tab.lastViewed)
// TabViewHost
private(set) var isDiscarding: Bool
func discard(onRemoved: @escaping @MainActor () -> Void)  // isDiscarding = true, context.isLive = false now (SwiftUI dismantles →
                                                          // canvas detach() saves viewPosition / camera while still in the window);
                                                          // next main-queue turn: still discarding → removeFromSuperview, onRemoved()
func revive()                                             // isDiscarding = false, context.isLive = true
// InkWindowController
func discardView(of tabID: UUID)   // no-op if selected, busy or no host; else host.discard { if tab.view === host { tab.view = nil } }
```

- [ ] **Step 1: Add the scene steps.**
  - `PROBE keep-idle hostGone=true editorOpen=true owner=true`. Set `manager.tabViews.retention = TabViewRetention(idleLimit: 1, maxLiveViews: 6)`. Select A (at page 5), record `before`, select L, and wait 2.5 s. `owner` = `registry.owner(of: A's notebook) == A.id`.
  - `PROBE keep-rebuild hosts=1 canvases=1 page=P before=P restored=true`. Reset the counters, select A, and measure as in `keep-switch`. Then set `retention = TabViewRetention()`.
  - `PROBE keep-revive hosts=0 canvases=0 live=true`. Select L, then `c1.discardView(of: A.id)` and `c1.select(A.id)` in the same turn, and wait 0.5 s.
  - `PROBE keep-discard-close hostRemoved=true closed=true`. Select A, then `c1.discardView(of: B.id)` and `c1.closeTab(B.id)` in the same turn, and wait 0.5 s.
  - `PROBE keep-cap live=6 recentKept=true`. Add 7 library tabs to c1, selecting each in turn 0.3 s apart, then wait 0.5 s. `recentKept` means the last 5 of the 7 still hold views (with w2's selected tab, that makes 6).
  - `PROBE keep-pressure live=2 before=X after=Y`. Select A, which rebuilds the heavy view, then select a library tab, wait 1 s and read `footprintMB()`. Call `manager.tabViews.discardForMemoryPressure()`, wait 1 s and read again. `live` equals the number of windows. Expected: `Y <= X`. If not, look for a host still retained after removal.
- [ ] **Step 2: BUILD.** Expected: fails, `TabViewKeeper` is missing (red for the new type).
- [ ] **Step 3: Implement `TabViewKeeper`, discard/revive, `lastViewed`, `discardView(of:)` and the manager wiring.**
- [ ] **Step 4: BUILD, then TEST TabViewRetentionTests, then SNAP `INKNOTE_SNAPSHOT_ONLY=keep`.** Expected: 9 tests with 0 failures, and every `keep-*` line as listed, including the Task 2 and Task 3 lines.
- [ ] **Step 5: Commit** `feat(tabs): discard background tab views after 10 minutes, beyond 6, or under memory pressure`.

---

### Task 5: Menus observe their own target; full verification

**Files:**
- Modify: `Sources/InkNote/Windows/WindowManager.swift:24-29,238-254`
  - Add `let menu = MenuTarget()`.
  - `windows` and `front` lose `@Published` and get `willSet { menu.objectWillChange.send() }`. `front` keeps its `didSet`.
  - `libraryBusy` stays `@Published` and also sends `menu.objectWillChange` in `willSet`.
  - `watchFront()` forwards `c.$strip` (instead of `c.objectWillChange`) and the selected tab's `objectWillChange` to `menu.objectWillChange`.
- Modify: `Sources/InkNote/App/InkNoteApp.swift:62-68`. `InkNoteCommands` takes `let manager: WindowManager` and `@ObservedObject var menu: MenuTarget`, and is built as `InkNoteCommands(manager: .shared, menu: WindowManager.shared.menu)`.
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`keep-front` now expects `bodies=0`; new `keep-menu` step)
- Modify: `README.md:50` (`Windows/` also holds `TabViewHost`/`TabViewKeeper`, and `InkNoteCore/Tabs` holds the retention policy) and `README.md:79` (add `switch` and `keep` to the `INKNOTE_SNAPSHOT_ONLY` scenes)

**Interfaces:**
- Produces: `@MainActor final class MenuTarget: ObservableObject {}`. Only its `objectWillChange` is used. After this task, `WindowManager.objectWillChange` fires only for `libraryBusy`.

- [ ] **Step 1: Add `PROBE keep-menu editorFront=true libraryFront=false`.** With A selected in c1 at the front, wait 0.3 s, call `NSApp.mainMenu?.update()`, and read `isEnabled` of the item titled "Xuất PDF…". Then bring w2 (library) to the front and read it again. Change the `keep-front` expectation to `bodies=0`.
- [ ] **Step 2: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=keep`.** Expected (red): `keep-front … bodies=N` with N > 0.
- [ ] **Step 3: Implement `MenuTarget` and the observation changes.**
- [ ] **Step 4: BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=keep`.** Expected: `keep-front hosts=0 canvases=0 bodies=0` and `keep-menu editorFront=true libraryFront=false`. If `bodies` is not 0, find which publisher still reaches `TabContentView`; do not loosen the check.
- [ ] **Step 5: Check the menu.** Run `env INKNOTE_MENU_PROBE=1 .build/debug/InkNote > $S/menu.log 2>&1; grep PROBE $S/menu.log`. Expected: `PROBE cmdN handled=true sheet=true`.
- [ ] **Step 6: Run the full suite.** Run `swift test --skip-build > $S/test.log 2>&1; tail -15 $S/test.log`. Expected: `Executed N tests, with 0 failures`.
- [ ] **Step 7: SNAP with no `INKNOTE_SNAPSHOT_ONLY`,** then SNAP `INKNOTE_SNAPSHOT_APPEARANCE=dark INKNOTE_SNAPSHOT_ONLY=tabs`. Expected: every scene's lines as in Tasks 2–4, and `SWITCH … restored=true`. Read `tabs.png` from both runs.
- [ ] **Step 8: Commit** `perf(tabs): front-window changes refresh menus only, not every tab view`.
