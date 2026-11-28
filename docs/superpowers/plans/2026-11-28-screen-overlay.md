# Vẽ trên màn hình (screen overlay, revision 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Draw on every display with exactly the editor's tools, switching between Vẽ and Dùng máy, by showing a hidden notebook's transparent pages in click-through panels.

**Architecture:** InkNoteCore gets `ScreenOverlay/`: display keys, the display↔page layout plan, the overlay notebook's storage and opener, and the mode machine. All of it is pure and unit-tested. The app gets `Sources/InkNote/ScreenOverlay/`: one `ScreenOverlayPanel` per `NSScreen` hosting an unchanged `PageCanvasView`, a toolbar panel hosting the unchanged `ToolRail` and options capsule, `ScreenOverlayController`, the Carbon hotkey, and the entry points. A debug-only `ScreenOverlayProbe` drives the real panels for an automated self-check.

**Tech Stack:** Swift 5 mode (6.2 toolchain), SwiftPM, AppKit, SwiftUI, Carbon (`RegisterEventHotKey`), XCTest.

**Spec:** docs/superpowers/specs/2026-11-28-screen-overlay-design.md (supersedes the 2026-11-25 spec; the 2026-11-25 plan is superseded by this one).

## Global Constraints
- macOS 14 floor. No third-party dependencies. All UI strings in Vietnamese.
- **No tool code is duplicated or changed in behaviour.** The screen uses `NotebookEditor`, `PageCanvasView`, `CanvasInteraction`, `CanvasKeys`, `ToolRail`, `ToolOptionsBar` and the options capsule from `ToolPalette.swift` as they are. Allowed edits to them: `PageCanvasView` gets a non-opaque switch; `ToolOptionsCapsule` loses `private`. Nothing else in `Sources/InkNote/Canvas` or `Sources/InkNote/Editor` changes.
- Never request Accessibility. The global shortcut uses Carbon `RegisterEventHotKey` only. No `addGlobalMonitorForEvents`, no `CGEvent.post`, no polling timers.
- Window levels: drawing panels `.statusBar`; toolbar `NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)`. Both are `NSPanel` with `.nonactivatingPanel` and collectionBehavior `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`. InkNote stays a `.regular` app.
- Overlay storage: `<LibraryStore.root>/.screen-overlay/` (`notebook.json` + journal via the normal writer, plus `displays.json`). Tests use temp roots. Probes refuse to run unless `INKNOTE_LIBRARY_ROOT` is set and `LibraryStore.isUserLibrary(root)` is false. Never touch `~/Library/Application Support/InkNote`.
- Process: `S` = session scratchpad. Redirect build/test output to `$S/logs/*.log` and read back only result lines and failure excerpts. Never run two heavy builds at once. One commit per task on `main`. Never stage `.codegraph`. No attribution lines.
- TDD: Core logic goes red with a real failing assertion first.

## Review Focus
1. **Unreadable overlay notebook.** If `.screen-overlay/notebook.json` exists but can't be decoded, turning the layer on fails with a Vietnamese message and the folder is left byte-for-byte unchanged. Test in Task 2 (`testUnreadableOverlayIsNotOverwritten`).
2. **Unplugged display.** Its page and strokes survive opening with fewer displays, drawing on the other display, saving and reopening. When it returns it gets its old page back. Test in Task 2 (`testDisconnectedDisplayPageSurvives`).
3. **Layout changes are not undo steps.** Adding or resizing a display's page leaves `canUndo` unchanged, and a later undo removes only the user's last stroke. Test in Task 2 (`testApplyLayoutCreatesNoUndoStep`).
4. **Mode round trip keeps the tool.** Vẽ with Bút chì → ⌃⌥D → Dùng máy (Cuộn) → ⌃⌥D gives Bút chì again, not Bút bi or Cuộn. From off, ⌃⌥D restores the last drawing tool even if Cuộn was selected when the layer was turned off. Test in Task 3 (`testToggleRestoresLastDrawItem`, `testTurnOnFromOffNeverStartsInHand`).
5. **Clicks in Dùng máy.** Every drawing panel has `ignoresMouseEvents == true` and none is key, while the toolbar stays clickable. Probe check in Task 4 (`useComputerPassesThrough`) and Task 5 (`toolbarClickableInUseComputer`).

