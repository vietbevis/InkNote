# Pen Styles and Favourite Pens Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the pen styles ballpoint, pencil, fountain and dashed, as a per-stroke field. Add a "Kiểu nét" picker, a ⭐ favourite-pens menu, and pen and highlighter settings that the app remembers between launches.

**Architecture:**
- `Stroke` gains `style: PenStyle`, which is encoded only when it is not ballpoint.
- `StrokeGeometry`, `LiveStrokeBuilder` and `PageRenderer` branch on the style, so pages, tiles, exports and the live preview all share one drawing path.
- `PenSettingsStore` in InkNoteCore persists the current pen and the favourite list through an injected `UserDefaults`. `NotebookEditor` reads from it and writes to it.

**Tech Stack:** macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, XCTest.

**Spec:** docs/superpowers/specs/2026-11-28-pen-styles-presets-design.md

## Global Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published (never @Observable), no dependencies. UI strings in Vietnamese.
- `public enum PenStyle: String, Codable, CaseIterable, Sendable { case ballpoint, pencil, fountain, dashed }`. Titles are "Bút bi", "Bút chì", "Bút máy", "Nét đứt".
- Default style is `.ballpoint`. Highlighter strokes always have `.ballpoint`.
- **File compatibility.** The coding key is `"st"`. It is written only when the style is not `.ballpoint`, and a missing key decodes as `.ballpoint`. A ballpoint stroke's JSON is byte-identical to today's.
- **Fountain.** Segment width is `width × pressureFactor × (0.3 + 0.7 × |sin(θ − π/4)|)`, where θ is the segment direction.
- **Dashed.** Constant `width`, ignoring pressure. Dash `[3w, 2w]`, drawn as ONE continuous path so the dash phase runs along the whole stroke.
- **Pencil.** Alpha 0.85 with deterministic grain anchored in page coordinates. The grain is identical across repeated draws, tiles, exports and thumbnails.
- **Live preview equals the committed stroke** for every style.
- **Favourites.** At most 12. No exact duplicates (same color, width and style). App-wide.
- **Remembered settings.** Pen color, width and style, and highlighter color and width.
- **Custom colour popover** replaces `NSColorPanel` for every `CustomColorButton`. It has an S/B square, a hue strip, a preview, a `#RRGGBB` hex field and up to 8 recent custom colours (app-wide, most recent first, no duplicates). A colour applies on drag release or hex Return, never per mouse move.
- **Persistence** goes through `PenSettingsStore(defaults:)`. Tests and SNAP use a private `UserDefaults(suiteName:)` and never `.standard`.
- Test only the changed parts with `swift test --filter`, with logs to files and 0 warnings. Run the full suite only at the end.
- SNAP never touches the user's real library or `NSPasteboard.general`. Commits carry no attribution lines. Never commit `.codegraph/`.

## Review Focus

1. **Style dropped by a copy path.** Partial erase, translate, scale, paste, ⌘D, undo or redo of a dashed or fountain stroke must keep its style. Any `Stroke(kind:…)` built from an existing stroke must pass `style`.
2. **Old files and ballpoint byte-identity.** A notebook saved before this change opens with all strokes as ballpoint. Re-saving it without using a new style produces no `"st"` key.
3. **Pencil grain stability.** Scrolling, whiteboard tiles at different zooms, and a thumbnail versus the page must not shimmer or show tile seams in the grain. The grain is in page space, not screen space.
4. **Dashed continuity.** A dashed stroke drawn slowly (many short segments) shows real dashes, not a solid line. The dash phase must not restart every 0.35 pt sample. The preview while drawing matches the result.
5. **Colour popover while editing text.** Picking a custom text colour or highlight from the popover applies to the text box's current selection. Clicking in the popover must not lose that selection. A lasso recolour from the popover is one undo step per release.
6. **Settings across tabs and windows.** Changing the pen in one tab and then opening a new tab or relaunching uses the latest settings. Favourites saved in one window appear in another window's ⭐ menu.

---

### Task 1: Stroke style in the model, coding and every copy path

