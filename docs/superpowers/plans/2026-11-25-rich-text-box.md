# Hộp chữ nhiều kiểu — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Text boxes with per-range styles (size, bold, italic, underline, colour), box fill and alignment, and width+height resize via the single corner handle, in both notebook and whiteboard.

**Architecture:**
- `TextContent` gains UTF-16 `runs`, `fill` and `align`. These are pure value types in InkNoteCore, with pure functions for normalising and applying style changes.
- CoreText renders the runs off-main.
- A bridge converts to and from `NSAttributedString` for the editing `NSTextView`.
- `NotebookEditor.applyTextStyle` routes a change to the editing host, else to the selected boxes (diff undo), else to the defaults.

**Tech Stack:** Swift 5 mode (6.2 toolchain), SwiftPM, AppKit, SwiftUI, CoreText, XCTest.

**Spec:** docs/superpowers/specs/2026-11-25-rich-text-box-design.md

## Global Constraints
- macOS 14 floor; guard newer APIs with `#available`. No third-party dependencies.
- UI strings in Vietnamese.
- The tile drawing path stays AppKit-free (CoreText/CoreGraphics only) and safe off-main. Model types are `Sendable`.
- Old files must decode: every new field uses `decodeIfPresent`. Keep writing `string`, `fontSize`, `color` and `bold` so older builds still read new files.
- Undo goes through the existing `mutatePage` / PageDiff path.
- Process:
  - redirect build and test output to the scratchpad `logs/*.log` and read only the result lines;
  - never touch `~/Library/Application Support/InkNote` (use `INKNOTE_LIBRARY_ROOT`);
  - one commit per task, never stage `.codegraph`, no attribution lines.
- TDD: red with a real failing assertion, not just a compile error, wherever logic is in InkNoteCore.

## Review Focus
1. Vietnamese combining marks and emoji (surrogate pairs) in styled text. Run boundaries are UTF-16 and must survive NSTextView round-trips without corrupting text. Test in Task 1 and Task 2.
2. A legacy notebook with text elements (no `runs`, `fill` or `align`) opens, renders as before, and re-encodes with the base fields intact. Test in Task 1.
3. Undoing a whole-box style change, or a resize, restores the exact previous content and frame. Test in Task 4 and Task 3.
4. Typing inside or next to a styled run keeps that run's style after commit. This is the bridge round-trip of `NSTextView` output. Test in Task 2.
5. The box fill extends beyond `frame`. Moving or deleting a filled box on the whiteboard must leave no fill ghost on tiles, and dirty and tile rects must use `visualBounds`. Test in Task 2.

---

### Task 1: Rich text model

**Files:**
- Create: `Sources/InkNoteCore/Models/RichText.swift`
- Modify: `Sources/InkNoteCore/Models/Models.swift:143-152` (`TextContent`)
- Test: `Tests/InkNoteCoreTests/RichTextTests.swift`

**Interfaces:**
- Produces:
  - `public struct TextStyle: Codable, Hashable, Sendable { var fontSize: CGFloat; var bold, italic, underline: Bool; var color: RGBA }`
  - `public struct TextRun: Codable, Hashable, Sendable { var length: Int; var style: TextStyle }` (length in UTF-16 units)
  - `public enum TextAlign: String, Codable, Sendable, CaseIterable { case left, center, right }`
  - `public enum TextStyleChange: Equatable, Sendable { case fontSize(CGFloat), fontSizeStep(Int), bold, italic, underline, color(RGBA), fill(RGBA?), align(TextAlign) }`
  - `public struct MixedTextStyle: Equatable, Sendable { var fontSize: CGFloat?; var bold, italic, underline: Bool; var color: RGBA? }`. A nil size or colour means mixed. The bool flags mean "all on".
  - On `TextContent`:
    - `var runs: [TextRun]?`, `var fill: RGBA?`, `var align: TextAlign`;
    - `var baseStyle: TextStyle { get set }`, which maps to `fontSize`, `color`, `bold` and a new `italic` / `underline`;
    - `func effectiveRuns() -> [TextRun]` (nil → one run of `baseStyle`; empty string → `[]`);
    - `func normalized() -> TextContent`;
    - `func styles(in range: NSRange?) -> MixedTextStyle`;
    - `func applying(_ change: TextStyleChange, to range: NSRange?) -> TextContent` (nil range = whole box);
    - `static let fontSizeSteps: [CGFloat] = [10, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48, 64]`.

