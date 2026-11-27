# Geometry Tools Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pen hold-to-snap (line, triangle, rectangle, ellipse) plus a "Hình" tool that draws a line, arrow, rectangle, ellipse or triangle. Every shape is committed as one ordinary pen stroke.

**Architecture:**
- The pure geometry (shape outlines, densifying, the recogniser) lives in `InkNoteCore/Geometry/Shapes.swift`.
- `CanvasInteraction` gains a `.shape` phase and a token-based hold-snap API. Both phases feed the existing `live` `LiveStrokeBuilder`, so both canvases preview shapes with no rendering change.
- The views own only a one-shot hold timer and the UI: the palette and the kind picker.

**Tech Stack:** macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, XCTest.

**Spec:** docs/superpowers/specs/2026-11-27-geometry-tools-design.md

## Global Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published (never @Observable), no dependencies. UI strings in Vietnamese.
- Every shape is ONE pen `Stroke`:
  - `kind: .pen`, pressure 1 on every point, `color: editor.penColor`, `width: editor.penWidth`;
  - committed via `editor.addStroke`, which makes one undo step;
  - no model or file-format change.
- Shape outlines are densified to ≤ 1.5 pt point spacing and are NEVER passed through `InkMath.smooth`.
- Hold-to-snap is pen only. Hold delay 0.5 s, stillness tolerance 3 pt on screen (`3 / viewScale`). After a snap, drags are ignored until mouse-up. No match means no change.
- Shape tool:
  - key `s`, title "Hình", placed after `.highlighter` in `Tool.allCases`;
  - it shares `penColor` and `penWidth`;
  - ⇧ snaps a line or arrow to 45° steps and makes a rectangle, ellipse or triangle box square;
  - a drag under 2 pt on screen commits nothing.
- Triangle: apex at the top-middle of the box (y points down), base on the bottom edge. Arrow head: length `min(max(10, 3*width + 6), 0.4 * shaftLength)`, sides at ±28°.
- Test only the changed parts with `swift test --filter`, logs to files, 0 warnings. Full suite only at the end.
- SNAP never touches the user's real library (use `INKNOTE_LIBRARY_ROOT` under the scratchpad) or `NSPasteboard.general`. Commits carry no attribution lines. Never commit `.codegraph/`.

## Review Focus

1. **Sharp corners after commit and after scaling.** A committed rectangle or triangle renders with crisp corners and has no spline overshoot, also after a lasso scale ×2 (segments become 3 pt).
2. **Hold while drawing a real handwritten word.** Pausing mid-word must not turn a letter into a shape. The recogniser rejects open scribbles and anything with ≥ 5 corners that is not ellipse-like.
3. **Stale or late timers.** A timer that fires after mouse-up, after a tool change, after `reset`, or after the pointer moved again does nothing, because the token mismatches or the phase is not `.ink`.
4. **Whiteboard at far zoom.** The 3 pt stillness tolerance and the 2 pt minimum drag are on screen (`/ viewScale`). Live preview dirty rects cover both the old and new outline, so no ghost remains when a shape shrinks during the drag.
5. **Toolbar width.** Adding the tool button and the shape option set keeps `ToolbarLayout` correct (`testEveryOptionsStateIsMeasured`). The 1024 pt window still lays out without clipping.

---

### Task 1: Shape geometry and recogniser (pure)

**Files:**
- Create: `Sources/InkNoteCore/Geometry/Shapes.swift`
- Test: `Tests/InkNoteCoreTests/ShapeGeometryTests.swift` (new)

**Interfaces (Produces):**
- `public enum ShapeKind: String, CaseIterable, Identifiable, Sendable { case line, arrow, rectangle, ellipse, triangle }`
  - `title`: "Đường thẳng", "Mũi tên", "Chữ nhật", "Elip", "Tam giác"
  - `symbol`: `line.diagonal`, `arrow.up.right`, `rectangle`, `circle`, `triangle`
