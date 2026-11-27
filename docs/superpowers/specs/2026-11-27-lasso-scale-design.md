# Lasso scale (resize the selection)

Approved by the user on 2026-11-27: "làm phần phóng to thu nhỏ thôi, xoay không cần". Rotation is dropped.

## Why

Roadmap group 2, part 2. A lasso selection can be moved, copied and deleted, but only a single image or text box can be resized (one bottom-right handle). Strokes can't be resized at all.

## Goals

- **Four corner handles** on the selection box whenever the selection is anything other than a single text box. Dragging a corner scales the whole selection **proportionally**, anchored at the opposite corner.
- **Everything in the group scales by the same factor:**
  - Strokes: their points, and the stroke width.
  - Images: their frame.
  - Text boxes: their frame and every run's font size, so the box looks the same, only bigger or smaller.
- **A single text box keeps today's behaviour.** Its one bottom-right handle changes the width and the text reflows.
- **A single image** gets the four corner handles. They replace today's bottom-right handle and stay proportional.
- **A live preview while dragging** shows exactly what the result will be, plus a small percentage label (for example "120%") near the dragged handle.
- **One drag is one undo step.**
- Works the same on notebook pages and on the whiteboard.

## Non-goals

- Rotation.
- Non-proportional (free) stretch.
- Snapping to grid or guides (roadmap group 3).

## Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published, no dependencies.
- UI strings are in Vietnamese.
- Core logic goes in InkNoteCore with unit tests. Test only the changed parts, and run the full suite only at the end.
- Limits:
  - The scale factor is clamped so the selection's longer side stays at least 12 pt.
  - Stroke width never drops below 0.5 pt.
  - Text font size never drops below 4 pt.
- SNAP never touches the user's real library or `NSPasteboard.general`.

## Approaches

1. **Preview with a context transform, then commit real geometry.** Chosen. The canvas draws the moving items under a scale transform during the drag, the same way it already draws a move with an offset. On mouse-up the editor rewrites the points, widths, frames and font sizes once. The preview is exactly what you get, because a uniform scale of a stroke equals scaling its points and width.
2. **Re-compute real geometry on every mouse move.** Rejected. It mutates the notebook dozens of times per drag, which is costly and makes the undo history messy.
3. **Store a per-item transform in the model.** Rejected. It means changes to the model and to every renderer, which is heavier than this feature needs.

## Left to the builder

- Handle look: the same 10 pt squares as the existing handle.
- Cursor: diagonal resize cursors on macOS 15+, and a crosshair on 14, like the text resize handle.
- Exact placement of the percentage label.
