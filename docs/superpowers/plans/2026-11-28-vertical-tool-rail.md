# Vertical Tool Rail Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move tool selection to a vertical rail on the right with one button per pen (each pen remembering its own colour and width), and leave only the options capsule, centred, on top.

**Architecture:** Core (`InkNoteCore`) gains per-pen / shape records in `PenSettingsStore`, a `RailItem` model, and slot-aware loading/saving in `NotebookEditor`. The app target replaces the tools capsule with a `ToolRail` view (custom quick tooltip) on the canvas's trailing edge; the top bar becomes the options capsule alone, so the one-row / two-row machinery is deleted.

**Tech Stack:** Swift 6, SwiftUI + AppKit, XCTest, `swift build` / `swift test`, SNAP scenes (`INKNOTE_SNAPSHOT_DIR`).

**Spec:** docs/superpowers/specs/2026-11-28-vertical-tool-rail-design.md

## Global Constraints

- UI copy is Vietnamese. Rail titles: "Bút máy", "Bút chì", "Bút dạ quang", "Nét đứt", "Bút bi", "Hình", "Tẩy", "Chọn (lasso)", "Chữ", "Cuộn" (reuse `PenStyle.title` / `Tool.title`).
- Rail order: fountain, pencil, highlighter, dashed, ballpoint, divider, shape, eraser, lasso, text, hand.
- Rail: trailing edge, vertically centred, 16 pt from the edge, 32 pt `IconButton`s, `FloatingPanel` look. Notebook and whiteboard.
- Tooltip: custom, to the left of the button, appears after ~0.3 s, text = title, plus the shortcut key uppercased when the item has one (e.g. "Tẩy  E"). Pen-style buttons have no shortcut. Keep `accessibilityLabel`.
- Shortcuts: P = `tool = .pen` (restores the last-used pen); H, S, E, L, T, G unchanged.
- Default for a pen or shape with nothing saved: colour `.ink`, width 2, (shape) style `.ballpoint`.
- Tests and SNAP never touch `UserDefaults.standard` (existing isolation in `PenSettingsStore.shared` stays).
- Code comments in Vietnamese, matching the codebase.

## Review Focus

1. **Switching pens must not leak values between pens.** Selecting the pencil while the ballpoint is black must not write black into the pencil's record (didSet writes during loading). Test in Task 2.
2. **Shape ↔ pen round trip.** Pen → shape (change colour) → P must restore the last pen's colour and style, and the shape keeps its own. Test in Task 2.
3. **Two windows.** Window A changes the fountain pen's colour; window B then selects the fountain pen and must get A's colour (load from the store on every slot switch). Test in Task 2.
4. **Upgrade from today's single saved pen.** Only `inknote.pen.current` saved → that style's pen gets its colour/width, other pens default, last pen = that style. Test in Task 1.
5. **Short windows.** The 10-button rail (~380 pt) must stay usable and not cover the zoom pill when the canvas is short; scroll inside the rail when it does not fit. SNAP check in Task 4.

---

### Task 1: Per-pen records in `PenSettingsStore`

**Files:**
- Modify: `Sources/InkNoteCore/Editor/PenSettingsStore.swift`
- Test: `Tests/InkNoteCoreTests/PenSettingsTests.swift`

**Interfaces:**
- Produces (all on `PenSettingsStore`):
  - `func pen(for style: PenStyle) -> (color: RGBA, width: CGFloat)?` — record under key `"inknote.pen.style.\(style.rawValue)"`; when absent and the legacy `pen` record (`inknote.pen.current`) has `style == style`, returns the legacy colour/width.
  - `func updatePen(_ style: PenStyle, color: RGBA? = nil, width: CGFloat? = nil, current: (color: RGBA, width: CGFloat))` — per-field merge under `lock`, like `updateHighlighter`.
  - `var shape: (color: RGBA, width: CGFloat, style: PenStyle)?` + `func updateShape(color: RGBA? = nil, width: CGFloat? = nil, style: PenStyle? = nil, current: (color: RGBA, width: CGFloat, style: PenStyle))` — key `"inknote.pen.shape"`.
  - `var lastPenStyle: PenStyle?` (get/set) — key `"inknote.pen.last"`; getter falls back to the legacy `pen?.style`.
  - The legacy `pen` property and `updatePen(color:width:style:current:)` become read-only legacy (keep `pen` getter for the fallback; delete the old `updatePen` once Task 2 no longer calls it).

