# Lasso Scale Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Four corner handles let the user scale a lasso selection proportionally (strokes, images and text boxes), with a live preview and one undo step.

**Architecture:**
- Core adds pure scaling helpers on `Stroke`, `PageElement` and `TextContent`, plus `NotebookEditor.scaleSelection`.
- `CanvasInteraction` gains a `.scale` phase that exposes a live `selectionScale`. `RenderOptions` carries that scale, so both canvases preview the moving items under a transform, just as they already preview a move with `moveOffset`.
- Mouse-up commits the real geometry once.

**Tech Stack:** macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, XCTest.

**Spec:** docs/superpowers/specs/2026-11-27-lasso-scale-design.md

## Global Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published (never @Observable), no dependencies.
- UI strings are in Vietnamese.
- Scaling is proportional only, anchored at the corner opposite the dragged one. There is no rotation and no free stretch.
- Clamps:
  - the factor keeps the selection's longer side ≥ 12 pt;
  - stroke width ≥ 0.5 pt;
  - text run font size ≥ 4 pt.
- A single selected text box keeps today's bottom-right width handle (`resizeHandleRect`). Every other non-empty selection, including a single image, gets the four corner handles instead.
- One drag is exactly one undo step. A drag with a factor within 0.001 of 1 commits nothing.
- Test only the changed parts with `swift test --filter`. The full suite runs only at the end. Logs go to files, and there must be 0 warnings.
- SNAP never touches the user's real library or `NSPasteboard.general`.
- Commits carry no attribution lines. Never commit `.codegraph/`.

## Review Focus

1. **Preview equals result.** After mouse-up, the strokes, images and text are drawn exactly where the preview showed them, with the same stroke thickness and the same text size and line wrapping.
2. **Shrinking to the clamp.** Dragging a corner past the anchor, or collapsing to a tiny size, stops at 12 pt on the longer side. It never flips, never produces NaN, and never gives a zero-size frame.
3. **Mixed selection with highlighter strokes plus text.** Highlighter strokes scale their width too, and text keeps its bold, italic, colour and highlight while only the sizes change.
4. **Whiteboard at a far zoom level.** Handle hit areas stay 10 pt on screen (they use `viewScale`). The whiteboard's tile cache does not leave ghost copies of the pre-scale items.
5. **Undo and redo after a scale.** One ⌘Z returns the exact original geometry. ⌘C and ⌘D right after a scale act on the scaled items: the selection holds the new ids.

---

### Task 1: Core scaling geometry and interaction phase

