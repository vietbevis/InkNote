# Tab bar motion like Chrome — short design + plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:subagent-driven-development. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Nothing in the tab bar jumps. Opening, closing, reordering, tearing out and merging tabs animate the way Chrome's tab strip does. Selecting or renaming a tab moves nothing.

**Spec:** this file. The user approved the five behaviors below on 2026-11-27, after comparing a screen recording of Chrome's tab strip with InkNote's. The parent design is docs/superpowers/specs/2026-11-26-custom-tabs-design.md, sections "Thanh tab" and "Kéo tab".

**Tech:** Swift 5.9, SwiftUI + AppKit, macOS 14, XCTest. No dependencies.

## Design (short)

**Why:** the static look already matches Chrome. Only motion is wrong:
- `TabBarView.strip` animates tab `x` only on `drag.targetIndex` and `gap` changes.
- Opening or closing a tab changes `tabWidth` and every `x` instantly.
- The selected-tab cut-out (`TabBarBackground(selectedRect:)`), the separators and the ＋ button are not animated together with the tabs, so the cut-out snaps while its tab slides.
- On drop, the dragged tab snaps from the cursor to its slot.

**Behaviors (approved):**
1. **Open:** a new tab grows from width 0 to `tabWidth` at its slot. The tabs after it and ＋ slide right.
2. **Close:** the closed tab shrinks to width 0 and disappears, and the tabs after it slide left.
   - If the close came from the tab's ✕ (or a middle click), `tabWidth` stays frozen at its value before the close for as long as the pointer stays inside the tab bar. This keeps the next tab's ✕ under the pointer, as in Chrome.
   - Any of these unfreezes the width, and the change to the new width is animated: the pointer leaving the bar, a new tab, a window resize, a drag starting, or a frozen width that would overflow the bar.
3. **Drop after reorder:** the dragged tab slides from where the pointer left it into its slot. It does not snap.
4. **Tear-out / merge:**
   - While a tab is torn out, the tabs left in the source window slide to close its gap. If the source window's selection changes, its cut-out moves to the new selected tab with the same animation.
   - On merge, the floating window disappears, and the tab appears in the gap that has already opened at the pointer (index 0 included) with no jump.
   - The existing floating-window behavior otherwise stays as it is.
5. **Select / rename / hover / title change:** no tab changes `x` or width.

Everything in the bar (tabs, the selected cut-out, separators, ＋) moves with **one** animation, `Theme.animation(reduceMotion)`. When Reduce Motion is on, that animation is nil and every change is instant, as today.

**Approaches considered:**
- (a) A third-party tab bar library. Rejected: none does custom styling plus tear-out plus merge (the user was told this on 2026-11-27).
- (b) Native SwiftUI `transition` on the `ForEach`. Rejected: tabs are placed by absolute `offset`, so transitions don't drive the slot math.
- (c) Chosen: a per-tab width factor (0…1) for appearing and disappearing tabs, plus a frozen width, both in pure `TabBarGeometry`. The view animates those values, and every position, including the cut-out, separators and ＋, is derived from the same per-tab widths.

## Global Constraints

- Constants:
  - Durations come only from `Theme.animation(reduceMotion)`. No new magic durations.
  - Never `@Observable`; `ObservableObject` only.
  - No new UI strings.
- Tests:
  - Test only the tab bar. That means `TEST TabBarGeometryTests` and `TEST TabDragMachineTests`, plus SNAP scenes `tabanim` (new) and `drag`.
  - No full suite and no other scenes, at the user's request ("test tập trung phần đó thôi").