**Files:**
- Modify: `Sources/InkNoteCore/Models/Models.swift`: `Stroke` (~line 64), `translated` (~95), `scaled` (~104), and add `PenStyle` near `StrokeKind`
- Modify: `Sources/InkNoteCore/Models/StrokeCoding.swift`
- Modify: `Sources/InkNoteCore/Geometry/StrokeOps.swift:71` (partial-erase split)
- Modify: `Sources/InkNoteCore/Editor/CanvasInteraction.swift:272, :286`. Commits use the live builder's style, which is wired in Task 2. For now pass `.ballpoint` through a stored `liveStyle`.
- Check: `InkClipboard.swift`, `recolorSelection`, `duplicateSelection`. They must carry `style`.
- Test: `Tests/InkNoteCoreTests/PenStyleModelTests.swift` (new)

**Interfaces (Produces):**
- `PenStyle` as described in Global Constraints, with `title` and `symbol`.
- `Stroke.style: PenStyle`, and `init(id:kind:color:width:points:style: PenStyle = .ballpoint)`.
- `translated` and `scaled` keep the style.

- [ ] **Step 1: Write the failing tests:**
  - `testCodingOmitsBallpointKey`: the encoded JSON has no `"st"`.
  - `testCodingRoundTripsStyles`: all 4 styles round-trip.
  - `testOldJSONDecodesBallpoint`: use a literal JSON without `st`, in both the `p` format and the legacy `pts` format.
  - `testTranslateScaleKeepStyle`.
  - `testPartialEraseKeepsStyle`: a dashed stroke cut in the middle gives 2 dashed pieces.
  - `testClipboardRoundTripKeepsStyle`: use a private named pasteboard.
  - `testDuplicateAndRecolorKeepStyle`.
  - `testUndoRedoKeepsStyle`.
- [ ] **Step 2:** Run `swift test --filter PenStyleModelTests > $LOG 2>&1`. Expected: it fails to compile.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `swift test --filter 'PenStyleModelTests|ClipboardTests|SelectionScaleTests|EditorTests' > $LOG 2>&1`. Expected: all pass. `swift build` has 0 warnings.
- [ ] **Step 5:** Commit `feat(pens): per-stroke pen style in model, coding and copy paths`.

### Task 2: Drawing the styles (geometry, renderer, live builder)

**Files:**
- Modify: `Sources/InkNoteCore/Rendering/StrokeGeometry.swift`: `make(kind:width:points:)` becomes `make(kind:style:width:points:)`; `geometry(for:)`
- Modify: `Sources/InkNoteCore/Rendering/PageRenderer.swift`: `draw(_:kind:color:in:)` (~166) and `drawPolyline` (~152)
- Modify: `Sources/InkNoteCore/Geometry/LiveStrokeBuilder.swift`: `init(kind:width:style:)`
- Modify: `Sources/InkNoteCore/Editor/CanvasInteraction.swift`:
  - pen `down` builds the builder with `editor.penStyle`;
  - the shape phase and hold-snap use `editor.penStyle`;
  - `ShapeGeometry.stroke` gains `style:`.
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift`: add `@Published public var penStyle: PenStyle = .ballpoint`. Persistence comes in Task 3.
- Test: `Tests/InkNoteCoreTests/PenStyleRenderingTests.swift` (new)

**Interfaces (Produces):**
- `StrokeGeometry` carries what the renderer needs for each style. That means width buckets for ballpoint, pencil and fountain, and a single continuous path plus dash lengths for dashed. Add fields as needed, for example `dash: [CGFloat]?` and `alpha: CGFloat`, and `grain: Bool` for pencil.
- `PageRenderer.draw(_ g: StrokeGeometry, kind:, color:, in:)` keeps its signature and reads the style information from `g`.
- `LiveStrokeBuilder(kind:width:style:)`. Its `geometry` for each style matches `StrokeGeometry.make` for the same points: same buckets and widths for fountain, same continuous dashed path, same pencil grain.
- `editor.penStyle` is used by the pen, the shape tool and hold-snap.

- [ ] **Step 1: Write the failing tests:**
  - `testFountainWidthFollowsDirection`: a horizontal segment and a 45° segment have different bucket widths. At θ = 45° the factor is 0.3. At θ = −45° (135°) it is 1.0.
  - `testDashedIsOneContinuousPathWithDash`: 200 points 0.5 pt apart give 1 path and dash `[3w, 2w]`. Render it to a bitmap and check that some pixels along the line are empty (Review Focus 4).
  - `testPencilDeterministic`: render the same stroke twice and at 2 offsets, aligned to page coordinates. The bitmaps are identical (Review Focus 3).
  - `testLiveMatchesCommittedPerStyle`: for each style, `LiveStrokeBuilder` geometry rendered to a bitmap equals `StrokeGeometry.make` rendered, within 1% of pixels differing.
  - `testShapeAndSnapUsePenStyle`.
  - `testHighlighterIgnoresStyle`.
- [ ] **Step 2:** Run `swift test --filter PenStyleRenderingTests > $LOG 2>&1`. Expected: it fails.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `swift test --filter 'PenStyleRenderingTests|PenStyleModelTests|LiveStrokeBuilderTests|ShapeInteractionTests|ShapeGeometryTests|ElementRenderingTests|CanvasInteractionTests' > $LOG 2>&1`. Expected: all pass. `swift build` has 0 warnings.
- [ ] **Step 5:** Commit `feat(pens): render pencil, fountain and dashed styles with matching live preview`.

### Task 3: Remembered settings and favourite pens (core)

**Files:**
- Create: `Sources/InkNoteCore/Editor/PenSettingsStore.swift`
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift`: init reads the store, and the property observers write to it
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift`
- Create: `Sources/InkNoteCore/Models/ColorMath.swift`. It provides `RGBA.hsb -> (h, s, b)`, `RGBA(hue:saturation:brightness:)` and `RGBA(hex:)` (an optional failable init that accepts `#RRGGBB` or `RRGGBB`, case-insensitive), plus `var hex: String` in `#RRGGBB` uppercase form.
- Test: `Tests/InkNoteCoreTests/PenSettingsTests.swift` (new). Update `ToolbarLayoutTests` only if it hardcodes sets.