**Files:**
- Modify: `Sources/InkNoteCore/Models/Models.swift`, near `Stroke.translated(by:)` (~line 94)
- Modify: `Sources/InkNoteCore/Models/RichText.swift`, for TextContent run font sizes
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift`, near `translateSelection(by:)` (~line 476)
- Modify: `Sources/InkNoteCore/Editor/CanvasInteraction.swift`: `Phase`, `lassoDown`, `dragged`, `up`, `selectionDisplayBounds`, `resizeHandleRect`
- Modify: `Sources/InkNoteCore/Rendering/PageRenderer.swift`: `RenderOptions`, plus the places that apply `moveOffset` to `movingIDs` (~lines 78, 91, 118, 123)
- Test: `Tests/InkNoteCoreTests/SelectionScaleTests.swift` (new)

**Interfaces (Produces):**
- `public struct SelectionScale: Equatable { anchor: CGPoint; factor: CGFloat }` with `var transform: CGAffineTransform`, which scales by `factor` about `anchor`.
- `Stroke.scaled(by s: CGFloat, about a: CGPoint) -> Stroke`. It gets a new id, the same as `translated` does. Points map through the transform, pressure is unchanged, and `width = max(0.5, width * s)`.
- `TextContent.scaledFontSizes(by s: CGFloat) -> TextContent`. Every run's `fontSize = max(4, fontSize * s)`. All other attributes stay unchanged.
- `PageElement.scaled(by s: CGFloat, about a: CGPoint) -> PageElement`. It keeps the same id. The frame maps through the transform. A text element also uses `scaledFontSizes(by:)`.
- `public static func SelectionScale.clampedFactor(_ f: CGFloat, bounds: CGRect) -> CGFloat`. It returns `max(f, 12 / max(bounds.width, bounds.height))`, and returns 1 for non-finite input or degenerate bounds.
- `NotebookEditor.scaleSelection(_ s: SelectionScale)`. It does ONE `mutatePage`: strokes are replaced by their `scaled` versions and elements by their `scaled` versions. Then the selection is set to the new stroke ids and the same element ids. It is a no-op when `abs(factor - 1) < 0.001`.
- `CanvasInteraction`:
  - `public enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }`
  - `public func scaleHandleRects(for b: CGRect) -> [Corner: CGRect]?`. It returns nil when there is no selection on this page, or when the selection is exactly one text element. Otherwise each value is `cornerHandle`-sized (10 pt on screen through `1 / viewScale`) and centred on the corresponding corner of `b`, where `b` is the padded display box.
  - `Phase.scale(corner: Corner, anchor: CGPoint, original: CGRect)`. `original` is `editor.selectionVisualBounds()`, unpadded. `anchor` is the opposite corner of `original`.
  - `public private(set) var selectionScale: SelectionScale?`. It is non-nil only during `.scale`.
  - The drag factor is the projection of `(p - anchor)` onto `(draggedCorner - anchor)`, divided by `|draggedCorner - anchor|²`, then `clampedFactor`.
  - `up` calls `editor.scaleSelection` and clears `selectionScale`.
  - `selectionDisplayBounds()` applies `selectionScale.transform` to the box during `.scale`.
  - In `lassoDown`, hit-testing of a handle (inflated by 4 pt on screen, like today) comes before the move check.
  - `resizeHandleRect` now returns non-nil ONLY for a single text element.
- `RenderOptions.selectionScale: SelectionScale?`. Wherever `moveOffset` is applied to `movingIDs`, also concatenate `selectionScale.transform` when it is set. This applies to the drawing and to the bounds/frames used for culling.

- [ ] **Step 1: Write the failing tests** in `SelectionScaleTests`:
  - `testStrokeScaledAboutAnchor`: point (10,10) scaled by 2 about (0,0) becomes (20,20). The width doubles, the pressure is kept and the id is new.
  - `testStrokeWidthClamp`: width 0.6 at s = 0.1 gives 0.5.
  - `testTextScalesFontsKeepsStyles`: runs 16 pt bold and 12 pt red, at ×1.5, become 24 pt bold and 18 pt red. At ×0.1 the floor is 4.
  - `testImageFrameScaled`.
  - `testClampedFactor`: for bounds 100×50, a factor of 0.01 clamps to 0.12. NaN, and also zero-size bounds, give 1.
  - `testScaleSelectionOneUndoStep`: a mixed stroke + image + text selection at ×2 about the top-left. Check the geometry, check that the selection holds the new stroke ids, and check that one `undo()` restores the original exactly (Review Focus 5).
  - `testScaleNoOpNearOne`: a factor of 1.0005 does not change `canUndo`.
  - `testInteractionCornerDragScales`: on a selection with bounds (100,100,100,100), `down` on the bottom-right handle then `dragged` to (300,300) gives `selectionScale.factor == 2` with anchor (100,100). `up` commits.
  - `testDragPastAnchorClamps` (Review Focus 2).
  - `testSingleTextKeepsWidthHandle`: `scaleHandleRects` is nil and `resizeHandleRect` is non-nil. `testSingleImageGetsCorners`: the reverse.
  - `testHandleSizeFollowsViewScale`: at `viewScale = 4` the handle is 2.5 units wide.
- [ ] **Step 2:** Run `swift test --filter SelectionScaleTests > $LOG 2>&1`. Expected: it fails to compile.
- [ ] **Step 3:** Implement the interfaces above.
- [ ] **Step 4:** Run `swift test --filter 'SelectionScaleTests|CanvasInteractionTests|EditorTests|ElementRenderingTests' > $LOG 2>&1`. Expected: all pass.
- [ ] **Step 5:** Commit `feat(scale): proportional lasso scale geometry, interaction phase and render transform`.

### Task 2: Canvas handles, live preview, label and SNAP

**Files:**
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift`. Render options are built around line 107 (moveOffset/overrideFrames), and the handle is drawn around line 169.
- Modify: `Sources/InkNote/Whiteboard/WhiteboardView.swift`. Options are built around lines 502–543, including the dirty-query union, and the handle around line 586.
- Modify: the cursor code in both views (`CanvasCursor.swift` if that is where it lives).
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` to add the scene `scale`.

**Interfaces (Consumes):** from Task 1, `scaleHandleRects(for:)`, `selectionScale`, `RenderOptions.selectionScale`, `selectionDisplayBounds()` and `Corner`.

- [ ] **Step 1: Pass `interaction.selectionScale` into the render options** next to `moveOffset`, in both canvases.
  - Union the dirty and culling region with the pre-scale and post-scale boxes, so that no ghost remains (Review Focus 4).
  - On the whiteboard, treat a scaling selection exactly like a moving one: excluded from tiles and drawn in the live layer.
- [ ] **Step 2: Draw the four handles** from `scaleHandleRects`, with the same look as the existing handle, whenever they are non-nil. Keep drawing the single-text handle from `resizeHandleRect`.
- [ ] **Step 3: Draw the percentage label** during `.scale`: `"\(Int((factor * 100).rounded()))%"`. Use system font 11 pt on screen, Theme colours, on a small rounded pill placed 8 pt outside the dragged corner, and keep it on screen.
- [ ] **Step 4: Cursors.** Hovering a corner handle shows `NSCursor.frameResize(position:directions: .all)` for that corner on macOS 15+, and `.crosshair` on 14.
- [ ] **Step 5: Add the SNAP scene `scale`.** It works on a scratchpad library, never the real one. It seeds a page with a pen stroke, a highlighter stroke, an image and a text box, lasso-selects all of them and drives the interaction:
  1. `down` on the bottom-right handle, `dragged` to ×1.5, then capture `scale-live.png`.
  2. `up`, then capture `scale-done.png`.
  3. Log `SNAP scale factor=1.50 strokes=2 undo-steps=1`.
  4. `undo`, then log `SNAP scale undo restored=true`.
  5. Do the same drag on a whiteboard and capture `scale-board.png`.
- [ ] **Step 6:** Run `swift build > $LOG 2>&1`, expecting 0 warnings. Run the SNAP scene and look at the PNGs: the live preview and the result must match (Review Focus 1). Re-run the Task 1 filtered tests.
- [ ] **Step 7:** Commit `feat(scale): corner handles, live scale preview with percentage, cursors, SNAP scene`.