- Commands:
  - `S=/private/tmp/claude-501/-Volumes-Data-Documents-InkNote/89ced170-ceaa-4f91-90b2-08ca8e53ba95/scratchpad`
  - BUILD = `swift build --build-tests > $S/build.log 2>&1; tail -5 $S/build.log`
  - TEST X = `swift test --skip-build --filter X > $S/test.log 2>&1; tail -15 $S/test.log`
  - SNAP VARS = `[ -d $S/samplelib ] || .build/debug/InkNote --generate-samples $S/samplelib > $S/samples.log 2>&1; rm -rf $S/snap; env INKNOTE_LIBRARY_ROOT=$S/samplelib INKNOTE_SNAPSHOT_DIR=$S/snap VARS .build/debug/InkNote > $S/snap.log 2>&1; ls $S/snap; grep -E '^(TABS|DRAG|TABANIM|PROBE)' $S/snap.log | tail -40`
  - Never two builds, or a build and a SNAP, at once.
- Commits: one per task, conventional (`feat(tabs): …` / `fix(tabs): …`). Explicit paths, no attribution lines, never `.codegraph/`.

---

### Task 1: Geometry for growing, shrinking and frozen tabs

**Files:** Modify `Sources/InkNoteCore/Tabs/TabBarGeometry.swift`. Test `Tests/InkNoteCoreTests/TabBarGeometryTests.swift`.

**Produces:**
```swift
// TabBarGeometry
public init(barWidth: CGFloat, leadingInset: CGFloat, slots: Int, frozenTabWidth: CGFloat? = nil)
// frozenTabWidth: used as tabWidth when 0 < frozen and slots * frozen + plusButtonWidth <= avail (no overflow);
// otherwise ignored (normal width). `isFrozen: Bool` tells which happened.
public let isFrozen: Bool
/// x of each tab's leading edge given per-tab width factors (1 = full tabWidth, 0 = collapsed), in order.
public func xPositions(widthFactors: [CGFloat]) -> [CGFloat]
/// Total width of tabs with these factors + plusButtonWidth (where ＋ and the end of the strip are).
public func contentWidth(widthFactors: [CGFloat]) -> CGFloat
```

- [ ] **Step 1: Tests** (add to TabBarGeometryTests):
  - `testFrozenWidthIsKeptWhileItFits`: barWidth 1000, inset 80, slots 3, frozen 220 → tabWidth 220, isFrozen true.
  - `testFrozenWidthIgnoredWhenItWouldOverflow`: barWidth 600, inset 80, slots 3, frozen 220 → isFrozen false, tabWidth == the init's value without frozen.
  - `testXPositionsAccumulateFactors`: slots 3, tabWidth w: factors [1, 0.5, 1] → [0, w, 1.5w]; contentWidth → 2.5w + plusButtonWidth.
  - `testAllFullFactorsMatchSlotX`: factors all 1 → xPositions == (0..<slots).map(slotX).
  - `testZeroFactorTabTakesNoSpace`: [1, 0, 1] → [0, w, w].
- [ ] **Step 2:** BUILD (red: missing members).
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** BUILD, then TEST TabBarGeometryTests (all pass, existing tests unchanged).
- [ ] **Step 5:** Commit `feat(tabs): tab bar geometry for growing, shrinking and frozen tabs`.

### Task 2: Animate the tab bar like Chrome

**Files:**
- Modify `Sources/InkNote/Tabs/TabBarView.swift`, `TabItemView.swift`, `TabShapes.swift` (if the cut-out needs it).
- Modify `Sources/InkNote/Windows/InkWindowController.swift` and `TabDragController.swift`, only where an event must mark close-by-✕, drop, tear-out or merge.
- Modify `Sources/InkNote/App/ViewBuildProbe.swift` (DEBUG recorder) and `Sources/InkNote/App/SnapshotDriver.swift` (new scene `tabanim`, run by `shouldRun("tabanim")`).

**Consumes:** Task 1's `frozenTabWidth`, `isFrozen`, `xPositions(widthFactors:)`, `contentWidth(widthFactors:)`.

