# Pen styles, favourite pens and remembered pen settings

Approved by the user on 2026-11-28 with the words "ok làm theo phương án A đi". They chose a ⭐ menu for favourite pens and a "Kiểu nét" picker on the pen. Later the same day they added an in-app colour popover to replace the macOS colour panel.

## Why

This is roadmap group 2, part 4, the last part of group 2. A custom colour picker already exists: the rainbow button at the end of the swatches opens the macOS colour panel. What is missing:

- pen styles beyond the plain ballpoint;
- quick recall of a pen the user likes;
- remembering the pen setup between launches. Today every launch resets the colour and width.

## Goals

- **Pen styles.** A new per-stroke style for pen strokes. The style is fixed when the stroke is drawn.
  - **Bút bi (ballpoint).** Today's look, and the default.
  - **Bút chì (pencil).** A slightly translucent, grainy line, like graphite. The grain must be identical every time the stroke is drawn: on a page, in whiteboard tiles, in PNG and PDF exports and in thumbnails. It must not shimmer or shift while scrolling.
  - **Bút máy (fountain).** A calligraphic nib at a fixed 45°. Width follows the direction of travel, `width × (0.3 + 0.7 × |sin(θ − 45°)|)`, times the pressure factor. θ is measured as the eye sees it, with y pointing up. Thin strokes go along the nib (up-right) and thick strokes go across it (down-right), as with a real italic nib.
  - **Nét đứt (dashed).** A constant-width line, ignoring pressure. Dashes are `3 × width` on and `2 × width` off, and follow the stroke continuously. They must not restart at every sampled point.
  - The highlighter has no styles.
- **A "Kiểu nét" picker** in the pen's options bar. It is one icon menu button with the four styles. The **Hình** tool shows the same picker and uses the same style, so a dashed rectangle is possible. Hold-to-snap shapes keep the current style.
- **Favourite pens: one ⭐ menu button** in the pen's options bar.
  - The menu lists the saved pens. Each entry shows a colour swatch and its width and style, for example "Bút máy · 3,2 pt".
  - Choosing one sets the pen colour, width and style, and switches to the pen tool.
  - "Lưu bút hiện tại" adds the current pen. A pen identical to a saved one is not added twice. At most **12** pens can be saved; when the list is full, that item is disabled.
  - A "Xoá bút đã lưu" submenu removes one pen.
  - The list is app-wide and shared by all windows and tabs. It is saved between launches.
- **Remembered pen settings.** The app remembers the pen colour, width and style, and the highlighter colour and width, across launches. They are app-wide, so the most recent change wins.
- **Preview equals result.** The live stroke while drawing looks exactly like the committed stroke, for every style.
- **In-app custom colour popover**, added by the user on 2026-11-28 because the macOS colour panel is awkward to use. The rainbow button opens an in-app popover in place of `NSColorPanel`, everywhere that button is used: pen, highlighter, text colour and text highlight. The popover holds:
  - a saturation/brightness square and a hue strip;
  - a large preview swatch;
  - a hex field (`#RRGGBB`);
  - a row of up to **8 recent custom colours**, app-wide and remembered between launches.
  A colour is applied when the user releases a drag or presses Return in the hex field, not on every mouse move. A lasso recolour therefore makes one undo step per release. While a text box is being edited, applying a colour from the popover still applies to the text selection; the popover must not lose the text selection.
- **Existing features carry the style:**
  - move, lasso scale, partial eraser split, ⌘C/⌘X/⌘V, ⌘D, recolour, undo/redo;
  - the whiteboard, thumbnails and PNG/PDF export.

## Non-goals

- Changing the style of strokes already drawn. Recolour stays colour-only.
- Styles for the highlighter.
- Per-notebook pen settings.
- Syncing favourite pens through iCloud. Group 4 was dropped.
- Opacity in the custom colour picker. Pen colours stay opaque, and the highlighter keeps its fixed blending.

## Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published, no dependencies. UI strings are in Vietnamese.
- **File compatibility.** Old notebooks open unchanged, and a stroke with no style decodes as ballpoint. Ballpoint strokes are encoded exactly as today, with no new key, so files that use no new style stay byte-identical. A notebook that uses the new styles may lose the style, not the stroke, when opened in an older build.
- **Persistence lives in InkNoteCore** behind an injectable `UserDefaults`. Tests use a private suite and never the standard defaults.
- The toolbar must still lay out within its existing one- or two-row measurement.
- Test only the changed parts. Run the full suite at the end. SNAP never touches the user's real library or `NSPasteboard.general`. SNAP and tests never write to the user's real defaults.

## Approaches

1. **Style as a field on `Stroke`, drawn by the existing renderer.** Chosen. Every operation that copies a stroke carries one more field, and the renderer branches on style. It is small and consistent with how `kind` works.
2. **New `StrokeKind` cases, such as `.pencil`.** Rejected. `kind` already drives highlighter blending and layering. Mixing pen styles into it would touch every `kind == .pen` check.
3. **Render styles as post-effects at the view level.** Rejected. Exports, thumbnails and tiles would miss them, and "preview equals result" would break.

## Left to the builder

- The pencil grain technique. Examples: a fixed-seed noise mask anchored in page coordinates, or a stipple pattern. It must be deterministic and cheap enough for the live stroke.
- Icons. Suggested SF Symbols: `pencil.tip` for ballpoint, `pencil` for pencil, `scribble.variable` or `paintbrush.pointed` for fountain, and `line.horizontal.3` or another dashed glyph for dashed. Use `star` for favourites.
- How menu items show the colour swatch. A small `NSImage` swatch is fine.