- [ ] **Step 1: Write failing tests** in `PenSettingsTests`:
  - `testPerPenRecordsAreIndependent`: `updatePen(.pencil, color: RGBA(0.5,0.5,0.5), current: (.ink, 2))`, `updatePen(.fountain, width: 3.2, current: (.ink, 2))` → `pen(for: .pencil)` = (grey, 2), `pen(for: .fountain)` = (.ink, 3.2), `pen(for: .dashed)` = nil; a new store on the same defaults reads the same.
  - `testShapeRecordRoundTrips`: `updateShape(color: red, current: (.ink, 2, .ballpoint))`, then `updateShape(style: .dashed, current: …)` → `shape` = (red, 2, .dashed).
  - `testLegacyPenMigratesToItsStyle` (Review Focus 4): set `s.pen = (RGBA(0.1,0.2,0.8), 3.2, .fountain)` only → `pen(for: .fountain)` = that colour, 3.2; `pen(for: .ballpoint)` nil; `lastPenStyle` = .fountain. After `updatePen(.fountain, width: 5, current: …)`, `pen(for: .fountain)?.width` = 5 and colour still the legacy one.
  - `testLastPenStylePersists`: set `.pencil` → new store reads `.pencil`.
- [ ] **Step 2:** `swift test --filter PenSettingsTests` → FAIL (missing members).
- [ ] **Step 3:** Implement the interfaces above (reuse `read`/`write`, a private `Codable` record `{color, width}`, `ShapeRecord {color, width, style}`).
- [ ] **Step 4:** `swift test --filter PenSettingsTests` → PASS.
- [ ] **Step 5:** Commit `feat(pens): per-pen and shape settings records`.

### Task 2: Rail model and slot-aware pen state in the editor

**Files:**
- Create: `Sources/InkNoteCore/Editor/RailItem.swift`
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift` (pen properties ~L27-38, init ~L166-169, `toolDidChange` ~L223)
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift` (pen sections)
- Modify: `Sources/InkNoteCore/Editor/PenSettingsStore.swift` (delete old `updatePen(color:width:style:current:)`)
- Test: `Tests/InkNoteCoreTests/RailItemTests.swift` (new), `Tests/InkNoteCoreTests/PenSettingsTests.swift`, `ToolOptionsModelTests.swift`

**Interfaces:**
- Consumes: Task 1 store API.
- Produces:
  - `public enum RailItem: Hashable, Sendable { case pen(PenStyle), highlighter, tool(Tool) }` with `static let pens: [RailItem]` = `[.pen(.fountain), .pen(.pencil), .highlighter, .pen(.dashed), .pen(.ballpoint)]`, `static let tools: [RailItem]` = `[.tool(.shape), .tool(.eraser), .tool(.lasso), .tool(.text), .tool(.hand)]`, `var title: String`, `var symbol: String` (pen → `PenStyle.symbol`, highlighter/tool → `Tool.symbol`), `var shortcut: String?` (pen styles nil; highlighter "h"; tools `Tool.key`), `var tooltip: String` = title, or `"\(title)  \(shortcut.uppercased())"`.
  - `NotebookEditor.select(_ item: RailItem)` — `.pen(s)`: `tool = .pen; penStyle = s`; `.highlighter`: `tool = .highlighter`; `.tool(t)`: `tool = t`.
  - `NotebookEditor.isSelected(_ item: RailItem) -> Bool` — `.pen(s)`: `tool == .pen && penStyle == s`.
  - Semantics: the active slot is `.shape` when `tool == .shape`, else the pen `penStyle`. `penColor`/`penWidth` didSet write to the active slot; `penStyle` didSet: in shape → `updateShape(style:)`; otherwise set `lastPenStyle` and load that pen's record (or defaults) into `penColor`/`penWidth` **without writing** (guard flag). Entering `.shape` loads the shape record (or defaults); leaving `.shape` for any tool loads `lastPenStyle` (or `.ballpoint`) and its record. Init: `penStyle = lastPenStyle ?? .ballpoint`, colour/width from its record or defaults.
  - `ToolOptionsModel.sections(for: .pen, …)` = `[.colors, .widths, .pressure]`; shape unchanged `[.shapeKind, .colors, .widths, .penStyle]`.