**Behavior:** Design behaviors 1–5.
- Opening and closing tabs keep a per-tab width factor. Use a closing "ghost" for a removed tab until its shrink finishes; it is drawn but takes no clicks.
- Tab positions, the selected cut-out rect, the separators and ＋ all derive from `xPositions` and `contentWidth` of the current factors, and all animate with the same `Theme.animation(reduceMotion)`.
- The frozen width is set on close via ✕ or middle click. It is cleared by the bar's pointer-exit tracking and by the other unfreeze events in behavior 2.
- Drop: animate the dragged tab from its pointer x to its slot.

**Probe (DEBUG):**
- Add an `Animatable` recorder modifier, e.g. `TabAnimProbe`, on each tab's x and on the cut-out's x. It appends each frame's interpolated value to `ViewBuildProbe`, keyed by tab id and `"cutout"`.
- For each scene step, reset the recorder, perform the action, wait 0.6 s, then print one line:
  `TABANIM <event> frames=F maxJump=J cutoutLag=L moved=M`
  - `F` is the most frames recorded for any key.
  - `J` is the largest per-frame change of any key, in points.
  - `L` is the largest per-frame |cutout.x − selectedTab.x|.
  - `M` is the number of tabs whose final x differs from their start.
- Also save a 6-frame strip `tabanim-<event>.png`: the bar cropped and captured every ~50 ms after the action, stacked vertically.

**Scene `tabanim`** (window with 4 library tabs; `INKNOTE_SNAPSHOT_ONLY=tabanim`). Steps and expected lines (with Reduce Motion off):

| Event | Action | Expected |
|---|---|---|
| `open` | `newLibraryTab()` | `frames>=4 maxJump<=60 cutoutLag<=1` |
| `close-x` | close tab 2 the way its ✕ does, pointer stays in the bar | `frames>=4 maxJump<=60 cutoutLag<=1 frozen=true`; after a simulated pointer exit, `TABANIM unfreeze frames>=4 maxJump<=60 frozen=false` |
| `close-menu` | ⌘W on the selected tab | `frames>=4 maxJump<=60 cutoutLag<=1`, no freeze |
| `select` | select another tab | `moved=0 cutoutLag` irrelevant: the cut-out may jump to the new tab, since Chrome does not slide it either |
| `rename` | change a tab's title | `moved=0` |
| `drop` | reorder by dragging (existing `dragScene`-style posted events) and drop | `frames>=4 maxJump<=60` for the dragged tab after mouse-up |
| `tearout` | tear a tab out (existing helpers) | in the source bar, `frames>=4 maxJump<=60 cutoutLag<=1` |
| `merge-start` | merge it back at index 0 | `frames>=4 maxJump<=60 cutoutLag<=1`, the tab ends at index 0 |

`maxJump<=60` means no single frame moves anything by more than about a quarter of a tab. `frames>=4` proves that it animated.

- [ ] **Step 1:** Add the recorder and the `tabanim` scene. BUILD, then SNAP `INKNOTE_SNAPSHOT_ONLY=tabanim`.
  - Expected (red): `open`, `close-x` and `close-menu` show `frames<=1` or large `maxJump`, and `cutoutLag` is above 1 where tabs slide.
  - Record the red lines.
- [ ] **Step 2:** Implement the behaviors.
- [ ] **Step 3:** BUILD, SNAP `tabanim`. Every line must be as expected. Read the `tabanim-open.png`, `tabanim-close-x.png` and `tabanim-merge-start.png` strips: they should show smooth in-between frames, with the cut-out attached to its tab in every frame.
- [ ] **Step 4:** TEST `TabBarGeometryTests`, then TEST `TabDragMachineTests`. Then SNAP `INKNOTE_SNAPSHOT_ONLY=drag`: the `DRAG` lines and `PROBE titlebar-drag tab=false empty=true` and `PROBE drag-merge-start … ok=true` are unchanged.
- [ ] **Step 5:** Commit `feat(tabs): tab bar opens, closes, drops, tears out and merges tabs smoothly`.
