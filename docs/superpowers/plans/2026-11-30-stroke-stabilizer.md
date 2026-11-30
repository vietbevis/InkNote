# Stroke Stabilizer ("Chống run tay") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Filter hand tremor from pen and highlighter strokes, live while writing and again on pen-up, controlled by one persisted 0…10 level.

**Architecture:** A pure value type `StrokeStabilizer` in InkNoteCore runs a One Euro filter in screen space on each pen sample; `CanvasInteraction` feeds raw samples through it before appending to `LiveStrokeBuilder`, and on pen-up pulls the tail to the raw end point and runs `InkMath.smooth` with a level-dependent radius. The level lives on `NotebookEditor`, is persisted by `PenSettingsStore`, and is set from a slider in the tool options bar.

**Tech Stack:** Swift 5.9 package (macOS 14), SwiftUI/AppKit, XCTest via `swift test`.

**Spec:** `docs/superpowers/specs/2026-11-30-stroke-stabilizer-design.md`

## Global Constraints

- Level range `0...10`, default `3`; level `0` reproduces today's behaviour exactly (no live filter, pen-up `InkMath.smooth(radius: 0.8 / viewScale)`).
- All filter distances/speeds are in screen pixels (page units × `viewScale`), so zoom does not change the feel.
- Applies to `.pen` and `.highlighter` ink only; shape tool, eraser, lasso untouched. Pressure smoothing (`* 0.35`) unchanged.
- The committed stroke's last point equals the raw pen-up position (anti-goal: stroke not ending where the pen lifted).
- UI copy in Vietnamese: title "Chống run tay"; level labels "Tắt" (0), "Nhẹ" (1–3), "Vừa" (4–6), "Mạnh" (7–10).
- Tests never touch `UserDefaults.standard` (use the isolated stores the existing tests use).
- Build/test output goes to log files; read back only result lines and failures (`swift test > .build/<name>.log 2>&1; tail`).

## Review Focus