- [ ] **Step 1: Write failing tests.**
  - `RailItemTests.testOrderTitlesAndTooltips`: `RailItem.pens + RailItem.tools` titles = ["Bút máy","Bút chì","Bút dạ quang","Nét đứt","Bút bi","Hình","Tẩy","Chọn (lasso)","Chữ","Cuộn"]; `RailItem.pen(.pencil).tooltip == "Bút chì"`; `RailItem.tool(.eraser).tooltip == "Tẩy  E"`; `RailItem.highlighter.tooltip == "Bút dạ quang  H"`.
  - `PenSettingsTests.testEachPenRemembersColourAndWidth`: editor `select(.pen(.ballpoint))`, colour black, width 2; `select(.pen(.fountain))`, colour blue, width 3.2; `select(.pen(.ballpoint))` → black, 2; `select(.pen(.fountain))` → blue, 3.2.
  - `testSwitchingPenDoesNotLeak` (Review Focus 1): ballpoint black 5 → `select(.pen(.pencil))` → `store.pen(for: .pencil)` is nil and `penColor == .ink`, `penWidth == 2`.
  - `testShapeHasOwnSettings` (Review Focus 2): pen fountain blue → `tool = .shape`, colour red, `penStyle = .dashed` → `tool = .pen` → `penStyle == .fountain`, colour blue; `tool = .shape` again → red, `.dashed`; `store.lastPenStyle == .fountain`.
  - `testSecondEditorPicksUpOtherWindowsPen` (Review Focus 3): editors A and B on one store; A selects fountain and sets green; B `select(.pen(.fountain))` → green.
  - `testNewEditorRestoresLastPen`: A selects pencil, grey → new editor B: `tool == .pen`, `penStyle == .pencil`, colour grey.
  - `testIsSelected`: after `select(.pen(.dashed))` only `.pen(.dashed)` is selected among all rail items; after `tool = .eraser` only `.tool(.eraser)`.
  - Update `testSectionsForPenAndShape` and `ToolOptionsModelTests` pen expectation to `[.colors, .widths, .pressure]`. Update or delete the existing pen-settings tests that used the old `updatePen(color:width:style:)` / `testNewEditorLoadsSavedPen` to the new semantics.
- [ ] **Step 2:** `swift test --filter 'PenSettingsTests|RailItemTests|ToolOptionsModelTests'` → FAIL.
- [ ] **Step 3:** Implement `RailItem.swift` and the editor semantics above; drop the old store `updatePen`.
- [ ] **Step 4:** `swift test` (full suite; log to a file, read the summary) → all pass, including `CanvasInteractionTests`, `ShapeInteractionTests`, `PenStyleRenderingTests`.
- [ ] **Step 5:** Commit `feat(pens): one rail item per pen, each pen remembers its colour and width`.

### Task 3: Rail on the right, options alone on top