**Interfaces (Produces):**
- `public struct PenPreset: Codable, Equatable, Identifiable, Sendable { id: UUID; color: RGBA; width: CGFloat; style: PenStyle }`, with `var label: String` such as "Bút máy · 3,2 pt". The width uses a Vietnamese decimal comma and is formatted with `%g`.
- `public final class PenSettingsStore`:
  - `init(defaults: UserDefaults)`, and `static let shared = PenSettingsStore(defaults: .standard)`;
  - `var pen: (color: RGBA, width: CGFloat, style: PenStyle)?` and `var highlighter: (color: RGBA, width: CGFloat)?`. They are nil when nothing has been saved. Each setter saves immediately.
  - `var presets: [PenPreset]`;
  - `@discardableResult func addPreset(color:width:style:) -> Bool` returns false when the list is full (12) or holds an exact duplicate;
  - `func removePreset(id:)`;
  - `static let maxPresets = 12`;
  - `var recentColors: [RGBA]` and `func noteRecentColor(_ c: RGBA)`. The list is capped at 8, the newest is first, duplicates move to the front, and alpha is stored as 1;
  - posts `PenSettingsStore.presetsDidChange` (a `Notification.Name`) on change.
- `NotebookEditor`:
  - gains an injectable `penSettings: PenSettingsStore`. It defaults to `.shared`, and tests pass a private-suite store;
  - at init it loads the pen and highlighter values when they are present;
  - `didSet` on `penColor`, `penWidth`, `penStyle`, `highlighterColor` and `highlighterWidth` saves them;
  - `func applyPreset(_ p: PenPreset)` sets color, width and style and `tool = .pen`;
  - `func saveCurrentPenAsPreset() -> Bool`.
- `ToolOptionSection` gains `.penStyle` and `.favorites`:
  - `sections(for: .pen)` returns `[.favorites, .colors, .widths, .penStyle, .pressure]`;
  - `sections(for: .shape)` returns `[.shapeKind, .colors, .widths, .penStyle]`.

- [ ] **Step 1: Write the failing tests:**
  - `testStoreRoundTripsPenAndHighlighter`: use a fresh suite name per test and remove the suite in tearDown.
  - `testNewEditorLoadsSavedPen`.
  - `testEditorChangeIsSavedAndSeenByNextEditor` (Review Focus 5).
  - `testAddPresetDedupAndCap12`.
  - `testRemovePreset`.
  - `testApplyPresetSetsPenAndTool`.
  - `testPresetLabelVietnamese`: `3.2` gives "Bút máy · 3,2 pt".
  - `testSectionsForPenAndShape`.
  - `testTestsNeverTouchStandardDefaults`: the store under test is not `.standard`. This is a guard on the test helper.
  - `testRecentColorsCapDedupOrder`.
  - `testHexParseAndFormat`: `#1a2B3c` and `1A2B3C` parse, while `#12345`, `GGGGGG` and an empty string give nil, and `hex` round-trips.
  - `testHSBRoundTrip`: a few colours, within 1/255.