1. A dot or diacritic (pen down, ≤2 tiny moves, up) at level 10 must still produce a visible mark of about the same size — Task 3 test `testDotSurvivesStrongStabilizer`.
2. Fast handwriting at the default level must not visibly lag: at 800 screen px/s the filtered point is < 10 screen px behind — Task 1 test `testFastMotionLagIsSmall`.
3. Changing zoom must not change results in screen space — Task 1 test `testZoomIndependent`.
4. Hold-to-snap shape recognition still works with the stabilizer on (it reads `live.points`) — Task 3 test `testHoldSnapStillWorksWithStabilizer` (reuse the existing snap test's setup in `ShapeInteractionTests` / `CanvasInteractionTests`).
5. Highlighter "Tự kẻ thẳng" still straightens a near-straight stroke when the stabilizer is on — Task 3 test `testHighlighterStraightenUnaffected`.

---

### Task 1: `StrokeStabilizer` (pure filter)

**Files:**
- Create: `Sources/InkNoteCore/Geometry/StrokeStabilizer.swift`
- Test: `Tests/InkNoteCoreTests/StrokeStabilizerTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct StrokeStabilizer {
      public static let levels: ClosedRange<Int> = 0...10
      public static let defaultLevel = 3
      public static func clamp(_ level: Int) -> Int
      /// "Tắt" / "Nhẹ" / "Vừa" / "Mạnh"
      public static func label(for level: Int) -> String
      /// Pen-up Gaussian radius in page units: level 0 → 0.8 / viewScale; strictly increasing; level 10 ≤ 4 / viewScale.
      public static func finishRadius(level: Int, viewScale: CGFloat) -> CGFloat
      public let level: Int
      public var isOff: Bool { get }          // level == 0
      public init(level: Int, viewScale: CGFloat, start: CGPoint, time: TimeInterval)
      /// Filtered position (page units) for a raw sample. Level 0 returns `p` unchanged.
      public mutating func filter(_ p: CGPoint, time: TimeInterval) -> CGPoint
  }
  ```

- [ ] **Step 1: Write the failing tests** (synthetic input helpers: a straight line at given screen speed sampled at 200 Hz; deterministic noise `±1.5 px` from a fixed sequence, e.g. `sin(i * 2.3) * 1.5` perpendicular to the line)

  - `testLevelZeroIsIdentity`: every `filter` output == input.
  - `testClampAndLabels`: `clamp(-2) == 0`, `clamp(42) == 10`; labels for 0,1,3,4,6,7,10 = Tắt, Nhẹ, Nhẹ, Vừa, Vừa, Mạnh, Mạnh.
  - `testFinishRadius`: level 0 at viewScale 2 == 0.4; radius(L+1) > radius(L) for all L; radius(10, 1) ≤ 4.
  - `testReducesSlowJitter`: noisy line at 40 px/s, 1 s; RMS perpendicular deviation of outputs (skip first 20 samples) at level 3 ≤ 0.5 × raw RMS; level 10 RMS < level 3 RMS.
  - `testFastMotionLagIsSmall`: clean line at 800 px/s, level 3; after 150 ms, `distance(raw, filtered) < 10`.
  - `testStaysOnStraightLine`: clean diagonal line, level 10; every output lies within 0.01 px of the line.
  - `testZoomIndependent`: same screen-space input fed at viewScale 1 and at viewScale 2 (page coords = screen / 2); outputs × viewScale equal within 1e-6.

- [ ] **Step 2: Run to verify they fail**

  Run: `swift test --filter StrokeStabilizerTests > .build/stab1.log 2>&1; tail -20 .build/stab1.log`
  Expected: compile failure, `StrokeStabilizer` not found.

- [ ] **Step 3: Implement `StrokeStabilizer`**

  One Euro filter (Casiez et al.) applied to x and y in screen space (`p * viewScale` in, `/ viewScale` out), shared speed estimate from the filtered derivative magnitude:
  `alpha(fc, dt) = 1 / (1 + 1/(2π·fc·dt))`; `dx̂ = lowpass(raw velocity, dcutoff = 1 Hz)`; `fc = minCutoff + beta·|dx̂|`; `x̂ = lowpass(x, fc)`.
  Level → parameters (starting point; tune until tests pass and it feels right): `minCutoff = 4.0 / L` Hz, `beta = 0.06 / L` (per px/s). Guard `dt ≤ 0` (duplicate timestamps) by using `dt = 1/200`.

- [ ] **Step 4: Run to verify they pass**

  Run: `swift test --filter StrokeStabilizerTests > .build/stab1.log 2>&1; tail -20 .build/stab1.log`
  Expected: all 7 tests pass.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/InkNoteCore/Geometry/StrokeStabilizer.swift Tests/InkNoteCoreTests/StrokeStabilizerTests.swift
  git commit -m "feat(core): one-euro stroke stabilizer"
  ```

### Task 2: Persisted level on the editor + toolbar section

**Files:**
- Modify: `Sources/InkNoteCore/Editor/PenSettingsStore.swift` (new key + property)
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift:54-58` (new published property), `:195-205` (load in init)
- Modify: `Sources/InkNoteCore/Editor/ToolOptionsModel.swift:4-15` (new section)
- Test: `Tests/InkNoteCoreTests/PenSettingsTests.swift`

**Interfaces:**
- Consumes: `StrokeStabilizer.defaultLevel`, `StrokeStabilizer.clamp(_:)`
- Produces:
  - `PenSettingsStore.stabilizerLevel: Int?` (UserDefaults key `"inknote.pen.stabilizer"`, stored as Int; `nil` when absent)
  - `NotebookEditor.stabilizerLevel: Int` — `@Published`, initialised from `penSettings.stabilizerLevel ?? StrokeStabilizer.defaultLevel` (clamped); `didSet` clamps and writes to `penSettings` when changed.
  - `ToolOptionSection.stabilizer`; `sections(for: .pen)` = `[.colors, .widths, .pressure, .stabilizer]`, `sections(for: .highlighter)` = `[.colors, .widths, .straighten, .stabilizer]`.

- [ ] **Step 1: Write the failing tests**

  - Update `testSectionsForPenAndShape`: pen → `[.colors, .widths, .pressure, .stabilizer]`; add highlighter → `[.colors, .widths, .straighten, .stabilizer]`.
  - `testStabilizerDefaultsToThree`: editor on an empty isolated store → `stabilizerLevel == 3`.
  - `testStabilizerLevelPersistsToNextEditor`: set 7 on one editor → a new editor on the same store reads 7; store's `stabilizerLevel == 7`.
  - `testStabilizerLevelIsClamped`: setting 15 → 10; setting -1 → 0.

- [ ] **Step 2: Run to verify they fail**

  Run: `swift test --filter PenSettingsTests > .build/stab2.log 2>&1; tail -20 .build/stab2.log`
  Expected: compile failure on `.stabilizer` / `stabilizerLevel`.

- [ ] **Step 3: Implement** the three produced members above, following the existing `highlighterWidth` didSet pattern.

- [ ] **Step 4: Run to verify they pass** (same command; all PenSettingsTests pass). The app target will not compile until Task 4 handles the new `.stabilizer` case in `ToolOptionsBar`'s switch — add a temporary `case .stabilizer: EmptyView()` there so `swift build` stays green.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/InkNoteCore/Editor Sources/InkNote/Editor/ToolOptionsBar.swift Tests/InkNoteCoreTests/PenSettingsTests.swift
  git commit -m "feat(core): persisted stabilizer level on the editor"
  ```

### Task 3: Wire the stabilizer into `CanvasInteraction`

**Files:**
- Modify: `Sources/InkNoteCore/Editor/CanvasInteraction.swift` — stored props near `:37-64`, `down` `:94-108`, `dragged` `.ink` `:153-163`, `up` `:207-208`, `finishInk` `:276-303`
- Test: `Tests/InkNoteCoreTests/CanvasInteractionTests.swift`

**Interfaces:**
- Consumes: `StrokeStabilizer` (Task 1), `NotebookEditor.stabilizerLevel` (Task 2)
- Produces: `CanvasInteraction.clock: () -> TimeInterval` (public var, default `{ ProcessInfo.processInfo.systemUptime }`; tests inject a stepping clock)

Behaviour:
- `down` (pen/highlighter): create `StrokeStabilizer(level: editor.stabilizerLevel, viewScale: viewScale, start: p, time: clock())`; remember `lastRaw = p`.
- `dragged` `.ink`: `lastRaw = p`; hold-anchor logic keeps using raw `p`; the 0.35-px skip test and `append` use the filtered point.
- `up` `.ink`: pass `p` to `finishInk(end:modifiers:)`; set `lastRaw = p`.
- `finishInk` (non-snapped path): if stabilizer is on and `lastRaw` differs from the last live point, append `InkPoint(lastRaw, pressure: last.pressure)` to the builder before smoothing (include its dirty rect); smoothing radius = `StrokeStabilizer.finishRadius(level:viewScale:)`. Snapped path unchanged. `reset()` clears the stabilizer state.

- [ ] **Step 1: Write the failing tests** (set `ed.stabilizerLevel` explicitly; inject `ci.clock` advancing 5 ms per call)

  - `testLevelZeroMatchesPreviousSmoothing`: level 0, a wavy 40-sample pen drag; committed stroke points == `InkMath.smooth(rawAppendedPoints, radius: 0.8)` (compute expected from the same raw samples after the 0.35-px skip rule).
  - `testStrokeEndsAtPenUpPoint`: level 10, fast drag; last committed point == the `up(at:)` point (within 1e-6).
  - `testStabilizerReducesJitterInCommittedStroke`: noisy slow drag (Task 1 noise) at level 5 vs level 0; perpendicular RMS of committed points at 5 < 0.6 × at 0.
  - `testDotSurvivesStrongStabilizer`: level 10, down at (100,100), drag to (100.5,100.2), up; exactly one stroke committed, it has ≥ 1 point within 1 pt of (100,100), and max(bounds.width, bounds.height) ≤ 2 (dot kept, not stretched).
  - `testHoldSnapStillWorksWithStabilizer`: level 5; reuse the existing hold-to-snap test flow; a shape stroke is produced as before.
  - `testHighlighterStraightenUnaffected`: level 5, `straightHighlighter = true`, near-straight highlighter drag → committed stroke has 2 points.

- [ ] **Step 2: Run to verify they fail**

  Run: `swift test --filter CanvasInteractionTests > .build/stab3.log 2>&1; tail -30 .build/stab3.log`
  Expected: compile failure on `clock`, then failures on the stabilizer tests.

- [ ] **Step 3: Implement** the behaviour above.

- [ ] **Step 4: Run the full suite**

  Run: `swift test > .build/stab3-all.log 2>&1; grep -E "Executed|error|failed" .build/stab3-all.log | tail -20`
  Expected: `Executed N tests, with 0 failures`.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/InkNoteCore/Editor/CanvasInteraction.swift Tests/InkNoteCoreTests/CanvasInteractionTests.swift
  git commit -m "feat(core): stabilize pen and highlighter strokes"
  ```

### Task 4: Toolbar slider + README

**Files:**
- Modify: `Sources/InkNote/Editor/ToolOptionsBar.swift` (replace the temporary `.stabilizer` case; pattern after `.eraserSize` at `:56-67`)
- Modify: `README.md:34-38` (pen feature list)

**Interfaces:**
- Consumes: `editor.stabilizerLevel`, `StrokeStabilizer.levels`, `StrokeStabilizer.label(for:)`

- [ ] **Step 1: Implement the control**: `HStack` with SF Symbol `hand.raised.slash` (or `scribble.variable` if that reads better), a `Slider` bound to `stabilizerLevel` as Double over `0...10`, `step: 1`, `.controlSize(.small)`, width 80; trailing `Text(StrokeStabilizer.label(for:))` in `Theme.Fonts.number`/`Theme.textSecondary`, fixed width so the bar does not jump; `.help("Chống run tay: làm mượt nét khi viết. Kéo về Tắt để vẽ đúng từng điểm bút.")`; `.accessibilityLabel("Chống run tay")`.

- [ ] **Step 2: README**: under "5 loại bút", replace "Nét được làm mượt (Gaussian + Catmull-Rom)." with a line saying strokes are smoothed and "Chống run tay" (Tắt → Mạnh) on the pen and highlighter bars filters tremor while writing; the level is remembered.

- [ ] **Step 3: Build**

  Run: `swift build > .build/stab4.log 2>&1; grep -E "error|warning: .*Stabil|Compiling|Build complete" .build/stab4.log | tail -10`
  Expected: `Build complete!`, no new warnings.

- [ ] **Step 4: Manual check** (user, on the tablet): pen and highlighter bars show the slider; level 0 feels like before; default 3 visibly calmer slow strokes without noticeable lag; level 10 very smooth; dots/diacritics intact; level remembered after relaunch. Record tuned constants back into Task 1 if changed.

- [ ] **Step 5: Commit**

  ```bash
  git add Sources/InkNote/Editor/ToolOptionsBar.swift README.md
  git commit -m "feat(app): stabilizer slider on pen and highlighter bars"
  ```
