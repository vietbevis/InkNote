# Stroke stabilizer ("Chống run tay")

Agreed with the user on 2026-11-30 ("ok theo bạn đề xuất" — approach 3). Small change.

## Why

The user writes with a separate drawing tablet (hand and eyes on different surfaces) and the handwriting comes out shaky. Today the live stroke follows every raw point, so every tremor is drawn; on pen-up `CanvasInteraction.finishInk` smooths with `InkMath.smooth(radius: 0.8 / viewScale)` — 0.8 screen px, which only removes sensor noise. The user wants the app to filter the shake so strokes look smooth while staying their own handwriting (no shape/letter rewriting — that is a separate, later "tidy handwriting" feature).

## Scope

- Pen and highlighter ink strokes, everywhere `CanvasInteraction` is used (notebook pages, whiteboard, screen overlay).
- Not affected: shape tool, eraser, lasso, hold-to-snap shape recognition (it still runs on the stabilized points).
- Non-goals: handwriting beautification/re-layout, text recognition.
- Anti-goals: noticeable lag on fast writing; diacritics, dots and tiny loops getting squashed or lost; the stroke not ending where the pen lifted.

## Approaches

1. Smooth only on pen-up (bigger Gaussian radius). No lag, but shake is visible while writing and the stroke visibly "jumps" on pen-up; strong settings round off corners.
2. Live "pulled string" filter only (like Procreate StreamLine). Smooth while writing, but a fixed string length distorts small handwriting and adds constant lag.
3. **Picked: both, one control.** A speed-adaptive live filter plus a stronger pen-up smoothing, both driven by one "Chống run tay" level.

## Behaviour

- **Live filter:** a One Euro–style filter on position (adaptive low-pass: strong smoothing when the pen moves slowly — where tremor shows — little smoothing and little lag when it moves fast). Parameters are in screen pixels (divide by `viewScale`), so zoom does not change the feel.
- **Pen-up:** if the filtered tail lags behind the last raw pen position, the tail is brought to the raw end point so the stroke ends where the pen lifted. Then `InkMath.smooth` runs with a radius that grows with the level (level 0 = today's 0.8 screen px). Its existing endpoint/arc-length limits keep short strokes (dots, diacritics) intact.
- **Level 0 = Tắt** reproduces today's behaviour exactly (no live filter, 0.8 px pen-up smoothing).
- Pressure smoothing is unchanged.

## UI

- A small slider "Chống run tay" in the pen and highlighter tool options bar, next to "Lực nhấn", same look as the eraser-size slider, with a short label for the current level (Tắt / Nhẹ / Vừa / Mạnh range) and a help tooltip.
- The level is global and persisted in `PenSettingsStore` (UserDefaults, next to the other remembered pen settings), so it survives restarts and applies to all notebooks. Like pen colour/width today, an already-open notebook tab picks up a change made in another tab the next time it is opened.

## Decisions made by Claude

- Levels 0…10 internally; default **3** (light) so users notice an improvement without lag; the user can set 0 to turn it off.
- Filter and pen-up logic live in InkNoteCore as pure, unit-tested code (`InkMath` or a small `StrokeStabilizer` type): level 0 identity, jitter on a synthetic noisy line is reduced, end point equals the raw end point, a short stroke (dot/diacritic) keeps its size.
- Exact filter constants per level are tuned by the builder and checked by hand on the tablet.