- [ ] **Step 1: Write the failing tests** in `RichTextTests`:
  - `testLegacyJSONDecodesWithoutRuns`: decode `{"string":"Xin chào","fontSize":18,"color":{…},"bold":true}`. Assert `runs == nil`, `fill == nil`, `align == .left`, `effectiveRuns() == [TextRun(length: 8, style: base with bold)]`. Encode it again and assert the JSON still has the `fontSize` and `bold` keys.
  - `testApplyBoldToMiddleSplitsRuns`: "ABCDEF", bold on `NSRange(2, 2)`. Assert the runs have lengths `[2, 2, 2]` and bold `[false, true, false]`.
  - `testToggleBoldOffWhenAllBold`: apply `.bold` twice to the same range and assert the result equals the normalized original.
  - `testNormalizedMergesAndFixesLength`: adjacent equal runs merge. If the total length differs from `(string as NSString).length`, the last run is trimmed or extended. Zero-length runs are dropped.
  - `testWholeBoxChangeUpdatesBaseAndRuns`: `.fontSize(24)` with a nil range sets every run's size and `baseStyle.fontSize` to 24.
  - `testFontSizeStep`: from 16, `.fontSizeStep(+1)` gives 18 and `.fontSizeStep(-1)` gives 14. From 64, `+1` stays at 64.
  - `testFillAndAlignAreBoxLevel`: `.fill(RGBA)` and `.align(.center)` with any range change only `fill` and `align`.
  - `testStylesInRangeReportsMixed`: a range spanning sizes 16 and 24 gives `fontSize == nil`; `bold` is true only if the whole range is bold.
  - `testCombiningMarksAndEmojiLengths`: `"Tiếng Việt 👍🏽"` built with decomposed marks (`"e\u{0302}\u{0301}"`). Apply `.color` to the range of the emoji (via `NSString` range). Assert the run lengths sum to `(s as NSString).length` and the string is unchanged.