**Files:**
- Create: `Sources/InkNote/Editor/ToolRail.swift`
- Modify: `Sources/InkNote/Editor/ToolPalette.swift` (remove `ToolButtonsCapsule`, rows/metrics/measuring; palette = options capsule only, centred)
- Modify: `Sources/InkNote/Views/EditorView.swift` (drop `ToolbarMetrics`/`toolbarRows`/`GeometryReader` rows; add `.overlay(alignment: .trailing) { ToolRail(editor:) .padding(.trailing, 16) }`)
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift` (delete `ToolbarRows`, `rows`, `requiredWidth`, `hysteresis`, `sideMargin` if unused; `ToolbarLayout.topInset` becomes `public static let topInset: CGFloat = topMargin + capsuleHeight + breathing`)
- Modify: `Sources/InkNote/Canvas/NotebookCanvas.swift:158`, `Sources/InkNote/Whiteboard/WhiteboardView.swift:46` (default `ToolbarLayout.topInset`)
- Modify: `Sources/InkNote/Editor/ToolOptionsBar.swift` (no `.penStyle` for pen is automatic via sections; keep the `.penStyle` case for shape)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`logToolbar` ~L2864 and its callers L147/L175: log the options capsule centre and the rail frame instead of rows)
- Test: `Tests/InkNoteCoreTests/ToolbarLayoutTests.swift`

**Interfaces:**
- Consumes: `RailItem.pens`, `RailItem.tools`, `editor.select(_:)`, `editor.isSelected(_:)`, `item.tooltip`, `item.symbol`.
- Produces: `struct ToolRail: View { @ObservedObject var editor: NotebookEditor }` — `FloatingPanel` with a `VStack` of `IconButton`s (pens, a 20 pt-wide `Divider`, tools). Task 4 swaps its tooltip.

- [ ] **Step 1:** Rewrite `ToolbarLayoutTests` to `testTopInsetIsOneCapsule`: `XCTAssertEqual(ToolbarLayout.topInset, 12 + ToolbarLayout.capsuleHeight + 10)` (= 64). Run `swift test --filter ToolbarLayoutTests` → FAIL to compile.
- [ ] **Step 2:** Implement the layout deletion, `ToolRail`, and the `EditorView` / `ToolPalette` changes. For now the rail buttons use `IconButton`'s `help: item.tooltip`. If the canvas is shorter than the rail plus 2×16 pt, wrap the stack in a vertical `ScrollView` (`ViewThatFits(in: .vertical)`), like the options capsule's horizontal fallback.
- [ ] **Step 3:** `swift build` and `swift test` (logs to files) → pass.
- [ ] **Step 4:** Run SNAP `pens` scene (`INKNOTE_SNAPSHOT_DIR=… INKNOTE_LIBRARY_ROOT=… INKNOTE_SNAPSHOT_ONLY=pens .build/debug/InkNote`), open `pens-toolbar.png`: rail on the right, vertically centred; options capsule centred on top. The fallback click on the rainbow button (`NSPoint(x: 686, …)`, three places in `pensScene`) must be re-measured from the screenshot so the log shows `popover=true`.
- [ ] **Step 5:** Commit `feat(editor): vertical tool rail on the right, options centred on top`.

### Task 4: Quick tooltip and SNAP proof

**Files:**
- Create: `Sources/InkNote/Editor/RailTooltip.swift`
- Modify: `Sources/InkNote/Editor/ToolRail.swift`
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (`pensScene`: new image `pens-rail.png` with a tooltip showing, and a short-window check)

**Interfaces:**
- Consumes: `ToolRail`, `RailItem.tooltip`.
- Produces: a hover modifier `func railTooltip(_ text: String) -> some View` used on each rail button (replaces `.help` there); a debug hook the SNAP scene can call to show the tooltip for one item without a real hover (e.g. `ToolRail(editor:, debugTooltip: RailItem?)` or a static `@Published` on a small `RailTooltipModel`).

- [ ] **Step 1:** Implement the tooltip: on hover start, wait 0.3 s (cancel on hover end), then show a `FloatingPanel`-styled label to the left of the button, vertically centred on it, not clipped by the canvas (an `.overlay(alignment: .leading)` offset to the left works because the rail sits inside the canvas overlay; use a child `NSPanel` only if clipping shows up in the SNAP image). Hide immediately on hover end or click.
- [ ] **Step 2:** In `pensScene`, after `pens-toolbar.png`, show the tooltip for `.pen(.pencil)` and capture `pens-rail.png`; then resize the window so the canvas is ~320 pt tall, capture `pens-rail-short.png`, and emit `SNAP pens rail items=10 tooltip=<bool> short-fits=<bool>` where `short-fits` means the rail frame lies inside the canvas and does not intersect the zoom pill (Review Focus 5).
- [ ] **Step 3:** `swift build`, run the `pens` scene; read `pens-rail.png` and `pens-rail-short.png`; the log line shows `tooltip=true short-fits=true`. Also run the full `swift test` once more.
- [ ] **Step 4:** Commit `feat(editor): quick tooltips on the tool rail`.