- [ ] **Step 2:** Run `swift test --filter PenSettingsTests > $LOG 2>&1`. Expected: it fails to compile.
- [ ] **Step 3:** Implement. Make sure no existing test constructs a `NotebookEditor` that writes to `.standard`. If tests build editors with the default store, change the default for tests in a safe way, such as an explicit store in the test helpers, and say how in the report.
- [ ] **Step 4:** Run `swift test --filter 'PenSettingsTests|ToolbarLayoutTests|EditorTests|PenStyleModelTests' > $LOG 2>&1`. Expected: all pass. `swift build` has 0 warnings.
- [ ] **Step 5:** Commit `feat(pens): remembered pen settings and favourite pen presets`.

### Task 4: Style picker, ⭐ menu and SNAP

**Files:**
- Modify: `Sources/InkNote/Editor/ToolOptionsBar.swift` (the `.penStyle` and `.favorites` sections)
- Possibly modify: `Sources/InkNote/Theme/MenuControls.swift` (reuse `IconMenu`)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (new scene `pens`)

**Interfaces (Consumes):** `ColorMath` (hsb, hex), `PenSettingsStore.recentColors`/`noteRecentColor`, `PenStyle` (title, symbol), `editor.penStyle`, `editor.penSettings.presets`, `applyPreset`, `saveCurrentPenAsPreset`, `removePreset`, `PenSettingsStore.presetsDidChange`, `PenSettingsStore.maxPresets`, and `PenPreset.label`.

- [ ] **Step 1: `.penStyle`.** Use an `IconMenu` whose button symbol is the current style's symbol, with help "Kiểu nét". It lists the 4 styles with a checkmark on the current one, and setting a style updates `editor.penStyle`.
- [ ] **Step 2: `.favorites`.** Use an `IconMenu` with symbol `star` and help "Bút yêu thích". It contains:
  1. one item per preset, each with a small colour swatch image and `label`, which calls `applyPreset`;
  2. a divider, then "Lưu bút hiện tại", disabled when the list is full or the current pen is already saved;
  3. a "Xoá bút đã lưu" submenu with one item per preset, hidden when the list is empty.
  The menu must refresh when the presets change in another window (Review Focus 5).
- [ ] **Step 3: Custom colour popover.** Create `Sources/InkNote/Theme/ColorPickerPopover.swift` and make `CustomColorButton` (in `MenuControls.swift`) open it as a SwiftUI `.popover` instead of `ColorPanelBridge`. Every call site keeps its `onPick` and needs no changes. The popover contains:
  - an S/B square with a draggable knob;
  - a hue strip;
  - a preview swatch;
  - a hex `TextField`;
  - the recent colours row from `PenSettingsStore.shared.recentColors`.
  Each pick calls `onPick` once and `noteRecentColor`. A pick is a drag release, a hex Return, or a click on a recent swatch. Use Theme colours and spacing to match the toolbar. Check text editing (Review Focus 5): with a text box selection active, a pick colours the selection. If the popover steals focus, make the picks restore and target the text view's selection, and describe how in the report. Remove `ColorPanelBridge` if nothing uses it any more.
- [ ] **Step 3b: Add the SNAP scene `pens`.** It uses a scratchpad library and a private defaults suite (`INKNOTE_DEFAULTS_SUITE` or an equivalent that SNAP sets). It never uses `.standard`.
  1. Draw the same S-curve and a straight line in each of the 4 styles. Include one slow dashed stroke with many samples.
  2. Partially erase the dashed stroke.
  3. Capture `pens-page.png`.
  4. Save 2 presets. Log `SNAP pens styles=4 presets=2 dashed-pieces=2`.
  5. Draw the same strokes on a whiteboard at zoom 0.5 and at zoom 2, and capture `pens-board-05.png` and `pens-board-2.png`. Check that the pencil grain shows no tile seams.
  6. Capture the toolbar with the ⭐ menu open if that is practical. Otherwise capture the pen options bar as `pens-toolbar.png`.
  7. Open the colour popover from the pen's rainbow button and capture `pens-colorpicker.png`.
- [ ] **Step 4:** Run `swift build > $LOG 2>&1` (0 warnings). Run the SNAP scene and look at the PNGs. Re-run the Task 3 filtered tests.
- [ ] **Step 5:** Commit `feat(pens): pen style picker, favourite pens menu, in-app colour popover, SNAP scene`.