- [ ] **Step 2: Run** `swift test --filter RichTextTests > $S/logs/t1.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement** the types above. `applying` with a range on a nil-`runs` content first materialises `effectiveRuns()`. The range is clamped to the string length. For toggles, "on" means every run intersecting the range has the flag set. Always return `normalized()`.
- [ ] **Step 4: Run** the filter again. Expected: PASS. Then run the full `swift test`; expected: all green.
- [ ] **Step 5: Commit** `feat(core): rich text model (runs, fill, align)`.

### Task 2: CoreText rendering, AppKit bridge, visual bounds

**Files:**
- Modify: `Sources/InkNoteCore/Rendering/TextMetrics.swift`, `Sources/InkNoteCore/Rendering/PageRenderer.swift:~73,~228`, `Sources/InkNoteCore/Models/PageDiff.swift:62-63`, `Sources/InkNoteCore/Editor/CanvasInteraction.swift:~86` (hit test). Also change every other place that unions or invalidates `element.frame` for drawing or dirtying (grep `\.frame` in Editor/, Rendering/, Geometry/SpatialGrid) to use `visualBounds`.
- Create: `Sources/InkNoteCore/Rendering/RichTextBridge.swift`
- Test: `Tests/InkNoteCoreTests/RichTextRenderingTests.swift`

**Interfaces:**
- Consumes: Task 1 types.
- Produces:
  - `TextMetrics.contentHeight(_ tc: TextContent, width: CGFloat) -> CGFloat`. This replaces `height`; keep `height` as a deprecated forwarder only if callers remain.
  - `TextMetrics.draw(_ tc: TextContent, in frame: CGRect, _ ctx: CGContext)`, which now draws the fill first.
  - `TextMetrics.fillOutset: CGSize = (8, 6)` and `TextMetrics.fillCornerRadius: CGFloat = 6`.
  - `extension PageElement { var visualBounds: CGRect }`: the frame, outset by `fillOutset` when the text has a fill.
  - Bridge (AppKit, main thread):
    - `TextMetrics.attributedString(_ tc: TextContent) -> NSAttributedString` (NSFont with traits, `.underlineStyle`, `.foregroundColor`, paragraph alignment);
    - `TextContent(attributed: NSAttributedString, keeping box: TextContent)`, which reads runs back via `enumerateAttributes` and keeps `fill` and `align` from `box`;
    - `TextMetrics.typingAttributes(_ style: TextStyle, align: TextAlign) -> [NSAttributedString.Key: Any]`.

- [ ] **Step 1: Write the failing tests:**
  - `testBridgeRoundTripPreservesRuns`: three runs (bold red 24 / plain 16 / italic underline blue 16) plus `align .center` and a fill. `TextContent(attributed: attributedString(tc), keeping: tc) == tc`.
  - `testRoundTripAfterSimulatedTyping`: take the attributed string, insert "xyz" inside run 2 using run 2's attributes (what NSTextView does), convert back, and assert the run lengths are `[l1, l2 + 3, l3]` with the styles unchanged.
  - `testRoundTripVietnameseEmoji`: the Task 1 string round-trips with identical runs.
  - `testContentHeightGrowsWithLargerRun`: making one word 48 pt increases `contentHeight` compared with all 16 pt at the same width.
  - `testDrawFillPaintsOutsetArea`: render a 200×60 box with a red fill into a bitmap context. The pixel at (frame.minX − 4, frame.midY) is red; the pixel at (frame.minX − 12, …) is clear.
  - `testVisualBoundsIncludesFill`, and `testPageDiffDirtyRectUsesVisualBounds`: a removed filled element's dirty rect contains `visualBounds`.
  - `testConcurrentRichDrawing`: draw rich content from 4 threads 50× each without crashing (same pattern as the existing CoreText concurrency test).
- [ ] **Step 2: Run** `swift test --filter RichTextRenderingTests`. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - Fonts: use `CTFontCreateUIFontForLanguage(.system, size, nil)`, then `CTFontCreateCopyWithSymbolicTraits` for bold and italic. If italic is unavailable, fall back to a skew matrix `CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)`.
  - Use `kCTParagraphStyleAttributeName` with the alignment.
  - In the bridge, map NSFont traits with `NSFontManager.shared.traits(of:)`.
- [ ] **Step 4: Run** the filter, then the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): render rich text runs, fill and alignment`.

### Task 3: Width + height resize for text boxes

**Files:**
- Modify: `Sources/InkNoteCore/Editor/CanvasInteraction.swift:~118-125` (`.resize`) and the `up` handling of resize. Also modify `NotebookEditor.commitText` and every text-frame computation at `NotebookEditor.swift:~692-700`, `SampleLibrary.swift:114`, and `PageCanvasView`/`WhiteboardView` `commitTextEditing`.
- Test: `Tests/InkNoteCoreTests/CanvasInteractionTests.swift`

**Interfaces:**
- Produces: `TextContent.fittedFrame(_ frame: CGRect) -> CGRect`, which gives `width = max(24, frame.width)` and `height = max(frame.height, contentHeight(width))`. Every text commit and every style change uses it.

- [ ] **Step 1: Write the failing tests:**
  - `testResizeTextChangesWidthAndHeight`: drag the handle +100,+80 on a box whose content is shorter than the new height. The final frame has both width and height increased by those amounts.
  - `testResizeTextHeightClampedToContent`: drag −500 in y. The height equals `contentHeight` at the new width.
  - `testResizeImageKeepsAspect`: unchanged image behaviour.
  - `testUndoResizeRestoresFrame`.
  - `testCommitKeepsTallerUserHeight`: committing shorter text keeps the user's taller frame height.
