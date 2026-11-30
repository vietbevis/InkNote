# Free Stroke Width + Favourite Widths Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Any stroke width can be set freely from a popover, and each pen type gets three user-set favourite widths in place of the fixed width dots.

**Architecture:** A pure `WidthSlot` type in InkNoteCore owns each pen type's range, rounding and default favourites. `PenSettingsStore` persists three favourites per slot, and `NotebookEditor` exposes slot-aware read/write helpers. The app target replaces the fixed dots with the favourites plus a `CustomWidthButton` → `WidthPickerPopover`, modelled on `CustomColorButton` → `ColorPickerPopover`.

**Tech Stack:** Swift 5.9 package (macOS 14), SwiftUI/AppKit, XCTest via `swift test`.

**Spec:** `docs/superpowers/specs/2026-11-30-free-stroke-width-design.md`

## Global Constraints

- Slots: `.pen(PenStyle)` for each of the 4 pen styles, `.highlighter`, `.shape`, each with its own 3 favourites.
- Ranges: pens and shape tool 0.5–20 pt; highlighter 4–40 pt. Values are rounded to 0.1 pt.
- Default favourites:
  - `.pen(.ballpoint)`, `.pen(.fountain)`, `.pen(.dashed)`, `.shape`: [1.2, 2, 3.2]
  - `.pen(.pencil)`: [2, 3.2, 5]
  - `.highlighter`: [8, 14, 22]