## Plan-level decisions
- **Cuộn = Dùng máy on the screen.** There is nothing to scroll (the page is the screen), so selecting Cuộn (button or G) switches to Dùng máy. Selecting any other rail item switches to Vẽ. Space-hold keeps its editor meaning (a no-op pan, since there is no scroll view).
- **The editor's tool is the mode's source of truth while the layer is on.** The header switch, ⌃⌥D and the menu-bar item all act by selecting a rail item; the controller derives the mode from `editor.tool`.
- **Pen settings are shared** with the app through `PenSettingsStore.shared`, as between notebooks today.
- **⌃⌥D is fixed.** It becomes rebindable with the roadmap's Settings window.
- **Highlighter** shows as a 50 % normal-blend tint over other apps (the window server can't multiply). Accepted.
- **Pages of unknown displays are never deleted.** A corrupt `displays.json` is read as empty: connected displays get fresh pages and the old pages stay in the notebook, unused.

---

### Task 1: Display keys and the layout plan

**Files:**
- Create: `Sources/InkNoteCore/ScreenOverlay/ScreenOverlayLayout.swift`
- Test: `Tests/InkNoteCoreTests/ScreenOverlayLayoutTests.swift`

**Interfaces:**
- Produces:
  - `public struct ScreenDisplay: Equatable, Sendable { public var uuid: String; public var frame: CGRect; public init(uuid:frame:) }`
  - `public struct ScreenLayoutPlan: Equatable, Sendable { public var map: [String: UUID]; public var connected: [String: UUID]; public var newPages: [Page]; public var resizes: [UUID: CGSize] }`. `map` is the full key→page map to persist, disconnected displays included. `connected` covers the input displays only. `Page` is compared by `id`, `size`, `background` and `paperColor` in tests (it is not `Equatable`; compare fields).
  - `public enum ScreenOverlayLayout`:
    - `static let clearPaper = RGBA(1, 1, 1, 0)`;
    - `static func keys(for displays: [ScreenDisplay]) -> [String]`, in input order. A unique UUID is the key as-is. When UUIDs repeat, each display with that UUID gets `"\(uuid)#\(rank)"`, rank 0… ordered by `frame.minX`, then `frame.minY`;
    - `static func transparentPage(size: CGSize) -> Page`: `.paper(.blank)`, `paperColor: clearPaper`;
    - `static func plan(displays: [ScreenDisplay], map: [String: UUID], pages: [Page]) -> ScreenLayoutPlan`. A key whose mapped page exists keeps it, plus a resize entry if the size differs from `frame.size`. A key with no mapping, or one mapped to a missing page, gets a new transparent page of `frame.size`. Pages are never removed.

- [ ] **Step 1: Write the failing tests** in `ScreenOverlayLayoutTests`:
  - `testUniqueUUIDsUnchanged`: `["A", "B"]` stay `["A", "B"]`.
  - `testDuplicateUUIDsGetPositionSuffix`: `[("X", minX 1440), ("Y", 0), ("X", 0)]` → `["X#1", "Y", "X#0"]`.
  - `testNewDisplayGetsTransparentPage`: empty map → one new page, size = frame size, `background == .paper(.blank)`, `paperColor.a == 0`, and `connected["A"] == newPages[0].id`.
  - `testKnownDisplayKeepsPageAndResizes`: map `A → p` with `p.size` 1440×900 and display A 1512×982 → no new page, `resizes == [p.id: 1512×982]`.
  - `testDisconnectedDisplayStaysInMap`: map `{A: p, B: q}`, only A connected → `map` still has B → q, `connected` has A only.
  - `testMappingToMissingPageCreatesNewPage`.
- [ ] **Step 2: Run** `swift test --filter ScreenOverlayLayoutTests > $S/logs/t1.log 2>&1; grep -E "error:|Executed|failed" $S/logs/t1.log | tail -5`. Expected: FAIL.
- [ ] **Step 3: Implement** `ScreenOverlayLayout.swift` with the interfaces above.
- [ ] **Step 4: Run** the filter, then the full `swift test`. Expected: PASS, all green.
- [ ] **Step 5: Commit** `feat(core): screen overlay display keys and layout plan`.

### Task 2: Overlay notebook storage and opener

**Files:**
- Create: `Sources/InkNoteCore/ScreenOverlay/ScreenOverlayStore.swift`
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift` (two internal, no-undo page helpers next to `mutatePages`)
- Test: `Tests/InkNoteCoreTests/ScreenOverlayStoreTests.swift`

**Interfaces:**
- Consumes: `ScreenDisplay`, `ScreenOverlayLayout.plan/transparentPage`.
- Produces:
  - `public enum ScreenOverlayStore`: `static let folderName = ".screen-overlay"`, `static let mapFileName = "displays.json"`, `static let title = "Vẽ trên màn hình"`, `static func folder(libraryRoot: URL) -> URL`, `static func readMap(folder: URL) -> [String: UUID]` (missing or corrupt → `[:]`), `static func writeMap(_ map: [String: UUID], folder: URL) throws` (atomic, sorted keys).
  - `public enum ScreenOverlayError: LocalizedError { case unreadable(URL) }`. Message: "Không đọc được nét vẽ màn hình đã lưu. Tệp được giữ nguyên tại \(path).".
  - `extension NotebookEditor`:
    - `public static func openScreenOverlay(libraryRoot: URL, displays: [ScreenDisplay], penSettings: PenSettingsStore = .shared) async throws -> (editor: NotebookEditor, pages: [String: UUID])`. No `notebook.json` → write a new notebook (`kind: .notebook`, title above, one transparent page per display) with `NotebookIO.write(_:to:thumbnail: nil)`. Exists but unreadable → throw `.unreadable`, writing nothing. Then load with `loadFromDisk` off-main, build the editor, and call `applyScreenLayout`.
    - `@discardableResult public func applyScreenLayout(_ displays: [ScreenDisplay]) -> [String: UUID]`: runs `plan`, appends `newPages` and applies `resizes` with no undo entry, writes the map, calls `scheduleSave()` if anything changed, and returns `connected`.
  - In `NotebookEditor.swift` (internal, beside `mutatePages`): `func appendPagesWithoutUndo(_ pages: [Page])` and `func resizePageWithoutUndo(_ id: UUID, to size: CGSize)`. Both update `notebook`, call `structureDidChange()` (it already bumps revisions, refreshes and schedules a save), and push no undo entry. They are safe because the overlay has no page-list UI, so no `.pages` snapshot entries exist to clobber them.

- [ ] **Step 1: Write the failing tests** in `ScreenOverlayStoreTests` (`@MainActor`, temp library root, `PenSettingsStore` in a throwaway suite as in `PenSettingsTests`):
  - `testCreatesHiddenOverlayNotebook`: open with displays A, B → the folder `<root>/.screen-overlay` exists, `LibraryStore(root:).notebooks` is empty after `reload()`, the editor has 2 pages, and both are transparent.
  - `testReopenKeepsStrokesPerDisplay`: add a stroke to A's page, `saveNow(sync: true)`, `close()`, reopen → the same page id for A, holding 1 stroke.
  - `testDisconnectedDisplayPageSurvives`: open with A+B, draw on B, save, close; reopen with A only, draw on A, save, close; reopen with A+B → B's page id is unchanged and still has its stroke.
  - `testApplyLayoutCreatesNoUndoStep`: open with A, draw one stroke (`canUndo == true`), `applyScreenLayout([A resized, C])` → 2 pages are mapped, A's size updated, then `undo()` → A's stroke is gone, C's page still exists, A's size stays the new size, and `canUndo == false`.
  - `testUnreadableOverlayIsNotOverwritten`: write garbage to `.screen-overlay/notebook.json` → `openScreenOverlay` throws `.unreadable`, and the file bytes are unchanged.
  - `testCorruptMapStillOpens`: garbage `displays.json` → opens, the connected display gets a new page, and the old pages are still in `notebook.pages`.
  - `testTransparentPageRendersNoPaper`: `PageRenderer.drawPage` of a transparent 100×100 page holding one ink stroke from (10,50) to (90,50) into a premultiplied RGBA bitmap → alpha at (50,10) is 0 and alpha at (50,50) is > 0.
- [ ] **Step 2: Run** `swift test --filter ScreenOverlayStoreTests > $S/logs/t2.log 2>&1; grep -E "error:|Executed|failed" $S/logs/t2.log | tail -5`. Expected: FAIL.
- [ ] **Step 3: Implement** `ScreenOverlayStore.swift` and the two `NotebookEditor` helpers.
- [ ] **Step 4: Run** the filter, then the full `swift test`. Expected: PASS, all green.
- [ ] **Step 5: Commit** `feat(core): hidden overlay notebook with per-display transparent pages`.

### Task 3: Mode machine and hotkey constants

**Files:**
- Create: `Sources/InkNoteCore/ScreenOverlay/ScreenOverlayMode.swift`
- Modify: `Sources/InkNoteCore/Editor/RailItem.swift` (one static helper)
- Test: `Tests/InkNoteCoreTests/ScreenOverlayModeTests.swift`

**Interfaces:**
- Produces:
  - `RailItem.current(tool: Tool, penStyle: PenStyle) -> RailItem`: `.pen` → `.pen(penStyle)`, `.highlighter` → `.highlighter`, otherwise `.tool(tool)`.
  - `public enum ScreenOverlayMode: Equatable, Sendable { case off, draw, useComputer }`.
  - `public struct ScreenOverlayModeMachine: Sendable`:
    - `public init(lastDrawItem: RailItem)`. A `.tool(.hand)` argument is stored as `.pen(.ballpoint)`;
    - `public private(set) var mode: ScreenOverlayMode` (starts `.off`) and `public private(set) var lastDrawItem: RailItem`;
    - `public mutating func toggle(current: RailItem) -> RailItem`: off → draw, returns `lastDrawItem`; draw → useComputer, remembers `current` (unless hand), returns `.tool(.hand)`; useComputer → draw, returns `lastDrawItem`. The controller selects the returned item;
    - `public mutating func request(_ target: ScreenOverlayMode, current: RailItem) -> RailItem?`: for the header switch and the menu-bar item. `.off` turns off and returns nil. `.draw` or `.useComputer` behaves like `toggle` when it changes the mode, and returns nil when the mode is already the target;
    - `public mutating func toolChanged(to item: RailItem)`: ignored when off. `.tool(.hand)` → useComputer. Anything else → draw, and `lastDrawItem = item`;
    - `public mutating func turnOff()`;
    - `public var acceptsMouse: Bool { mode == .draw }`, `public var panelsVisible: Bool { mode != .off }`.
  - `public enum ScreenOverlayHotKey { static let keyCode: UInt32 = 2 /* kVK_ANSI_D */; static let carbonModifiers: UInt32 = 0x1800 /* controlKey | optionKey */; static let display = "⌃⌥D" }`.

- [ ] **Step 1: Write the failing tests** in `ScreenOverlayModeTests`:
  - `testRailItemCurrent`: `(.pen, .pencil)` → `.pen(.pencil)`, `(.highlighter, .fountain)` → `.highlighter`, `(.lasso, .pencil)` → `.tool(.lasso)`.
  - `testToggleRestoresLastDrawItem`: init `.pen(.ballpoint)`; `toggle(current: .pen(.ballpoint))` → draw; `toolChanged(to: .pen(.pencil))`; `toggle(current: .pen(.pencil))` → returns `.tool(.hand)`, mode useComputer; `toolChanged(to: .tool(.hand))` keeps useComputer; `toggle(current: .tool(.hand))` → returns `.pen(.pencil)`, mode draw.
  - `testTurnOnFromOffNeverStartsInHand`: draw → `toolChanged(to: .tool(.hand))` → `turnOff()` → `toggle(current: .tool(.hand))` returns the last non-hand item and mode is draw.
  - `testSelectingToolSwitchesMode`: in useComputer, `toolChanged(to: .tool(.lasso))` → draw, `lastDrawItem == .tool(.lasso)`.
  - `testToolChangesIgnoredWhileOff`.
  - `testRequestSameModeIsNoOp` and `testRequestOffTurnsOff`.
  - `testInitWithHandFallsBackToBallpoint`.
  - `testHotKeyModifiers`: `ScreenOverlayHotKey.carbonModifiers == 0x1000 | 0x0800`.
- [ ] **Step 2: Run** `swift test --filter ScreenOverlayModeTests > $S/logs/t3.log 2>&1; grep -E "error:|Executed|failed" $S/logs/t3.log | tail -5`. Expected: FAIL.
- [ ] **Step 3: Implement** `ScreenOverlayMode.swift` and `RailItem.current`.
- [ ] **Step 4: Run** the filter, then the full `swift test`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): screen overlay mode machine`.

### Task 4: Drawing panels, controller and probe (app)

**Files:**
- Create: `Sources/InkNote/ScreenOverlay/ScreenOverlayPanel.swift`, `Sources/InkNote/ScreenOverlay/ScreenOverlayController.swift`, `Sources/InkNote/ScreenOverlay/ScreenDisplays.swift`, `Sources/InkNote/App/ScreenOverlayProbe.swift` (`#if DEBUG`)
- Modify:
  - `Sources/InkNote/Canvas/PageCanvasView.swift`: `var drawsOpaque = true`, and `isOpaque` returns it;
  - `Sources/InkNote/App/InkNoteApp.swift`: `applicationShouldTerminateAfterLastWindowClosed` returns `!ScreenOverlayController.shared.isOn`, and the probe hook goes next to `MenuProbe.runIfRequested`;
  - `Sources/InkNote/Windows/WindowManager.swift`: `shouldTerminate()` also calls `ScreenOverlayController.shared.flush()` (`saveNow(sync: true)`).

**Interfaces:**
- Consumes: `NotebookEditor.openScreenOverlay`, `applyScreenLayout`, `ScreenOverlayModeMachine`, `RailItem.current`.
- Produces:
  - `ScreenDisplays.current() -> [(screen: NSScreen, display: ScreenDisplay)]`. The UUID comes from `CGDisplayCreateUUIDFromDisplayID` of `deviceDescription[NSScreenNumber]` via `CFUUIDCreateString`. The frame is `screen.frame`.
  - `final class ScreenOverlayPanel: NSPanel`: borderless and non-activating; clear background; `hasShadow = false`; level and behaviour from the Global Constraints; `canBecomeKey` true, `canBecomeMain` false. Its content is a `PageCanvasView(pageID:editor:)` with `drawsOpaque = false`, framed to the panel. It owns `weak var editor`. `performKeyEquivalent` handles ⌘Z → `undo()`, ⇧⌘Z → `redo()`, ⌘X → `cutSelection()`, ⌘C → `copySelection()` and ⌘V → `pasteFromClipboard(onto: pageID, at: nil)`, but only when `firstResponder` is not an `NSTextView`; otherwise it defers to `super`. It also has `@objc undo(_:)`, `redo(_:)`, `cut(_:)`, `copy(_:)` and `paste(_:)` doing the same, for the main-menu path (`performUndo` sends `undo:` to nil when the key window is not an `InkWindow`).
  - `@MainActor final class ScreenOverlayController: ObservableObject`, `static let shared`:
    - `@Published private(set) var mode: ScreenOverlayMode`, `var isOn: Bool`, `private(set) var editor: NotebookEditor?`, `@Published private(set) var lastError: String?`;
    - `func toggle()` (the ⌃⌥D action), `func request(_ mode: ScreenOverlayMode)`, `func flush()`;
    - the first turn-on opens the editor once with `openScreenOverlay(libraryRoot: WindowManager.shared.library.root, displays:)` and keeps it for the app's lifetime. On failure it sets `lastError`, stays off and shows the message in an `NSAlert`;
    - it subscribes to `editor.$tool` and `editor.$penStyle` and feeds `RailItem.current` into `machine.toolChanged`;
    - `apply()` makes panels visible iff `panelsVisible` and sets `ignoresMouseEvents = !acceptsMouse`. In draw, the panel whose frame contains `NSEvent.mouseLocation` does `makeKeyAndOrderFront(nil)`. Leaving draw orders every panel `orderFrontRegardless()` after `resignKey()` so none stays key; if the previously active app doesn't get keyboard focus back (manual check in Task 6), re-activate `NSWorkspace.shared.frontmostApplication` captured on entering draw;
    - it observes `NSApplication.didChangeScreenParametersNotification` → `applyScreenLayout`, then adds, removes or reframes panels.
  - `ScreenOverlayProbe.runIfRequested(manager:)`: env `INKNOTE_OVERLAY_PROBE=<out.json>`. It refuses (writes `{"refused":true}`) unless `INKNOTE_LIBRARY_ROOT` is set and not the user library. Each check below writes a `name: Bool` into the JSON, then the app terminates.

- [ ] **Step 1: Write the probe first** with these checks, in order:
  - `turnsOnInDraw`: `toggle()` → mode draw, one visible panel per screen, `ignoresMouseEvents == false`.
  - `drawsStroke`: synthesize `NSEvent.mouseEvent` down/drag×10/up into the first panel's canvas with tool Bút bi → that display's page has 1 stroke, and `WindowImage.capture(windowNumber:)` of the panel is not `isBlank`.
  - `useComputerPassesThrough`: `toggle()` → mode useComputer, `editor.tool == .hand`, every panel `ignoresMouseEvents == true`, none `isKeyWindow`.
  - `toolRestored`: `toggle()` → draw with `editor.tool == .pen`, `editor.penStyle == .ballpoint`.
  - `railSelectSwitchesMode`: `editor.select(.tool(.hand))` → useComputer; `editor.select(.tool(.lasso))` → draw.
  - `undoViaPanel`: `performKeyEquivalent` with ⌘Z on the panel → the stroke is gone; ⇧⌘Z → it's back.
  - `offKeepsDrawings`: `request(.off)` → no visible panel; `toggle()` → the stroke is still on the page.
- [ ] **Step 2: Build and run the probe; expect it to fail** (types missing): `swift build > $S/logs/t4-build.log 2>&1; grep -E "error:" $S/logs/t4-build.log | head`.
- [ ] **Step 3: Implement** the panel, the controller, `ScreenDisplays`, the `PageCanvasView` switch and the lifecycle hooks.
- [ ] **Step 4: Run** `swift build > $S/logs/t4-build.log 2>&1 && INKNOTE_LIBRARY_ROOT=$S/probe-lib INKNOTE_OVERLAY_PROBE=$S/t4-probe.json .build/debug/InkNote > $S/logs/t4-run.log 2>&1; cat $S/t4-probe.json`. Expected: every check `true`. Then run `swift test > $S/logs/t4-test.log 2>&1` and expect all green.
- [ ] **Step 5: Commit** `feat(app): screen overlay panels reuse the page canvas`.

### Task 5: Floating toolbar (app)

**Files:**
- Create: `Sources/InkNote/ScreenOverlay/ScreenOverlayToolbar.swift` (SwiftUI view + `ScreenOverlayToolbarPanel`)
- Modify:
  - `Sources/InkNote/Editor/ToolPalette.swift`: `ToolOptionsCapsule` becomes internal (drop `private`), with no other change;
  - `Sources/InkNote/ScreenOverlay/ScreenOverlayController.swift`: show and hide the toolbar with the panels;
  - `Sources/InkNote/App/ScreenOverlayProbe.swift`: add checks.

**Interfaces:**
- Consumes: `ScreenOverlayController.mode/request/editor`, `ToolRail(editor:)`, `ToolOptionsCapsule(editor:set:)`, `ToolOptionsModel.sections`, Theme `FloatingPanel`, `SegmentedPills`, `IconButton`.
- Produces:
  - `struct ScreenOverlayToolbar: View`:
    - header: a `FloatingPanel` holding a grip (`line.3.horizontal`), `SegmentedPills` "Vẽ | Dùng máy" bound to `controller.request`, `IconButton` Hoàn tác (`arrow.uturn.backward`, "Hoàn tác (⌘Z)") and Làm lại (`arrow.uturn.forward`, "Làm lại (⇧⌘Z)"), and ⏻ (`power`, "Tắt vẽ trên màn hình (⌃⌥D để bật lại)");
    - in draw, below the header: `HStack(alignment: .top)` of `ToolRail` and the options capsule for the current `ToolOptionSet`, built exactly as `ToolPalette` builds it. In useComputer only the header shows.
  - `final class ScreenOverlayToolbarPanel: NSPanel`: non-activating, level `.statusBar + 1`, clear background, `isMovableByWindowBackground = true`, and content in an `NSHostingView` with `sizingOptions = [.preferredContentSize]`. On content size change the top-left corner stays fixed. `setFrameAutosaveName("InkNoteScreenOverlayToolbar")`. The first placement is 24 pt from the top-left of the main screen's `visibleFrame`. If the saved frame is on no connected screen, it uses the first placement.

- [ ] **Step 1: Add the probe checks** (they fail to compile or fail):
  - `toolbarVisibleWhenOn`: the toolbar panel is visible in draw and in useComputer, and hidden when off.
  - `toolbarClickableInUseComputer`: in useComputer, `toolbarPanel.ignoresMouseEvents == false`, and its frame height is smaller than in draw.
  - `toolbarShowsEditorRail`: in draw, the toolbar's `WindowImage` is not blank, and its height ≥ the rail's 10 buttons × 32 pt.
  - `headerSwitchDraws`: `controller.request(.draw)` from useComputer restores the last drawing tool.
- [ ] **Step 2: Run** the Task 4 probe command into `$S/t5-probe.json`. Expected: the new checks fail.
- [ ] **Step 3: Implement** the toolbar view and panel, and wire them into the controller.
- [ ] **Step 4: Run** the probe again. Expected: all checks `true`. Then run `swift test`. Expected: green.
- [ ] **Step 5: Commit** `feat(app): screen overlay toolbar reuses the editor rail and options`.

### Task 6: Global shortcut, entry points, docs, final check

**Files:**
- Create: `Sources/InkNote/ScreenOverlay/HotKeyCenter.swift`, `Sources/InkNote/ScreenOverlay/ScreenOverlayStatusItem.swift`
- Modify:
  - `Sources/InkNote/App/InkNoteApp.swift`: register the hotkey and create the status item in `applicationDidFinishLaunching` (skipped when `INKNOTE_SNAPSHOT_DIR` or `INKNOTE_OVERLAY_PROBE` is set). In `InkNoteCommands`, add a "Vẽ trên màn hình (⌃⌥D)" button with no `keyboardShortcut` (the Carbon hotkey owns ⌃⌥D) in `CommandGroup(before: .windowList)`;
  - `Sources/InkNote/Library/LibraryHeader.swift`: a `PillButton(title: "Vẽ trên màn hình", symbol: "pencil.and.scribble")` before `sortMenu`, outside the trash section, calling `ScreenOverlayController.shared.toggle()`;
  - `README.md`: a short "Vẽ trên màn hình" section covering ⌃⌥D, the two modes, and Cuộn = Dùng máy.

**Interfaces:**
- Consumes: `ScreenOverlayHotKey`, `ScreenOverlayController.toggle/request/mode/isOn`.
- Produces:
  - `@MainActor final class HotKeyCenter`, `static let shared`: `func register(keyCode: UInt32, modifiers: UInt32) -> Bool` (false on a non-`noErr` `OSStatus`), `var onPress: (() -> Void)?`. One `InstallEventHandler` on `GetApplicationEventTarget()` for `kEventHotKeyPressed`, signature `'INKN'`, id 1.
  - `ScreenOverlayStatusItem`: an `NSStatusItem` with symbol `pencil.and.scribble`. Its menu has "Bật vẽ trên màn hình" / "Tắt vẽ trên màn hình" (title follows `isOn`), a "Vẽ" / "Dùng máy" pair with a checkmark on the current mode (disabled when off), a separator, and the hint "Phím tắt: ⌃⌥D". If `register` returned false, it also shows the disabled line "Không đăng ký được phím tắt ⌃⌥D — có thể ứng dụng khác đang dùng.".

- [ ] **Step 1: Implement** `HotKeyCenter`, the status item, the menu button, the library pill and the README section.
- [ ] **Step 2: Build** `swift build > $S/logs/t6-build.log 2>&1`, rerun the probe (all `true`), then run `swift test` (green).
- [ ] **Step 3: Build the app** with `./build_app.sh > $S/logs/t6-app.log 2>&1` and hand the user this manual checklist (it needs the real screen, so the user runs it):
  - ⌃⌥D from another app turns the layer on in Vẽ without bringing InkNote's window forward.
  - Draw with each rail item. Options, colours and pressure behave as in a notebook.
  - ⌃⌥D → Dùng máy: click, scroll and type in Safari under the drawings. Keyboard focus is back in Safari.
  - G and Cuộn switch to Dùng máy. Clicking a pen in the toolbar goes back to Vẽ.
  - It works over a full-screen app and on a second display. A macOS permission dialog is not covered.
  - ⌘C a lasso selection on the screen, then ⌘V into a notebook.
  - ⏻, then quit and relaunch, then ⌃⌥D: the drawings are back.
  - With the layer on, closing the last InkNote window does not quit.
- [ ] **Step 4: Commit** `feat(app): ⌃⌥D, menu-bar item and library entry for drawing on screen`, then push `main`.