- `public enum ShapeGeometry`:
  - `static func outline(_ kind: ShapeKind, from a: CGPoint, to b: CGPoint, constrained: Bool, width: CGFloat) -> [CGPoint]`. The raw corner and vertex polyline, not yet densified.
    - Closed shapes repeat the first point at the end.
    - An arrow is `[tail, tip, headLeft, tip, headRight]`.
    - An ellipse uses 72 vertices.
  - `static func densified(_ pts: [CGPoint], spacing: CGFloat = 1.5) -> [InkPoint]`. Every gap is ≤ `spacing`, every original vertex is kept exactly, and every pressure is 1.
  - `static func stroke(_ kind: ShapeKind, from: CGPoint, to: CGPoint, constrained: Bool, color: RGBA, width: CGFloat) -> Stroke`. A convenience that builds a pen stroke from `densified(outline(...))`.
- `public enum RecognizedShape: Equatable { case line(CGPoint, CGPoint); case polygon([CGPoint]); case ellipse(CGRect) }`
  - `.polygon` is closed, has 3 or 4 corners, and is listed without repeating the first point.
  - `var outline: [CGPoint]`. A closed polygon repeats its first point at the end, and an ellipse uses 72 vertices.
- `public enum ShapeRecognizer { static func recognize(_ pts: [InkPoint]) -> RecognizedShape? }`. It checks, in this order:
  1. If the bbox diagonal is < 16, return nil.
  2. **Line.** When `StrokeOps.straightenedIfNearlyStraight` succeeds, return `.line` with its two points. That function already snaps to horizontal and vertical.
  3. **Open stroke.** If the distance from the first to the last point is > 20% of the bbox diagonal, return nil.
  4. **Corners.** Run Douglas–Peucker on the closed path with `epsilon = max(4, 0.04 × diag)`.
     - 3 corners gives a `.polygon` of those corners.
     - 4 corners gives a `.polygon`. When every edge is within 10° of horizontal or vertical, the polygon is the bbox rectangle, listed as `[minX,minY]`, `[maxX,minY]`, `[maxX,maxY]`, `[minX,maxY]`. Otherwise it is the 4 corners as drawn.
  5. **Ellipse.** Fit to the bbox centre and radii. When the mean |normalised radius − 1| is ≤ 0.12, return `.ellipse(bbox)`. When the radii are within 10% of each other, use a square rect of side = their mean, centred on the bbox centre.
  6. Otherwise return nil.

- [ ] **Step 1: Write the failing tests** in `ShapeGeometryTests`:
  - `testRectangleOutlineAndConstrained`. From (10,10) to (50,30), the outline is the 5 points (10,10), (50,10), (50,30), (10,30), (10,10). With `constrained: true` the box is 40×40.
  - `testTriangleApexTopMiddle`. From (0,0) to (40,30): (20,0), (40,30), (0,30), (20,0).
  - `testLineConstrainedSnaps45`. From (0,0) to (100,10) constrained, the end is (≈100.5, 0) or another 45° multiple that keeps the length.
  - `testArrowHeadLengthAndCap`. Width 2 on a 100 pt shaft gives a head of 12. A 20 pt shaft gives a head of 8.
  - `testDensifiedSpacingKeepsVertices`. Every gap ≤ 1.5, every input vertex is present, and pressures are all 1.
  - `testStrokeIsPen`. Kind `.pen`, with the given color and width.
  - `testRecognizeNoisyRectangle`. A 200×120 rectangle sampled every 2 pt with ±2 pt deterministic jitter, closed within 10 pt, gives the axis-aligned 4-corner `.polygon`, with each corner within 6 pt of the true one.
  - `testRecognizeTiltedQuadKeepsCorners`. A square rotated 30° gives 4 corners that are not axis-aligned.
  - `testRecognizeTriangle`.
  - `testRecognizeCircle`. Jittered, radius 60: `.ellipse` with a square rect.
  - `testRecognizeEllipse`. Radii 100×50: `.ellipse` with a 200×100 rect, ±8.
  - `testRecognizeLineSnapsHorizontal`.
  - `testRejectsOpenScribbleAndTiny`. A cursive "m" polyline gives nil, and a 10 pt shape gives nil (Review Focus 2).
  - `testRejectsStarFivePlusCorners`. A 5-point star gives nil.
- [ ] **Step 2:** Run `swift test --filter ShapeGeometryTests > $LOG 2>&1`. Expected: it fails to compile.
- [ ] **Step 3:** Implement `Shapes.swift`.
- [ ] **Step 4:** Run the same filter. Expected: all pass, with 0 warnings.
- [ ] **Step 5:** Commit `feat(shapes): shape outlines, densify and stroke recogniser`.