- A stored favourites value is used only if it has exactly 3 finite values, all inside the slot's range; otherwise the defaults are used.
- "Is a favourite" means `abs(w - f) < 0.01` (the same rule today's dots use).
- UI copy is in Vietnamese: "Độ dày tuỳ chọn…" (help on the button), "Lưu vào ô 1" / "Lưu vào ô 2" / "Lưu vào ô 3", and "pt" as the unit.
- Width changes from the popover apply live and create no undo step.
- Tests never touch `UserDefaults.standard`.
- Build and test output goes to `.build/*.log`; read back only result lines and failures.

## Review Focus

1. A width saved before this change that is not a favourite (e.g. pen at 5 pt from the old 4th dot) must still be in use and shown by the custom button. Task 1 test: `testOldFifthDotWidthIsNotFavouriteButKept`.
2. Corrupt stored favourites must fall back to the defaults: 2 values, NaN, out of range, or the wrong type. Task 1 test: `testCorruptFavouritesFallBackToDefaults`.
3. A typed number that is out of range or not a number must be clamped or ignored, never applied raw. Task 1 test: `testNormalizedClampsAndRounds`; Task 2 handles non-numbers by ignoring them.
4. Saving a favourite while the shape tool is active must write the shape slot, not the pen style's slot. Task 1 test: `testShapeToolUsesShapeSlot`.
5. After "Lưu vào ô N", the toolbar dots update immediately in the same window. Task 1 test: `testSaveFavouriteNotifiesEditor` (objectWillChange fires).

---

### Task 1: Core — `WidthSlot`, persisted favourites, editor helpers

**Files:**
- Create: `Sources/InkNoteCore/Editor/WidthSlot.swift`
- Modify: `Sources/InkNoteCore/Editor/PenSettingsStore.swift` (favourites storage)
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift` (helpers)
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift:26-32` (remove `widths(for:)`)
- Test: create `Tests/InkNoteCoreTests/WidthSlotTests.swift`; update `Tests/InkNoteCoreTests/ToolOptionsModelTests.swift:43-45,59` and `Tests/InkNoteCoreTests/ShapeInteractionTests.swift:231`, which use `widths(for:)`

**Interfaces — Produces:**
```swift
public enum WidthSlot: Hashable, Sendable {
    case pen(PenStyle), highlighter, shape
    /// nil for tools without a width (eraser, lasso, text, hand).
    public static func slot(for tool: Tool, penStyle: PenStyle) -> WidthSlot?
    public var range: ClosedRange<CGFloat>
    public var defaultFavourites: [CGFloat]          // always 3
    public var storageID: String                      // "pen.ballpoint", "pen.pencil", "pen.fountain", "pen.dashed", "highlighter", "shape"
    /// Clamp to range, round to 0.1; non-finite → lower bound.
    public func normalized(_ w: CGFloat) -> CGFloat
    public static func isFavourite(_ w: CGFloat, in favourites: [CGFloat]) -> Bool
}
// PenSettingsStore (UserDefaults key "inknote.pen.widthFavourites.<storageID>", [Double])
public func favouriteWidths(for slot: WidthSlot) -> [CGFloat]
public func setFavouriteWidth(_ w: CGFloat, at index: Int, for slot: WidthSlot)   // index 0...2, else no-op; value normalized
// NotebookEditor (@MainActor, existing class)
public var widthSlot: WidthSlot? { get }                        // WidthSlot.slot(for: tool, penStyle: penStyle)
public var currentWidth: CGFloat { get }                        // highlighterWidth for .highlighter, else penWidth
public func setCurrentWidth(_ w: CGFloat)                       // normalized for widthSlot; routes to highlighterWidth / penWidth
public func favouriteWidths() -> [CGFloat]                      // for widthSlot; [] if nil
public func saveCurrentWidthAsFavourite(at index: Int)          // writes store, then objectWillChange.send()
```

- [ ] **Step 1: Write the failing tests** in `WidthSlotTests` (isolated stores, same pattern as `PenSettingsTests.makeStore()`):
  - `testSlotForTool`:
    - `.pen` + `.pencil` → `.pen(.pencil)`
    - `.highlighter` → `.highlighter`
    - `.shape` → `.shape`
    - `.eraser`, `.lasso`, `.text`, `.hand` → nil
  - `testRangesAndDefaults`:
    - ranges are 0.5...20 for each pen style and for shape, and 4...40 for highlighter
    - defaults match the Global Constraints exactly, and every default lies inside its own range
  - `testNormalizedClampsAndRounds`, for a `.pen` slot:
    - 0.1 → 0.5, 25 → 20, 2.34 → 2.3, `.nan` → 0.5
  - `testDefaultsWhenNothingStored`: each slot's favourites equal its defaults.
  - `testSetFavouriteRoundTrips`:
    - set 7.25 at index 1 for `.pen(.fountain)` → [1.2, 7.3, 3.2]
    - `.pen(.ballpoint)` is unchanged
    - index 3 is a no-op
  - `testCorruptFavouritesFallBackToDefaults`: write each of these raw to the slot's key, and expect defaults back:
    - `[1, 2]`
    - `[1, .nan, 2]`
    - `[1, 2, 99]` for `.pen`
    - a String
  - `testOldFifthDotWidthIsNotFavouriteButKept`:
    - editor with pen width 5 stored for `.ballpoint` → `currentWidth == 5`
    - `isFavourite(5, in: favouriteWidths()) == false`
  - `testShapeToolUsesShapeSlot`:
    - with `tool = .shape`, `saveCurrentWidthAsFavourite(at: 0)` changes `.shape`'s favourites
    - `.pen(<current style>)`'s favourites are unchanged
  - `testSetCurrentWidthRoutesAndNormalizes`:
    - with tool highlighter, `setCurrentWidth(50)` → `highlighterWidth == 40`
    - with tool pen, `setCurrentWidth(0.33)` → `penWidth == 0.5` (the floor is 0.5 and 0.33 rounds below it)
  - `testSaveFavouriteNotifiesEditor`: subscribe to `objectWillChange`, call `saveCurrentWidthAsFavourite(at: 2)`, expect ≥ 1 emission.
  - In `ToolOptionsModelTests`:
    - replace the `widths(for:)` asserts with `WidthSlot.slot` equivalents
    - line 59's consistency check becomes `secs.contains(.widths) == (WidthSlot.slot(for: tool, penStyle: .ballpoint) != nil)`
  - In `ShapeInteractionTests:231`: assert `WidthSlot.shape.defaultFavourites == WidthSlot.pen(.ballpoint).defaultFavourites`.

- [ ] **Step 2: Run to verify they fail**

  Run: `swift test --filter "WidthSlotTests|ToolOptionsModelTests|ShapeInteractionTests" > .build/fw1.log 2>&1; tail -20 .build/fw1.log`
  Expected: the build fails to compile because `WidthSlot` is not found.

- [ ] **Step 3: Implement** the interfaces above.
  - Rounding: `(w * 10).rounded() / 10`, applied after clamping.
  - Remove `ToolOptionsModel.widths(for:)`. The app target's two callers, `ToolOptionsBar.swift:157` and `DefaultPenControls.swift:39`, must still compile. Switch them to:
    - `editor.favouriteWidths()` in the toolbar
    - `WidthSlot.pen(settings.defaultPen.style).defaultFavourites` in Settings, as an interim fix that Task 2 replaces
  - Keep their behaviour otherwise unchanged in this task.

- [ ] **Step 4: Run the tests, then the full suite and the build**

  Run: `swift test > .build/fw1-all.log 2>&1; grep -E "Executed [0-9]+ tests" .build/fw1-all.log | tail -1; swift build > .build/fw1-build.log 2>&1; tail -2 .build/fw1-build.log`
  Expected: 0 failures and `Build complete!`.

- [ ] **Step 5: Commit**: `git commit -m "feat(core): per-pen favourite widths and free width range"`

### Task 2: UI — custom-width button + popover, toolbar and Settings wiring, README

**Files:**
- Create: `Sources/InkNote/Theme/WidthPickerPopover.swift` (contains `CustomWidthButton` and `WidthPickerPopover`)
- Modify: `Sources/InkNote/Editor/ToolOptionsBar.swift` (`widths(for:)` at `:153-167`)
- Modify: `Sources/InkNote/Settings/DefaultPenControls.swift:37-48`
- Modify: `README.md` (pen feature list, "Mỗi bút nhớ riêng màu và độ dày" bullet)

**Interfaces — Consumes:** the Task 1 editor helpers (`widthSlot`, `currentWidth`, `setCurrentWidth`, `favouriteWidths()`, `saveCurrentWidthAsFavourite(at:)`), plus `WidthSlot.range`, `normalized`, `isFavourite`, `PenStyleSample.image(for:color:width:scale:)`, and `WidthDot.diameter(forWidth:)`.

**Interfaces — Produces (app target only):**
```swift
struct CustomWidthButton: View {
    let width: CGFloat; let color: Color; let isCustom: Bool    // isCustom → accent ring like CustomColorButton
    let slot: WidthSlot; let style: PenStyle; let inkColor: RGBA
    let onChange: (CGFloat) -> Void                              // live
    var onSaveFavourite: ((Int) -> Void)? = nil                  // nil → hide "Lưu vào ô" buttons (Settings)
}
struct WidthPickerPopover: View { /* slider, pt field, preview, save buttons */ }
```

- [ ] **Step 1: Popover.**
  - **Log-scale slider:** position `t ∈ 0...1`, mapped as `w = lo * pow(hi/lo, t)`. Every value goes through `slot.normalized`, and `onChange` fires while dragging.
  - **Number field:** shows `String(format: "%g", w)` followed by "pt". Return parses a Double. A parse failure restores the text; a parsed value goes through `normalized` and then `onChange`.
  - **Preview:** about 160×36, `PenStyleSample.image(for: style, color: inkColor, width: w, scale: displayScale)`. Use `.ballpoint` for the highlighter and draw it at highlighter opacity, `PageRenderer.highlighterOpacity`.
  - **Save buttons:** three buttons "Lưu vào ô 1/2/3". Each calls `onSaveFavourite(i)`, and each button's help shows that slot's current value, e.g. "Hiện là 2 pt".
- [ ] **Step 2: Button.**
  - It is the same size as `CustomColorButton` (28×28).
  - It draws a ring with a dot sized by `WidthDot.diameter(forWidth:)`, with the accent border when `isCustom`.
  - It carries `.help("Độ dày tuỳ chọn…")` and `.accessibilityLabel("Độ dày tuỳ chọn")`, and opens the popover with `arrowEdge: .bottom`.
- [ ] **Step 3: Toolbar.**
  - `widths(for:)` renders the dots from `editor.favouriteWidths()`. A dot is selected when `isFavourite`, and tapping one calls `editor.setCurrentWidth(w)`.
  - After the dots comes `CustomWidthButton`, with `isCustom: !isFavourite(current)`, `onChange: editor.setCurrentWidth`, and `onSaveFavourite: editor.saveCurrentWidthAsFavourite(at:)`.
- [ ] **Step 4: Settings.**
  - The "Độ dày" row shows the dots of `PenSettingsStore.shared.favouriteWidths(for: .pen(defaultPen.style))`.
  - After the dots comes `CustomWidthButton` with `onSaveFavourite: nil`. Its `onChange` sets `settings.defaultPen.width = Double(w)`.
- [ ] **Step 5: README.** Update the bullet to say that each pen remembers its own colour and width, that the width can be set freely ("Độ dày tuỳ chọn…"), and that each pen has 3 favourite widths you set yourself.
- [ ] **Step 6: Build and run the full suite.**

  Run: `swift build > .build/fw2.log 2>&1; grep -E "error|warning:|Build complete" .build/fw2.log | tail -5; swift test > .build/fw2-test.log 2>&1; grep -E "Executed [0-9]+ tests" .build/fw2-test.log | tail -1`
  Expected: `Build complete!` with no new warnings, and 0 failures.
- [ ] **Step 7: Manual check (the user).**
  - Each pen type shows 3 favourite dots plus the custom button.
  - Dragging the slider changes the width live, and the preview matches.
  - Typing 99 gives 20, and typing "abc" is ignored.
  - "Lưu vào ô 2" updates the second dot immediately, and the change survives a relaunch.
  - The shape tool and the highlighter keep their own favourites.
  - In Settings, the default pen's width can be set freely.
- [ ] **Step 8: Commit**: `git commit -m "feat(app): free width popover and favourite width dots"`
