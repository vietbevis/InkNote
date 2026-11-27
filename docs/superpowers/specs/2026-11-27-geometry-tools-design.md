# Geometry tools: hold-to-snap and the "Hình" tool

Approved by the user on 2026-11-27 ("ok làm theo phương án A đi"). That means one new "Hình" tool with five shape kinds, plus hold-to-snap on the pen.

## Why

This is roadmap group 2, part 3. Clean lines, arrows and boxes are hard to draw by hand. Today only the highlighter can straighten a line, using the "Tự kẻ thẳng" toggle or ⇧. The plain pen has nothing like it.

## Goals

### 1. Hold-to-snap (pen only)

While drawing with the pen, the user holds the pointer still for **0.5 s** without lifting. If the stroke so far looks like a known shape, the preview immediately becomes that clean shape. On release, the clean shape is committed.

- The pointer counts as still while it stays within **3 pt on screen** of where it came to rest.
- After a snap, further movement is ignored until mouse-up. The shape stays as snapped.
- Shapes it recognises:
  - **Line.** A nearly horizontal or vertical line snaps exactly level or upright.
  - **Triangle.** Uses the drawn corners.
  - **Rectangle.** Axis-aligned when the edges are within 10° of the axes. Otherwise it keeps the four drawn corners.
  - **Ellipse.** An ellipse whose two axes are within 10% of each other becomes a circle.
- If nothing matches, the hold does nothing. The freehand stroke stays as drawn.
- The highlighter keeps today's straighten behaviour and gets no hold-to-snap.

### 2. The "Hình" tool

- One new tool button, "Hình", with key **s**. It sits after the highlighter in the palette.
- Its options bar holds:
  - a kind picker with Đường thẳng, Mũi tên, Chữ nhật, Elip and Tam giác;
  - the pen's colours and widths. The shape tool **shares `penColor` and `penWidth`** with the pen.
- To draw a shape, the user presses and drags. A live preview shows the exact result, and mouse-up commits it.
- **⇧ while dragging:**
  - a line or arrow snaps its angle to multiples of 45°;
  - a rectangle becomes a square, an ellipse becomes a circle, and a triangle sits in a square box.
- A drag shorter than 2 pt on screen commits nothing.
- **Triangle:** isosceles, with its apex at the middle of the top edge of the drag box and its base on the bottom edge. The page y axis points down.
- **Arrow:** a shaft plus a two-line head at the end where the drag stops. The head is `max(10, 3 × width + 6)` pt long, capped at 40% of the shaft. Each side is 28° off the shaft.

### Shared rules

- **Every shape, whether snapped or drawn with the tool, is stored as one ordinary pen `Stroke`.**
  - It is a polyline with pressure 1 and the current pen colour and width.
  - Eraser (whole stroke and partial), lasso, scale, ⌘C/⌘X/⌘V, recolour, undo and the whiteboard all work unchanged.
  - There is no model or file-format change.
- **Corners stay sharp.** The renderer runs a Catmull-Rom spline on any segment longer than 1.5 pt (`InkMath.interpolate`), so shape outlines are densified to ≤ 1.5 pt spacing. Shape points are never passed through `InkMath.smooth`.
- **One shape is one undo step.**
- Everything works the same on notebook pages and on the whiteboard.

## Non-goals

- Editable shape objects, such as dragging a rectangle's corner after it is drawn. After drawing, a shape is a stroke.
- Recognising arrows, stars or other polygons from hand drawing.
- Fill colours, dashed lines and connectors bound to objects. Connectors are group 3, and dashes are part 4.
- Hold-to-snap for the highlighter.

## Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published, no dependencies.
- UI strings are in Vietnamese.
- Recogniser, shape geometry and interaction logic live in InkNoteCore with unit tests. Test only the changed parts. Run the full suite at the end.
- SNAP never touches the user's real library or `NSPasteboard.general`.

## Approaches

1. **Shapes as ordinary pen strokes.** Chosen. Every existing feature works on them with no model change. The cost is that shapes can't be re-edited as shapes.
2. **A new `PageElement.shape` with parameters.** Rejected for now. It needs a model change, a new renderer path, and its own handling in eraser, lasso, scale, clipboard and hit-testing. That is far more work for re-editing the user did not ask for.
3. **Separate buttons for each kind, or hold-to-snap only.** Rejected by the user in favour of option A.

## Left to the builder

- The recogniser's exact thresholds, apart from the ones fixed above. Tests pin the behaviour on synthetic noisy shapes.
- The hold timer. It lives in the views. The core exposes a token-based API, so stale timers do nothing.
- The icons for the kind picker. Suggested SF Symbols: `line.diagonal`, `arrow.up.right`, `rectangle`, `circle`, `triangle`. The tool icon could be `square.on.circle`.