- [ ] **Step 2: Run** the tests. Expected: FAIL on the first, second and fifth.
- [ ] **Step 3: Implement.** For text: `h = max(contentHeight(w), original.height + (p.y - start.y))`. In both canvases, a selected text box must look exactly like a selected image: a dashed border and one corner handle, drawn through the same drawing code. Also, when exactly one text box is selected, its frame should be shown without the extra selection padding mismatch.
- [ ] **Step 4: Run** the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat: resize text boxes in width and height`.

### Task 4: Style routing in the editor

**Files:**
- Create: `Sources/InkNoteCore/Editor/TextStyleState.swift`
- Modify: `Sources/InkNoteCore/Editor/PageCanvasHost.swift`, `Sources/InkNoteCore/Editor/NotebookEditor.swift` (replace the `textSize`-only defaults; `recolorSelection` keeps working)
- Test: `Tests/InkNoteCoreTests/TextStyleRoutingTests.swift`

**Interfaces:**
- Produces:
  - `PageCanvasHost` gains `func applyTextStyle(_ change: TextStyleChange) -> Bool`. It returns true when that host has an active text editor and handled the change. Add a default `extension PageCanvasHost { func applyTextStyle(_:) -> Bool { false } }`.
  - `public final class TextStyleState: ObservableObject { @Published var current: MixedTextStyle; @Published var fill: RGBA?; @Published var align: TextAlign; @Published var isEditing: Bool }`, exposed as `editor.textStyle`.
  - `NotebookEditor`:
    - `var textDefaults: TextContent` (empty string, carrying the base style, fill and align for new boxes);
    - `func applyTextStyle(_ change: TextStyleChange)`;
    - `func selectedTextElements() -> [(pageID: UUID, element: PageElement)]`;
    - `func refreshTextStyleState()`, which updates `textStyle` from the editing host (hosts push via `editor.textStyle`) or the selection or the defaults.
  - Keep `textSize` as a computed bridge to `textDefaults.fontSize` if UI code still binds to it.
  - `applyTextStyle` order:
    1. Ask the registered hosts; the first that returns true wins.
    2. Otherwise, if any text elements are selected, apply `applying(change, to: nil)` to each in one `mutatePage` per page and refit each frame with `fittedFrame`.
    3. Otherwise, update `textDefaults`.
    In every case, call `refreshTextStyleState()` afterwards.

- [ ] **Step 1: Write the failing tests:**
  - `testRoutesToEditingHostFirst`: a fake host returns true. The page content is unchanged and the host recorded the change.
  - `testAppliesToSelectedBoxesWithUndo`: select a text element and apply `.bold`. All runs are bold. `undo()` restores the exact previous `TextContent` and frame.
  - `testFillChangeRefitsAndDirtiesVisualBounds`: the dirty rect reported to the host contains the new `visualBounds`.
  - `testDefaultsWhenNothingSelected`: `.fontSize(32)` with no selection and no editing makes new boxes from `textDefaults` use 32.
  - `testStateReflectsSelection`.
- [ ] **Step 2: Run** the tests. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): route text style changes (editing, selection, defaults)`.

### Task 5: Rich editing in both canvases

