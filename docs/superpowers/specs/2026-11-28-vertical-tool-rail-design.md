# Vertical tool rail with one button per pen

Agreed with the user on 2026-11-28. They picked "A" (options stay on top), then asked for every pen to be its own button on the rail, and accepted the proposal that each pen remembers its own colour and width ("Ok theo bạn").

## Why

The user wants choosing a pen to be one click. Today the top floating bar holds the tools capsule (pen, highlighter, shape, eraser, lasso, text, hand) and the options capsule. Picking a pencil means selecting the pen tool, then opening the "Kiểu nét" menu. Switching between a black ballpoint and a blue fountain pen also means changing the colour and the width by hand.

## Goals

- **Tool rail on the left.** A vertical floating panel on the leading edge of the canvas (right of the page sidebar when it is shown), centred vertically, as far from the left edge as the options bar is from the top edge (`ToolbarLayout.topMargin`, 12 pt), in both notebook and whiteboard. (First built on the right at 16 pt; on 2026-11-28 the user asked to move it to the left with more room: "chuyển toolbar bên phải sang bên trái nhé, cách lề 1 khoảng ra đừng để sát quá", then "Cách lề bằng với toolbar top cách lề trên là được để đồng nhất".) It holds, top to bottom:
  1. Bút máy (fountain)
  2. Bút chì (pencil)
  3. Bút dạ quang (highlighter)
  4. Nét đứt (dashed)
  5. Bút bi (ballpoint)
  6. a divider
  7. Hình, Tẩy, Khoanh vùng, Chữ, Cuộn (shape, eraser, lasso, text, hand)

  The pen order is the user's. Icons only, with the same 32 pt buttons and selected look as today.
- **Each pen remembers its own colour and width.** The four pen-style buttons and the highlighter each keep their own colour and width, saved between launches like today's pen settings. Clicking a pen restores its colour and width. Changing the colour or width while a pen is active changes only that pen.
- **No custom tooltip.** The user dropped it on 2026-11-28 ("K cần tooltip đâu") and confirmed the system help text on the buttons is fine ("Giữ lại cái chú thích đó là oke rồi"). Rail buttons keep the shared `IconButton` behaviour (accessibility label, system help text).
- **Options stay on top, centred.** The options capsule (colours, widths, pressure, …) stays a horizontal capsule at the top centre of the canvas, now alone. It keeps its horizontal scroll fallback for narrow windows. The bar is always one row, so the page's top inset becomes one fixed value.

## Non-goals

- No new pen kinds; the four existing `PenStyle`s plus the highlighter.
- No popovers or flyouts from rail buttons.
- No change to the eraser, lasso, text or hand options.
- The zoom pill (bottom right) and page pill (bottom centre) stay put.

## Approaches

Where the options go:

- **A, options on top (picked).** Colour swatches and widths are horizontal by nature, and a single top row removes the one-row / two-row switching.
- **B, options in a vertical column beside the rail.** Keeps everything on the right, but seven swatches stacked vertically get too tall for short windows.
- **C, options pop out when the selected tool is clicked again.** Compact, but every colour change costs an extra click.

Pen settings:

- **Per-pen memory (picked).** Each pen button is a real pen with its own colour and width. The highlighter already works this way.
- **Shared colour and width.** Simpler and like today, but switching from a black ballpoint to the pencil makes the pencil black too.

## Decisions made by Claude (the user may still overrule)

- **"Kiểu nét" leaves the pen options**, since each style now has its own button. The pen options become colours, widths, pressure.
- **Shape keeps its own memory too:** colour, width and pen style (the "Kiểu nét" menu stays in the shape options), so drawing a shape does not change any pen, and picking a pen does not change shapes. Today shape shares the single pen setting.
- **Shortcut P selects the pen used last** (remembered between launches). H, S, E, L, T, G are unchanged. The four pen styles get no shortcut of their own.
- **Migration:** the single saved pen (`inknote.pen.current`: colour, width, style) becomes the saved colour and width of that style's pen, and that style becomes the last-used pen. The saved highlighter carries over as is. Pens with nothing saved start with today's defaults (ink colour, 2 pt).
- **Pressure** ("Lực nhấn") stays one shared switch for all pens.

## Consequences for the code

- `Tool` keeps its cases; a pen button means `tool == .pen` with a given `penStyle`. A rail item is either a pen style, the highlighter, or another tool. The pen button is selected when `tool == .pen && penStyle == style`.
- `NotebookEditor.penColor` / `penWidth` / `penStyle` stay the values the canvas draws with (`CanvasInteraction` reads them), loaded from the active pen's record when the pen or tool changes. Their `didSet` writes go to the active pen's record (or the shape record when the shape tool is active), keeping the existing per-field merge so two windows do not overwrite each other.
- `PenSettingsStore` gains one record per pen style plus one for shape, and the last-used pen style.
- `ToolbarRows`, `ToolbarLayout.rows`, the width measuring in `ToolbarMetrics` / `OptionsMeasurer` and the hysteresis exist only for the one-row / two-row switch and go away; `ToolbarLayout.topInset` becomes one value. `ToolbarLayoutTests` and `ToolOptionsModelTests` change to match.
- The SNAP scenes that click toolbar buttons at fixed coordinates (e.g. the rainbow colour button in `pens`) must be re-checked, since the options capsule moves when the tools leave it. Add SNAP images of the rail (full window and a short window); there is no custom tooltip. At fit-width the notebook reserves `ToolbarLayout.railClearance` on both sides so the page stays centred and clear of the rail.

## Left to the builder

- Icons for each pen (SF Symbols, distinct at 32 pt; today's `PenStyle.symbol` is a starting point).
- The rail's padding and the divider's look (match `FloatingPanel` and `Theme`). No tooltip (see Goals). The rail is on the left, so it does not meet the notebook's vertical scroller.