### Task 2: Shape tool state and interaction (core)

**Files:**
- Modify: `Sources/InkNoteCore/Models/Models.swift` (`Tool` enum, ~line 339)
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift`. Add a published `shapeKind` next to `penColor` (~line 30).
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift`
- Modify: `Sources/InkNoteCore/Editor/CanvasInteraction.swift`: `Phase`, `down`, `dragged`, `up`, `reset`, `finishInk`
- Test: `Tests/InkNoteCoreTests/ShapeInteractionTests.swift` (new). Update `ToolbarLayoutTests` only if it hardcodes tool counts.

**Interfaces:**
- Consumes (Task 1): `ShapeKind`, `ShapeGeometry.outline/densified/stroke`, `ShapeRecognizer.recognize`, `RecognizedShape.outline`.
- Produces:
  - `Tool.shape`: title "Hình", symbol `square.on.circle`, key `s`, placed right after `.highlighter`.
  - `NotebookEditor.shapeKind: ShapeKind`, `@Published`, default `.rectangle`.
  - `ToolOptionSection.shapeKind`, a new case. `sections(for: .shape)` returns `[.shapeKind, .colors, .widths]`. `widths(for: .shape)` returns the pen widths.
  - `CanvasInteraction`:
    - `Phase.shape(start: CGPoint)`. `down` with `.shape` clears the selection, sets `liveColor = penColor`, and starts the phase.
      - `dragged` rebuilds `live` as a new `LiveStrokeBuilder(kind: .pen, width: penWidth)` fed `densified(outline(...))`, with `constrained` = ⇧ held.
      - It returns the union of the old and new `live.bounds`.
      - Because `dragged(to:pressure:)` has no modifiers today, add `public var shiftHeld: Bool` that the views set from the event before each `dragged` and `up`.
    - `up` in `.shape`: if `hypot(p - start) * viewScale < 2`, commit nothing. Otherwise call `editor.addStroke(ShapeGeometry.stroke(...), to: pageID)`. Clear `live`.
    - `public static let holdDelay: TimeInterval = 0.5`.
    - `public private(set) var holdToken: Int`. It increments on pen `down`, and on every pen `dragged` whose point is more than `3 / viewScale` from the current hold anchor; that point becomes the new anchor.
    - `@discardableResult public func holdElapsed(token: Int) -> CGRect?`. It does nothing (returns nil) unless phase is `.ink`, the kind is `.pen`, the token matches, and no snap has happened yet. Otherwise it recognises `InkMath.smooth(live.points, radius: 0.8 / viewScale)`. On a match it replaces `live` with the densified `RecognizedShape.outline`, marks the stroke as snapped, and returns the dirty union.
    - While snapped, `dragged` returns nil and changes nothing. `finishInk` commits the snapped points as they are (no smoothing, no straighten).
    - `reset` clears the snap state.

- [ ] **Step 1: Write the failing tests** in `ShapeInteractionTests`, using the same editor and interaction setup as `SelectionScaleTests`:
  - `testShapeDragCommitsOnePenStroke`. Tool `.shape`, kind `.rectangle`, down (10,10), dragged (110,60), up. The page has 1 new stroke of kind `.pen` with the pen color and width, its bounds ≈ (10,10,100,50) (ignoring the width pad), and `canUndo` with one undo removing it.
  - `testShapeShiftMakesSquare`.
  - `testTinyShapeDragCommitsNothing`. Use `viewScale = 4`: a 0.4 world-unit drag commits nothing.
  - `testShapeLivePreviewDirtyCoversShrink`. Drag to (200,200) then to (50,50): the second dirty rect contains the first outline's bounds (Review Focus 4).
  - `testHoldSnapsRectangle`. Pen down, then feed a noisy rectangle via `dragged`. Call `holdElapsed(token: holdToken)`: it is non-nil, and the live points are the rectangle outline. A further `dragged` returns nil. After `up`, exactly 1 stroke whose points are a superset of the 4 corners.
  - `testHoldStaleTokenIgnored`. Capture the token, drag 10 pt, then `holdElapsed(old)` returns nil (Review Focus 3).
  - `testHoldAfterUpOrResetIgnored`.
  - `testHoldOnScribbleKeepsFreehand`.
  - `testHighlighterHoldDoesNothing`.
  - `testHoldToleranceIsOnScreen`. With `viewScale = 4`, a 0.5 world-unit move keeps the token, and a 1 world-unit move changes it.
  - `testShapeToolOptionsAndKey`. `sections(for: .shape)` returns `[.shapeKind, .colors, .widths]`, `Tool.shape.key == "s"`, and `Tool.allCases[2] == .shape`.