**Files:**
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift` (`beginTextEditing` ~444, `commitTextEditing` ~508) and `Sources/InkNote/Whiteboard/WhiteboardView.swift` (`beginTextEditing` ~653, `commitTextEditing` ~719). Shared code goes into a new `Sources/InkNote/Canvas/RichTextEditing.swift`, a helper that configures the NSTextView and applies a `TextStyleChange` to it. Do not duplicate it across the two views.

**Interfaces:**
- Consumes: the Task 2 bridge, Task 3 `fittedFrame`, Task 4 `applyTextStyle` and `TextStyleState`.
- Produces: `RichTextEditing.configure(_ tv: NSTextView, content: TextContent, zoom: CGFloat)`, `RichTextEditing.apply(_ change: TextStyleChange, to tv: NSTextView, box: inout TextContent)` and `RichTextEditing.mixedStyle(of tv: NSTextView) -> MixedTextStyle`.

- [ ] **Step 1:** Configure the text view:
  - `isRichText = true` and `allowsUndo = true`;
  - content from `attributedString`;
  - fill drawn as the text view's background (`drawsBackground` with the fill colour) when it is set, otherwise the existing subtle backing;
  - on the whiteboard, font sizes scale by zoom (existing behaviour), so convert sizes by the zoom factor on both load and commit.
- [ ] **Step 2:** Implement `applyTextStyle` in both hosts:
  - with a selection, use `textStorage` attribute edits wrapped in `shouldChangeText(in:)` / `didChangeText()` so the text view's own undo works;
  - with no selection, change `typingAttributes`;
  - box-level `fill` and `align` change the local box state and the paragraph style.
  - After each change, and in `textViewDidChangeSelection`, push `mixedStyle` into `editor.textStyle` and resize the overlay to `fittedFrame`.
- [ ] **Step 3:** On commit, `TextContent(attributed:keeping:)` → `fittedFrame` → `editor.commitText`.
- [ ] **Step 4:** Verify:
  - `swift build` and the full `swift test` are green;
  - add a styled text sample (mixed bold/colour/size, fill, centred) to `SampleLibrary` in both the notebook and the whiteboard samples;
  - snapshot with `INKNOTE_SNAPSHOT_DIR`, then Read the downscaled PNGs and check that the styles render on both.
- [ ] **Step 5: Commit** `feat: rich text editing in notebook and whiteboard`.

### Task 6: Text options UI

**Files:**
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift`, `Sources/InkNote/Editor/ToolOptionsBar.swift` (add `TextStyleControls`, `TextFillControls` and `TextAlignControls`; extract them to `Sources/InkNote/Editor/TextOptions.swift` if ToolOptionsBar grows past ~200 lines), and `Sources/InkNote/Editor/ShortcutHelp.swift`.
- Test: `Tests/InkNoteCoreTests/ToolOptionsModelTests.swift`

**Interfaces:**
- Consumes: `editor.textStyle` (`TextStyleState`), `editor.applyTextStyle`.
- Produces:
  - `ToolOptionSection` new cases `.textStyle`, `.textFill` and `.textAlign`;
  - `sections(for:hasSelection:selectionHasText:)`, where `selectionHasText` defaults to false;
  - `.text` → `[.colors, .textSize, .textStyle, .textFill, .textAlign]`;
  - `.lasso` with a selection and `selectionHasText` → `[.recolor, .textSize, .textStyle, .textFill, .textAlign, .duplicate, .delete]`.

- [ ] **Step 1: Write the failing tests:** the two section lists above; lasso without text is unchanged; no duplicate sections for any combination.
- [ ] **Step 2: Run** the tests. Expected: FAIL.
- [ ] **Step 3: Implement** the model, then the controls:
  - size: `−` · a size menu (`TextContent.fontSizeSteps`, showing "—" when mixed) · `+`;
  - B / I / U `IconButton`s, selected = all on, with help text "Đậm (⌘B)", "Nghiêng (⌘I)", "Gạch chân (⌘U)";
  - fill: a "Không nền" swatch plus 6 light swatches (pale yellow, pink, blue, green, purple, grey) plus a ColorPicker;
  - alignment: 3 icon buttons (`text.alignleft`, `text.aligncenter`, `text.alignright`).
  - Text colour swatches call `applyTextStyle(.color)`.
  - ⌘B / ⌘I / ⌘U work while editing (NSTextView default font-panel actions are acceptable, provided the state updates).
  - Add these shortcuts to ShortcutHelp.
  - Vietnamese accessibility labels on every control.
- [ ] **Step 4: Verify:**
  - the full suite is green;
  - snapshot the text tool palette in light and dark (extend the SnapshotDriver tool loop if needed) and check that the palette fits at 1280 pt width without clipping.
- [ ] **Step 5: Commit** `feat(ui): text style, fill and alignment controls`.
