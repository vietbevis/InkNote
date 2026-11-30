# Free stroke width + 3 favourite widths per pen

Agreed with the user on 2026-11-30 ("Ok theo bạn đề xuất"). Small change. Built on top of branch `stroke-stabilizer` (same toolbar).

## Why

Stroke width can only be picked from fixed dots (`ToolOptionsModel.widths`: pen and shape 1.2 / 2 / 3.2 / 5 pt, highlighter 8 / 14 / 22 pt). The user wants any width, set as freely as a custom colour, and wants the dots to be three favourite widths they choose themselves.

## Scope

- Every width-bearing tool: the four pen styles (bút bi, bút chì, bút máy, nét đứt), the highlighter, and the shape tool.
- Non-goals: opacity, pressure sensitivity, folding the highlighter into the pen mechanism (separate backlog).

## Approaches

- **Picked: three favourites per pen type.** Each of the six (four pen styles, highlighter, shape tool) has its own three favourites, matching how each pen already remembers its own colour and width.
- Rejected: one shared set for all pens plus one for the highlighter. It is simpler, but a pencil and a fountain pen want different sizes.

## Behaviour

- **Toolbar:** the width section shows the current tool's three favourite dots and then a **custom-width button**, the way colours end with the custom-colour button. The button shows the current width as a dot inside a ring, highlighted when the current width is not one of the favourites (the same rule as `CustomColorButton`).
- **Custom-width popover**, opened from that button:
  - a slider over the tool's range;
  - a number field in pt (Return applies);
  - a preview stroke drawn with the current pen style and colour (`PenStyleSample.image(for:color:width:scale:)`);
  - three buttons, "Lưu vào ô 1 / 2 / 3", that overwrite that favourite with the current width.
  - Width changes apply live while dragging. Changing a tool's width creates no undo step, so live updates are safe.
- **Ranges:** pens and the shape tool 0.5–20 pt; highlighter 4–40 pt. Values are rounded to 0.1 pt.
- **Default favourites:**
  - bút bi, bút máy, nét đứt, shape tool: 1.2 / 2 / 3.2;
  - bút chì: 2 / 3.2 / 5;
  - highlighter: 8 / 14 / 22.
- **Persistence:** `PenSettingsStore`, one key per pen type. A stored value is used only if it holds exactly three finite numbers inside the range; otherwise the defaults are used. The per-pen current width is still remembered where it is today.
- **Settings › Bút mặc định › Độ dày:** shows the favourites of the selected default style plus the same custom-width button. The popover's "Lưu vào ô" buttons are hidden there, because that screen sets the default pen, not favourites.

## Decisions made by Claude

- The pen and shape tool drop from four dots to three; the old 5 pt is still reachable as a favourite or as a custom width.
- The slider is logarithmic, so thin widths get fine control.
- The pure logic lives in InkNoteCore with unit tests. That covers the per-type favourites, range and rounding, validation of stored values, and the "is a favourite" test. The views only call into it.