- [ ] **Step 2:** Run `swift test --filter 'ShapeInteractionTests' > $LOG 2>&1`. Expected: it fails to compile.
- [ ] **Step 3:** Implement. Fix every non-exhaustive `switch` over `Tool` in both targets with `swift build`: `.shape` behaves like `.pen` wherever the app asks "is this an ink tool" (for example the cursor), and like no-op elsewhere.
- [ ] **Step 4:** Run `swift build > $LOG 2>&1` (0 warnings), then `swift test --filter 'ShapeInteractionTests|ShapeGeometryTests|CanvasInteractionTests|ToolbarLayoutTests|SelectionScaleTests' > $LOG 2>&1`. Expected: all pass.
- [ ] **Step 5:** Commit `feat(shapes): shape tool, hold-to-snap interaction and options model`.

### Task 3: Palette, kind picker, hold timers and SNAP

**Files:**
- Modify: `Sources/InkNote/Editor/ToolOptionsBar.swift` (`.shapeKind` section; `colors(for:)` and `widths(for:)` bind `.shape` to `penColor`/`penWidth`)
- Modify: `Sources/InkNote/Editor/ToolPalette.swift`, only if anything beyond `ForEach(Tool.allCases)` is needed
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift` (mouseDown, mouseDragged, mouseUp ~360–400) and `Sources/InkNote/Whiteboard/WhiteboardView.swift` (~659–700)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift`, adding the scene `shapes`

**Interfaces (Consumes):** from Task 2, `Tool.shape`, `editor.shapeKind`, `ToolOptionSection.shapeKind`, `interaction.shiftHeld`, `holdToken`, `holdElapsed(token:)` and `CanvasInteraction.holdDelay`.

- [ ] **Step 1: Kind picker.** For `.shapeKind`, show 5 icon-only buttons in the same style as the existing pills or segmented control. Each has a `.help` tooltip with the kind's `title` and binds `editor.shapeKind`. The existing toolbar measuring picks up the new set by itself.
- [ ] **Step 2: Hold timer, in both views.**
  - After `down` and each `dragged`, if `interaction.holdToken` changed since the last schedule, invalidate the pending timer and schedule a one-shot `Timer` for `CanvasInteraction.holdDelay` (in `.common` run-loop mode, so it fires during the mouse-tracking loop).
  - The timer calls `interaction.holdElapsed(token:)` and invalidates the returned rect, the same way the view handles `dragged`'s dirty rect.
  - Invalidate the timer on mouse-up and on reset or view teardown.
  - Set `interaction.shiftHeld = event.modifierFlags.contains(.shift)` before each `dragged` and `up`.
- [ ] **Step 3: Cursor.** `.shape` uses the same cursor as `.pen`.
- [ ] **Step 4: Add the SNAP scene `shapes`.** It uses a scratchpad library and seeds a page:
  1. Draw each of the 5 kinds with the tool, using the interaction API directly.
  2. Add one pen hold-snapped noisy rectangle and one hold-snapped noisy circle.
  3. Lasso-select the rectangle and scale it ×2.
  4. Capture `shapes-page.png`.
  5. Do the same arrow and ellipse on a whiteboard and capture `shapes-board.png`.
  6. Log `SNAP shapes strokes=7 kinds=pen snapped=2 undo-steps=7`.
- [ ] **Step 5:** Run `swift build > $LOG 2>&1` (0 warnings). Run the SNAP scene and look at both PNGs: corners are sharp, including on the ×2 rectangle (Review Focus 1), and the arrow head is correct. Re-run the Task 2 filtered tests.
- [ ] **Step 6:** Commit `feat(shapes): shape kind picker, hold-to-snap timers, SNAP scene`.
