# Vẽ trên màn hình (screen overlay) — Implementation Plan

> **Superseded** by `docs/superpowers/plans/2026-11-28-screen-overlay.md` (revision 2: reuse the editor's own tools). Kept for history.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A transparent drawing layer over every display, with Vẽ / Dùng máy modes, a floating toolbar, study tools (pen, highlighter, lines, arrows, curves, shapes, text, stickers, counters, laser, eraser, select), a Bảng tạm, drawings kept in `overlay.json`, and "Chụp vào sổ tay".

**Architecture:**
- InkNoteCore gets a pure `Overlay/` module: the model and its JSON coding, geometry, hit-testing and transforms, diff-based undo, the renderer (CoreGraphics/CoreText, safe off-main), capture compositing, the mode state machine, the hotkey-binding model, preferences, the tool interaction state machine and `OverlayEditor`. All of it is unit-tested.
- The app gets `Sources/InkNote/Overlay/`: one `OverlayPanel` + `OverlayCanvasView` per `NSScreen`, a non-activating SwiftUI toolbar panel, `ScreenOverlayController` (modes, ⌥ sampler, hotkeys, status item, screen changes), ScreenCaptureKit capture and the capture sheet.
- A debug-only `OverlayDebugDriver` synthesizes events into the app's own panels and screenshots them with `WindowImage` (no Screen Recording permission), so each app task has an automated self-check.

**Tech Stack:** Swift 5 mode (6.2 toolchain), SwiftPM, AppKit, SwiftUI, CoreGraphics, CoreText, Carbon (`RegisterEventHotKey`), ScreenCaptureKit, XCTest.

**Spec:** docs/superpowers/specs/2026-11-25-screen-overlay-design.md

## Global Constraints
- macOS 14 floor; guard newer APIs with `#available`. No third-party dependencies. All UI strings in Vietnamese.
- Never request Accessibility. Global shortcuts use Carbon `RegisterEventHotKey` only. Holding ⌥ is detected by sampling `NSEvent.modifierFlags` at 60 Hz, and only while the layer is on in Dùng máy mode. Never call `addGlobalMonitorForEvents` or `CGEvent.post`. A local monitor (`addLocalMonitorForEvents`) for the shortcut recorder is fine.
- Screen Recording permission is requested only by "Chụp vào sổ tay", the first time it is used.
- Overlay coordinates are **display-local points, origin top-left, y down** (= `OverlayCanvasView` coordinates, `isFlipped = true`). Every renderer function draws into a y-down context.
- Model types are `Sendable` value types. `OverlayRenderer` and `OverlayCapture` are AppKit-free and safe off-main.
- Reuse; don't duplicate: `Stroke`/`LiveStrokeBuilder`/`StrokeGeometry`/`InkMath`/`StrokeOps`, `PageRenderer.draw(_:kind:color:in:)` and `drawPaper`, `TextMetrics.draw`, `TextContent.applying/fittedFrame/resizedFrame`, `RichTextView` + `RichTextEditing`, `Debouncer`, `PressureCurve`, Theme components (`IconButton`, `ColorSwatch`, `WidthDot`, `CustomColorButton`, `TogglePill`, `SegmentedPills`, `IconMenu`, `FloatingPanel`), `WindowImage`.
- Window levels: drawing panels `.statusBar`, toolbar `NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)`. Both are `NSPanel` with `.nonactivatingPanel` and collectionBehavior `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`. InkNote stays a `.regular` app.
- Real data safety:
  - `overlay.json` resolves through `OverlayStore.fileURL(environment:currentDirectory:)` (Task 5). Tests use temp dirs only.
  - Debug drivers refuse to run without a usable `INKNOTE_LIBRARY_ROOT`, use a throwaway `UserDefaults` suite, and never register global hotkeys.
  - Never touch `~/Library/Application Support/InkNote`.
- Process:
  - `S` = the session scratchpad. Redirect build and test output to `$S/logs/*.log` and read back only the result lines and failure excerpts.
  - Never run two heavy builds at once.
  - One commit per task. Never stage `.codegraph`. No attribution lines.
- TDD: wherever logic lives in InkNoteCore, go red with a real failing assertion, not just a compile error.

## Review Focus
1. **⌥ has two meanings.** Held in Dùng máy mode, ⌥ means "draw temporarily". It must not also act as "draw from centre" for shapes or "duplicate". Releasing ⌥ mid-drag must finish that stroke, not drop it or cut it short. Test in Task 7 (`testOptionStrippedInTemporaryDraw`, `testOptionUpDuringGestureDefersReturn`).
2. **A corrupt or unreadable `overlay.json` is never overwritten** with an empty document. Losing drawings is an anti-goal. Test in Task 5 (`testCorruptFileIsBackedUpNotOverwritten`).
3. **Degenerate gestures.** A click with the line, arrow, curve or shape tool creates no invisible item. A zero-size selection resize and a zero-length arrow produce no NaN geometry. Test in Task 2 (`testArrowHeadZeroLengthIsFinite`), Task 3 (`testResizeFromZeroSizeBoxIsFinite`) and Task 6 (`testClickWithShapeToolCreatesNothing`).
4. **Display identity changes.** An unplugged display's drawings survive load, edits on other displays, and save. Two displays with the same UUID get distinct, stable keys. Test in Task 1 (`testDuplicateUUIDsGetPositionSuffix`) and Task 5 (`testDisconnectedDisplayLayerSurvivesSave`).
5. **Capture alignment.** On a 2× display an item at point (10, 10) lands at pixel (20, 20) from the image's top-left. A missing screenshot gives a white background, not a transparent one. Test in Task 4 (`testCompositeScalesAndKeepsTopLeftOrigin`, `testCompositeWithoutScreenshotIsWhite`).

## Plan-level decisions (the spec left these open)
- **Tool keys.** The spec lists 11 keys for 12 tools. E = Tẩy (same as the editor), X = Bút laser, N = Số thứ tự. Nhãn dán has no key.
- **`overlay.json` location.** With `INKNOTE_LIBRARY_ROOT` set, it is `<root>/overlay.json`. Otherwise it is `Application Support/InkNote/overlay.json`, beside `Notebooks/`.
- **Counter numbering** is derived (max + 1 in the layer), so Xoá hết resets it, and undoing the clear restores it.
- **Highlighter** uses normal blend at 0.45 in a single transparency layer, so the screen and the capture look the same (the editor uses multiply).
- **Bảng tạm** forces Vẽ mode. Switching to Dùng máy hides it, so no clicks go to apps the board covers.
- **Releasing ⌥ mid-drag** returns to Dùng máy at mouse-up, so the stroke is kept whole.
- **Toolbar.** There is one toolbar panel. Its offset is saved per display key, relative to that screen's `visibleFrame`.
- **Capture while drawings are hidden** captures the screen without them (what you see is what you get).
- **Menu-bar "Xoá hết"** clears every connected display (one undo step per layer). The toolbar's "Xoá hết" clears only the active layer of its own screen.

---

### Task 1: Overlay model, JSON coding, display keys

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayModel.swift`, `Sources/InkNoteCore/Overlay/OverlayDisplayKey.swift`
- Test: `Tests/InkNoteCoreTests/OverlayModelTests.swift`

**Interfaces:**
- Produces:
  - `public typealias DisplayID = String`
  - `public struct OverlayLayerRef: Hashable, Sendable { var display: DisplayID; var isScratch: Bool }`
  - `public enum ScratchBackground: String, Codable, CaseIterable, Sendable { case white, black, grid }`
  - `public struct OverlayDocument: Codable, Equatable, Sendable { var version: Int = 1; var displays: [DisplayID: OverlayLayer]; var scratch: [DisplayID: OverlayLayer]; var scratchBackgrounds: [DisplayID: ScratchBackground]; subscript(_ ref: OverlayLayerRef) -> [OverlayItem] { get set } }`. The getter returns `[]` for a missing layer. Setting `[]` removes the key.
  - `public struct OverlayLayer: Codable, Equatable, Sendable { var items: [OverlayItem] }`. Decoding is lossy: an item whose `"t"` is unknown is skipped, not fatal.
  - `public struct OverlayItem: Identifiable, Codable, Equatable, Sendable { var id: UUID; var content: OverlayContent }`
  - `public enum OverlayContent: Equatable, Sendable { case stroke(Stroke), shape(ShapeItem), line(LineItem), text(TextItem), sticker(StickerItem), counter(CounterItem) }`. Pen vs highlighter is `Stroke.kind`. It is coded as `{"t": "<case>", "v": <payload>}`.
  - `public enum ShapeKind: String, Codable, CaseIterable, Sendable { case rectangle, roundedRectangle, ellipse, triangle, diamond, star, polygon }`
  - `public struct ShapeItem: Codable, Equatable, Sendable { var kind: ShapeKind; var rect: CGRect; var sides: Int /* polygon, 5...8 */; var color: RGBA; var width: CGFloat; var filled: Bool; var dashed: Bool }`. The fill is `color.withAlpha(OverlayStyle.fillAlpha)`.
  - `public enum ArrowHeads: String, Codable, Sendable { case none, end, both }`
  - `public struct LineItem: Codable, Equatable, Sendable { var start: CGPoint; var end: CGPoint; var control: CGPoint?; var heads: ArrowHeads; var color: RGBA; var width: CGFloat; var dashed: Bool }`. A `control` makes it a quadratic curve.
  - `public struct TextItem: Codable, Equatable, Sendable { var content: TextContent; var frame: CGRect }`
  - `public struct StickerItem: Codable, Equatable, Sendable { var emoji: String; var frame: CGRect }`
  - `public struct CounterItem: Codable, Equatable, Sendable { var number: Int; var center: CGPoint; var diameter: CGFloat; var color: RGBA }`
  - `public enum OverlayStyle { static let fillAlpha = 0.18 }`
  - `extension Stroke: Equatable`: compares id, kind, color, width and points.
  - `public struct DisplayDescriptor: Sendable { var uuid: String; var frame: CGRect }` and `public enum OverlayDisplayKey { static func keys(for displays: [DisplayDescriptor]) -> [DisplayID] }`. The result is in input order. A unique UUID is the key as-is. When UUIDs repeat, every display sharing that UUID gets `"\(uuid)#\(rank)"`, where rank 0… is ordered by `frame.minX`, then `frame.minY`.

- [ ] **Step 1: Write the failing tests** in `OverlayModelTests`:
  - `testRoundTripAllItemKinds`: a document with one item of every kind on display "A" plus a scratch layer and `scratchBackgrounds["A"] = .grid`. `decode(encode(doc)) == doc`.
  - `testDisplayDictionaryEncodesAsJSONObject`: `JSONSerialization` of the encoded doc gives `displays` as `[String: Any]` with key "A", not an array.
  - `testItemWireFormat`: decode a literal fixture `{"version":1,"displays":{"A":{"items":[{"id":"…","content":{"t":"counter","v":{"number":3,"center":[10,20],"diameter":32,"color":{…}}}}]}},"scratch":{},"scratchBackgrounds":{}}` and assert the counter. Pin the `CGPoint` coding to Foundation's default (`[x, y]`).
  - `testUnknownItemKindIsSkipped`: a layer with `{"t":"hologram"}` between two valid items decodes to the two valid items.
  - `testMissingOptionalFieldsDecode`: `{"displays":{}}` decodes with `version == 1` and empty `scratch`/`scratchBackgrounds` (`decodeIfPresent`).
  - `testSubscriptRemovesEmptyLayer`.
  - `testDuplicateUUIDsGetPositionSuffix`: descriptors `[("X", minX 1440), ("Y", 0), ("X", 0)]` give `["X#1", "Y", "X#0"]`.
  - `testUniqueUUIDsUnchanged`.
- [ ] **Step 2: Run** `swift test --filter OverlayModelTests > $S/logs/t1.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement** the types above. `OverlayContent` gets custom `Codable` over keys `t` and `v`. `OverlayLayer.init(from:)` decodes items through a wrapper whose failable init swallows errors from unknown `t` values only.
- [ ] **Step 4: Run** the filter, then the full `swift test`. Expected: PASS, all green.
- [ ] **Step 5: Commit** `feat(core): screen overlay model and display keys`.

### Task 2: Overlay geometry (snapping, shapes, arrows, curves)

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayGeometry.swift`
- Test: `Tests/InkNoteCoreTests/OverlayGeometryTests.swift`

**Interfaces:**
- Consumes: Task 1 types.
- Produces (`public enum OverlayGeometry`):
  - `static func snapAngle(_ p: CGPoint, from origin: CGPoint, step: CGFloat = .pi / 12) -> CGPoint`: keeps the length and rounds the angle to the nearest step (15°).
  - `static func dragRect(anchor: CGPoint, current: CGPoint, keepProportion: Bool, fromCenter: Bool) -> CGRect`: standardized. `keepProportion` uses side = max(|dx|, |dy|) and keeps the drag direction's signs. `fromCenter` treats the anchor as the centre.
  - `static func regularPolygon(in rect: CGRect, sides: Int) -> [CGPoint]`: inscribed in the rect's ellipse, first vertex at top-centre, clockwise on screen. `sides` is clamped to 3...12.
  - `static func star(in rect: CGRect, points: Int = 5, innerRatio: CGFloat = 0.5) -> [CGPoint]`: 2×points vertices, outer first at top-centre.
  - `static func path(for shape: ShapeItem) -> CGPath`. Triangle = top-centre, bottom-right, bottom-left. Diamond = edge midpoints. Rounded-rect corner radius = `min(24, min(w, h) * 0.2)`.
  - `static func curveControl(start: CGPoint, end: CGPoint, through m: CGPoint) -> CGPoint` = `2m − (start + end) / 2`, so the curve passes through `m` at t = 0.5.
  - `static func point(on line: LineItem, at t: CGFloat) -> CGPoint` and `static func flattened(_ line: LineItem, segments: Int = 24) -> [CGPoint]` (2 points when `control == nil`).
  - `static func headLength(lineWidth: CGFloat) -> CGFloat` = `max(12, lineWidth * 4)`.
  - `static func arrowHead(tip: CGPoint, from tail: CGPoint, lineWidth: CGFloat) -> [CGPoint]`: a 3-point triangle with a half-angle of 25°. When `tip == tail` it returns `[]`. For curves, `tail` is the control point.
  - `static func shaftPath(for line: LineItem) -> CGPath`: shortened by `0.6 × headLength` at each headed end so thick shafts don't poke through the tip. `static func headPolygons(for line: LineItem) -> [[CGPoint]]`.

- [ ] **Step 1: Write the failing tests:**
  - `testSnapAngleTo15Degrees`: from (0, 0), (100, 7) snaps to (100, 0) within 1e-6. (100, 30) snaps to 15° (length preserved).
  - `testDragRectKeepProportionAndCenter`: anchor (10, 10), current (40, 20), keep → 30×30 at (10, 10). From centre without keep → (−20, 0, 60, 20). Dragging up-left with keep gives a square ending at the anchor.
  - `testRegularPolygonVertices`: 6 sides in (0, 0, 100, 100). Count 6, first vertex (50, 0), every vertex at distance 50 from (50, 50).
  - `testStarAlternatesRadii`: 10 vertices. Even indices at radius 50, odd at 25.
  - `testShapePathsStayInsideRect`: for every `ShapeKind`, `path.boundingBoxOfPath` is inside `rect.insetBy(-0.5)`.
  - `testCurveControlPassesThroughDragPoint`: `point(on: line with curveControl(a, b, through: m), at: 0.5) == m`.
  - `testArrowHeadPointsAlongDirection`: tip (100, 0), tail (0, 0), width 2. Both base points have x == 100 − 12·cos25° (±1e-6).
  - `testArrowHeadZeroLengthIsFinite`: tip == tail gives `[]`, and `shaftPath` of a zero-length line has a finite bounding box.
  - `testShaftShortenedOnlyAtHeadedEnds`: heads `.end` shortens only the end; `.both` shortens both.
- [ ] **Step 2: Run** `swift test --filter OverlayGeometryTests > $S/logs/t2.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement** the functions above.
- [ ] **Step 4: Run** the filter, then the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): overlay geometry (snap, shapes, arrows, curves)`.

### Task 3: Hit-testing, transforms, diff undo

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayEditing.swift`, `Sources/InkNoteCore/Overlay/OverlayDiff.swift`
- Test: `Tests/InkNoteCoreTests/OverlayEditingTests.swift`, `Tests/InkNoteCoreTests/OverlayDiffTests.swift`

**Interfaces:**
- Consumes: Tasks 1–2.
- Produces:
  - `extension OverlayItem`:
    - `var bounds: CGRect`: visual bounds, including half the line width, arrowheads and the text fill outset (`TextMetrics.visualBounds`).
    - `func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool`. Strokes use `StrokeOps.hits`. Lines test distance to `flattened`. A filled shape tests path containment; an unfilled shape tests nearness to the outline (`path.copy(strokingWithWidth:)` contains). Text, sticker and counter test frame or circle containment.
    - `func translated(by d: CGSize) -> OverlayItem`: keeps `id`. A stroke gets a new `Stroke.id` via `Stroke.translated` so the geometry cache stays valid.
    - `func mapped(from old: CGRect, to new: CGRect) -> OverlayItem`: uniform scale `s = new.width / max(old.width, 1)` about `old.origin` → `new.origin`. Stroke widths and points scale. Text uses `RichTextEditing.scaled(_, by: s)` and `fittedFrame`. Stickers stay square. Counter diameters scale.
    - `func recolored(_ c: RGBA) -> OverlayItem`. Text uses `content.applying(.color(c), to: nil)`. Stickers are unchanged.
  - `public enum OverlayHitTesting`:
    - `static func topmost(at p: CGPoint, in items: [OverlayItem], tolerance: CGFloat) -> UUID?` (last item wins);
    - `static func intersecting(_ rect: CGRect, in items: [OverlayItem]) -> Set<UUID>` (bounds intersect);
    - `static func tolerance(for item: OverlayItem) -> CGFloat` = `max(6, width / 2 + 4)`.
  - `public struct OverlayDiff: Sendable { var layer: OverlayLayerRef; var removed: [(index: Int, item: OverlayItem)]; var added: [(index: Int, item: OverlayItem)]; static func make(old: [OverlayItem], new: [OverlayItem], layer: OverlayLayerRef) -> OverlayDiff?; func apply(_ items: inout [OverlayItem]); func revert(_ items: inout [OverlayItem]); var affectedBounds: CGRect? }`. It has the same semantics and order invariant as `PageDiff` (see its doc comment). There is no reorder operation in v1.
  - `public struct OverlayHistory: Sendable { static let limit = 100; mutating func record(_ d: OverlayDiff); mutating func popUndo(_ layer: OverlayLayerRef) -> OverlayDiff?; mutating func popRedo(_ layer: OverlayLayerRef) -> OverlayDiff?; mutating func pushRedo(_ d: OverlayDiff); mutating func pushUndo(_ d: OverlayDiff); func canUndo(_ layer: OverlayLayerRef) -> Bool; func canRedo(_ layer: OverlayLayerRef) -> Bool }`. Stacks are per layer. `record` clears only that layer's redo stack and drops the oldest entry past `limit`.

- [ ] **Step 1: Write the failing tests:**
  - `testHitTestPerKind`: a point on a stroke hits and one 20 pt away misses. A point inside an unfilled rectangle (centre) misses; on its edge it hits; inside a filled one it hits. A point near the middle of a curved line (t = 0.5) hits. A point inside a sticker frame hits.
  - `testTopmostPrefersLastItem`, `testMarqueeIntersects`.
  - `testTranslatedKeepsItemIDChangesStrokeID`.
  - `testMappedScalesUniformly`: a group box (0, 0, 100, 50) → width 200. The line end (100, 50) maps to (200, 100). The counter diameter doubles. The sticker stays square.
  - `testResizeFromZeroSizeBoxIsFinite`: `mapped(from: .zero-size rect, to: …)` gives finite bounds for every kind.
  - `testRecolorText`: every run's colour becomes `c`.
  - `testDiffRoundTripAddRemoveReplace`: old → new (delete index 1, replace index 2, append). `apply(old) == new` and `revert(new) == old`.
  - `testClearAllIsOneDiff`: `make(old: 5 items, new: [])` reverts to the exact 5 items in order.
  - `testHistoryIsolatedPerLayer`: undo on layer A never pops B's entries. Recording on A clears A's redo but not B's.
  - `testHistoryLimit`.
- [ ] **Step 2: Run** `swift test --filter 'OverlayEditingTests|OverlayDiffTests' > $S/logs/t3.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement.** `OverlayDiff.make` matches by id as `PageDiff.make` does.
- [ ] **Step 4: Run** the filter, then the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): overlay hit-testing, transforms and diff undo`.

### Task 4: Renderer and capture compositing

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayRenderer.swift`, `Sources/InkNoteCore/Overlay/OverlayCapture.swift`
- Test: `Tests/InkNoteCoreTests/OverlayRenderingTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3, `PageRenderer.draw(_:kind:color:in:)`, `StrokeGeometry.geometry(for:)`, `PageRenderer.drawPaper`, `TextMetrics.draw`.
- Produces:
  - `public enum OverlayRenderer`:
    - `static let highlighterOpacity: CGFloat = 0.45`;
    - `static func drawItems(_ items: [OverlayItem], in ctx: CGContext, clip: CGRect? = nil, hidden: Set<UUID> = [], moving: Set<UUID> = [], moveOffset: CGSize = .zero)`;
    - `static func draw(_ item: OverlayItem, in ctx: CGContext)`;
    - `static func drawScratchBackground(_ bg: ScratchBackground, in rect: CGRect, _ ctx: CGContext)`.
    - Order: all highlighter strokes first, inside **one** transparency layer drawn opaque, then composited at `highlighterOpacity` with `.normal` blend, so overlaps don't darken and the screen matches the capture. Everything else follows in z-order.
    - Dashed pattern: `[width * 3, width * 2]`. Fill: `color.withAlpha(OverlayStyle.fillAlpha)` under the outline.
    - Sticker: CoreText, "Apple Color Emoji" at `frame.height * 0.8`, centred.
    - Counter: a filled circle in `color` with a 1.5 pt white ring, and the white bold rounded-system number at `diameter * 0.5`, centred.
    - Grid uses `PageRenderer.drawPaper(.grid, …, color: .white)`. Black is solid `RGBA(0.08, 0.08, 0.09)`.
  - `public enum OverlayCapture`:
    - `static func composite(screenshot: CGImage?, screenSize: CGSize, scale: CGFloat, items: [OverlayItem], scratch: (background: ScratchBackground, items: [OverlayItem])?) -> CGImage?`. The output pixel size is `screenshot`'s size when present, else `screenSize * scale`. With no screenshot the base is white. With `scratch`, the scratch board covers the screen, and the scratch items draw above it.
    - `static func pngData(_ image: CGImage) -> Data?`.

- [ ] **Step 1: Write the failing tests.** Add a helper `yDownBitmap(w, h) -> CGContext` (translate + scale −1) and `pixel(ctx, x, y)` that reads rows from the top.
  - `testPenLineDrawsColour`: a red horizontal line at y = 20 → pixel (50, 20) is red and (50, 40) is clear.
  - `testOverlappingHighlightersDoNotDarken`: two crossing yellow highlighter strokes. The pixel at the crossing equals the pixel on a single stroke (±2 per channel).
  - `testFilledShapeTintAndDash`: the filled rect centre has alpha ≈ 0.18 × 255 (±6). In a dashed rect, the edge has both painted and clear samples.
  - `testArrowHeadPainted`: a pixel just behind the tip, inside the head triangle, is painted.
  - `testStickerZWJEmojiRendersOffMain`: render `StickerItem(emoji: "👩🏽‍💻")` on a background queue → painted pixels in the frame.
  - `testCounterNumberIsWhiteOnColour`.
  - `testConcurrentRendering`: `DispatchQueue.concurrentPerform(iterations: 4)`, each drawing 100 mixed items 20× without crashing.
  - `testCompositeScalesAndKeepsTopLeftOrigin`: a 100×80-pt screen at scale 2 with a blue 200×160 screenshot. A red counter at centre (10, 10), diameter 8, makes output pixel (20, 20) red (row 0 = top). Pixel (150, 150) stays blue.
  - `testCompositeWithoutScreenshotIsWhite`: opaque white at a corner.
  - `testCompositeScratchCoversScreen`: scratch `.black` → a corner pixel is near-black even with a blue screenshot.
- [ ] **Step 2: Run** `swift test --filter OverlayRenderingTests > $S/logs/t4.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement.** The renderer never touches NSFont/NSColor/NSGraphicsContext. Use CTFont and CGColor.
- [ ] **Step 4: Run** the filter, then the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): overlay renderer and capture compositing`.

### Task 5: Persistence and `OverlayEditor`

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayStore.swift`, `Sources/InkNoteCore/Overlay/OverlayEditor.swift`
- Test: `Tests/InkNoteCoreTests/OverlayStoreTests.swift`, `Tests/InkNoteCoreTests/OverlayEditorTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3, `LibraryStore.defaultRoot(environment:currentDirectory:)`, `LibraryStore.libraryRootVariable`, `Debouncer`.
- Produces:
  - `public enum OverlayStore`:
    - `static func fileURL(environment: [String: String] = ProcessInfo.processInfo.environment, currentDirectory: String = FileManager.default.currentDirectoryPath) -> URL`. With a usable `INKNOTE_LIBRARY_ROOT` it is `<root>/overlay.json`; `LibraryStore.reload` ignores non-UUID entries. Otherwise it is `defaultRoot().deletingLastPathComponent()/overlay.json`, i.e. `Application Support/InkNote/overlay.json`, next to `Notebooks/`.
    - `static func load(from url: URL) -> OverlayLoadResult`, where `public struct OverlayLoadResult { var document: OverlayDocument; var backedUpCorruptFileTo: URL? }`. A missing file gives an empty doc. Undecodable data is moved to `overlay.corrupt-<yyyyMMdd-HHmmss>.json` beside it and an empty doc is returned.
    - `static func save(_ doc: OverlayDocument, to url: URL) throws`: atomic write, creating the folder.
  - `public final class OverlaySaver: @unchecked Sendable { init(url: URL, delay: TimeInterval = 0.8, schedule: …default main asyncAfter…); func schedule(_ doc: OverlayDocument); func flush() }`. It debounces with `Debouncer`, encodes and writes on a private serial queue, and logs failures with `NSLog` without crashing. `flush()` writes the latest pending doc synchronously; it is used on quit.
  - `@MainActor public final class OverlayEditor: ObservableObject`:
    - `init(document: OverlayDocument = OverlayDocument(), saver: OverlaySaver? = nil)`;
    - state: `@Published private(set) var document`, `@Published private(set) var selection: Set<UUID>`, `private(set) var selectionLayer: OverlayLayerRef?`, `@Published var drawingsHidden = false`, `@Published private(set) var scratchShown: Set<DisplayID>`;
    - `var onLayerChanged: ((OverlayLayerRef, CGRect?) -> Void)?` (nil rect = whole layer);
    - layers: `func activeLayer(for display: DisplayID) -> OverlayLayerRef` (scratch when shown), `func items(_ layer: OverlayLayerRef) -> [OverlayItem]`;
    - edits, each one undo step: `func mutate(_ layer: OverlayLayerRef, _ body: (inout [OverlayItem]) -> Void)`, `func add(_ item: OverlayItem, to layer: OverlayLayerRef)`, `func replace(_ item: OverlayItem, in layer: OverlayLayerRef)`;
    - gestures: `func beginGesture(_ layer: OverlayLayerRef)` / `func endGesture()` coalesce mutations into one diff. `func erase(in layer: OverlayLayerRef, samples: [CGPoint], radius: CGFloat) -> CGRect?` removes every item hit by any sample (whole-object eraser);
    - `func clearAll(_ layer: OverlayLayerRef)` and `func clearAllConnected(_ displays: [DisplayID])` (screen + scratch layers of each, one undo step per layer);
    - history: `func undo(_ layer: OverlayLayerRef)`, `func redo(_ layer: OverlayLayerRef)`, `func canUndo(_ layer: OverlayLayerRef) -> Bool`, `func canRedo(_ layer: OverlayLayerRef) -> Bool`;
    - selection: `func select(_ ids: Set<UUID>, in layer: OverlayLayerRef)`, `func selectAll(in layer: OverlayLayerRef)`, `func clearSelection()`, `func selectionBounds() -> CGRect?`, `func deleteSelection()`, `func duplicateSelection()` (new ids, offset +16, the copies become the selection), `func translateSelection(by d: CGSize)`, `func mapSelection(from old: CGRect, to new: CGRect)`, `func recolorSelection(_ c: RGBA)`;
    - text: `func commitText(id: UUID?, content: TextContent, frame: CGRect, in layer: OverlayLayerRef)`. An empty string deletes an existing item and adds nothing new. The frame goes through `fittedFrame`;
    - board: `func setScratch(_ shown: Bool, background: ScratchBackground?, display: DisplayID)`;
    - `func nextCounterNumber(in layer: OverlayLayerRef) -> Int` = (max counter number in the layer) + 1, so Xoá hết resets it to 1;
    - every document change calls `saver?.schedule(document)`.

- [ ] **Step 1: Write the failing store tests:**
  - `testFileURLFollowsLibraryRootVariable`: env pointing at a temp dir gives `<tmp>/overlay.json`.
  - `testDefaultFileURLIsBesideNotebooks`: env `[:]` gives a path ending in `Application Support/InkNote/overlay.json`. Compute the path only; never read or write it.
  - `testSaveLoadRoundTrip`, `testMissingFileLoadsEmpty`.
  - `testCorruptFileIsBackedUpNotOverwritten`: write `"{not json"`, load it, then save a new doc. The backup holds exactly `"{not json"` and `backedUpCorruptFileTo` is set.
  - `testSaverDebouncesToLastDocument`: with an injected schedule, three `schedule` calls then fire produce one write containing the third doc.
  - `testFlushWritesSynchronously`.
- [ ] **Step 2: Write the failing editor tests:**
  - `testAddUndoRedo`.
  - `testLayersIsolated`: undo on display B leaves A untouched.
  - `testClearAllUndoRestoresOrder`.
  - `testEraseGestureIsOneUndoStep`: three erase calls inside one gesture, then one undo restores all removed items.
  - `testSelectionOps`: translate, recolor and duplicate each record one step. Duplicate gives new ids offset by 16.
  - `testCommitEmptyTextDeletes`.
  - `testCounterNumberingResetsAfterClear`: 1, 2, clearAll → 1. Undo of the clear → next is 3.
  - `testDisconnectedDisplayLayerSurvivesSave`: a doc with layers "A" and "GONE". Edit "A", flush, reload. "GONE" is unchanged.
  - `testHiddenDoesNotChangeDocument`.
  - `testActiveLayerFollowsScratch`.
- [ ] **Step 3: Run** `swift test --filter 'OverlayStoreTests|OverlayEditorTests' > $S/logs/t5.log 2>&1`. Expected: FAIL.
- [ ] **Step 4: Implement.** `OverlayEditor` keeps an `OverlayHistory` and applies diffs exactly as `NotebookEditor.mutatePage` does. `onLayerChanged` carries `diff.affectedBounds` padded by 4.
- [ ] **Step 5: Run** the filter, then the full suite. Expected: PASS.
- [ ] **Step 6: Commit** `feat(core): overlay persistence and editor`.

### Task 6: Tool interaction state machine

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayTool.swift`, `Sources/InkNoteCore/Overlay/OverlayInteraction.swift`
- Modify: `Sources/InkNoteCore/Geometry/StrokeOps.swift` (add `finishedPoints`), `Sources/InkNoteCore/Editor/CanvasInteraction.swift:~175-186` (`finishInk` calls it; behaviour unchanged)
- Test: `Tests/InkNoteCoreTests/OverlayInteractionTests.swift`

**Interfaces:**
- Consumes: Tasks 1–5, `LiveStrokeBuilder`, `OverlayGeometry`, `OverlayHitTesting`.
- Produces:
  - `public enum OverlayTool: String, Codable, CaseIterable, Sendable { case pen, highlighter, line, arrow, curve, shape, text, sticker, counter, laser, eraser, select }`, with:
    - `title`: "Bút", "Bút highlight", "Đường thẳng", "Mũi tên", "Đường cong", "Hình", "Chữ", "Nhãn dán", "Số thứ tự", "Bút laser", "Tẩy", "Chọn";
    - `key: String?`: p, h, l, a, c, r, t, nil, n, x, e, v;
    - `symbol` (SF Symbol);
    - `help` = "\(title) (\(KEY))" when a key exists.
  - `public enum OverlayToolMetrics`: `static func widths(for: OverlayTool) -> [CGFloat]` returns pen `[2, 3.5, 6, 10]`, highlighter `[12, 20, 32]`, line/arrow/curve/shape `[2, 4, 7]`, counter (diameters) `[24, 32, 44]`, laser `[6]`, else `[]`. Also `defaultTextSize: CGFloat = 24`, `defaultStickerSize: CGFloat = 56`, `minimumDrag: CGFloat = 4`, `stickers = ["✅","❌","⭐","❓","❗","💡","📌","👉","🔥","👍"]`.
  - `public struct OverlayDrawSettings: Equatable, Sendable { var tool: OverlayTool; var color: RGBA; var width: CGFloat; var shapeKind: ShapeKind; var polygonSides: Int; var filled: Bool; var dashed: Bool; var arrowHeads: ArrowHeads; var arrowCurved: Bool; var straightHighlighter: Bool; var textSize: CGFloat; var sticker: String; var stickerSize: CGFloat }`
  - `StrokeOps.finishedPoints(_ raw: [InkPoint], kind: StrokeKind, viewScale: CGFloat, shift: Bool, straighten: Bool) -> [InkPoint]`, extracted verbatim from `CanvasInteraction.finishInk`.
  - `@MainActor public final class OverlayInteraction`:
    - `init(editor: OverlayEditor, layer: OverlayLayerRef)`;
    - `var layer: OverlayLayerRef`, `var settings: OverlayDrawSettings`;
    - `private(set) var live: LiveStrokeBuilder?`, `liveColor: RGBA`, `preview: OverlayItem?`, `marquee: CGRect?`, `bendHandle: CGPoint?`;
    - `var onBeginTextEditing: ((OverlayItem?, CGPoint) -> Void)?`, `var onLaser: ((CGPoint, _ ended: Bool) -> Void)?`;
    - `func down(at p: CGPoint, pressure: CGFloat, modifiers: NSEvent.ModifierFlags, clickCount: Int) -> CGRect?`, `func dragged(to p: CGPoint, pressure: CGFloat, modifiers: NSEvent.ModifierFlags) -> CGRect?`, `func up(at p: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGRect?`, `func modifiersChanged(_ m: NSEvent.ModifierFlags) -> CGRect?` (re-snaps the rubber band), `func cancel()`, `var isBusy: Bool`. A returned rect is the dirty region (`.infinite` = all), as in `CanvasInteraction`.
  - Behaviour the tests pin:
    - pen/highlighter: like `CanvasInteraction`, using `finishedPoints`;
    - line/arrow: ⇧ snaps the end with `snapAngle`. Shorter than `minimumDrag` → nothing. Arrow uses `settings.arrowHeads`; with `arrowCurved` it behaves like curve but keeps its heads;
    - curve: the first drag commits a `LineItem` with `control` = midpoint and sets `bendHandle` to the midpoint. A later `down` within 12 pt of `bendHandle` drags the bend: `control = curveControl(start:end:through: p)`, as one `replace` on up. A `down` elsewhere clears the handle and starts a new curve. ⇧ snaps the end point;
    - shape: `dragRect(keepProportion: ⇧, fromCenter: ⌥)`. Below `minimumDrag` in both dimensions → nothing;
    - sticker: click → a `defaultStickerSize` square centred at p. Drag → a square from the anchor with side max(|dx|, |dy|), min 16;
    - counter: click → `nextCounterNumber`, diameter = `settings.width`;
    - text: click on a text item → `onBeginTextEditing(item, p)`, else `onBeginTextEditing(nil, p)`;
    - eraser: whole-object, inside `beginGesture`/`endGesture`;
    - laser: `onLaser` only. The document and history never change;
    - select:
      - click on an item selects it (⇧ toggles);
      - a click on empty space clears the selection, and a drag there is a marquee (`intersecting`);
      - a drag on a selected item moves the selection, one diff on up;
      - a `down` within 8 pt of the selection bounds' bottom-right corner resizes uniformly via `mapSelection`. A single selected text item uses `TextContent.resizedFrame` instead.

- [ ] **Step 1: Write the failing tests** (each with a fresh `OverlayEditor` and layer "A"):
  - `testPenCommitsSmoothedStroke`, `testHighlighterShiftIsTwoPoints`.
  - `testLineShiftSnaps15`: drag (0, 0) → (100, 7) with ⇧. `end.y == 0`.
  - `testClickWithShapeToolCreatesNothing`: also for line, arrow and curve.
  - `testRectangleShiftIsSquareAltFromCenter`, `testPolygonUsesSides`.
  - `testArrowBothHeads`.
  - `testCurveBendIsOneUndoStep`: the first drag commits, the bend drag replaces. Undo → control back at the midpoint. Undo again → empty.
  - `testStickerClickAndDragSizes`, `testCounterAutoIncrement`.
  - `testTextClickCallsBeginEditing`: nil for empty space, the item for a text hit.
  - `testEraserGestureOneUndo`.
  - `testLaserNeverTouchesDocument`: `canUndo == false` and the items are empty after a laser drag.
  - `testSelectMarqueeMoveAndResize`.
  - `testFinishedPointsMatchesOldFinishInk`: for a wobbly highlighter input with ⇧ / straighten / neither, `finishedPoints` equals what `CanvasInteraction` produced before the extraction. Record the expected points from the current code before refactoring.
- [ ] **Step 2: Run** `swift test --filter OverlayInteractionTests > $S/logs/t6.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement** `finishedPoints` first and switch `CanvasInteraction.finishInk` to it. Then write the overlay types.
- [ ] **Step 4: Run** `swift test --filter 'OverlayInteractionTests|CanvasInteractionTests'`, then the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): overlay tool interaction`.

### Task 7: Mode machine, hotkey bindings, preferences, toolbar placement

**Files:**
- Create: `Sources/InkNoteCore/Overlay/OverlayMode.swift`, `Sources/InkNoteCore/Overlay/HotKeyBinding.swift`, `Sources/InkNoteCore/Overlay/OverlayPreferences.swift`
- Test: `Tests/InkNoteCoreTests/OverlayModeTests.swift`, `Tests/InkNoteCoreTests/HotKeyBindingTests.swift`, `Tests/InkNoteCoreTests/OverlayPreferencesTests.swift`

**Interfaces:**
- Produces:
  - `public enum OverlayMode: Equatable, Sendable { case off, draw, use, temporaryDraw }`
  - `public struct OverlayModeState: Equatable, Sendable`:
    - read-only state: `private(set) var mode = OverlayMode.off`, `private(set) var drawingsHidden = false`, `private(set) var scratchVisible = false`, `private(set) var gestureActive = false`;
    - `enum Event { case toggle, turnOff, escape, optionDown, optionUp, toggleHidden, showScratch, hideScratch, gestureBegan, gestureEnded, setDraw, setUse }`;
    - `mutating func handle(_ e: Event)`;
    - derived flags: `var panelsVisible: Bool` (≠ off), `var acceptsMouse: Bool` (draw or temporaryDraw), `var wantsKey: Bool` (draw), `var samplesModifiers: Bool` (use or temporaryDraw);
    - `func interactionModifiers(_ raw: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags` strips `.option` in temporaryDraw.
  - Transition rules:
    - off + toggle → draw;
    - draw + toggle → use;
    - use or temporaryDraw + toggle → draw;
    - draw + escape → use (escape does nothing elsewhere);
    - use + optionDown → temporaryDraw;
    - temporaryDraw + optionUp → use, or, while `gestureActive`, at the next `gestureEnded`;
    - turnOff → off;
    - any entry into draw or temporaryDraw sets `drawingsHidden = false`;
    - showScratch → draw with `scratchVisible = true`, and any move to use or off sets `scratchVisible = false`.
  - `public struct HotKeyModifiers: OptionSet, Codable, Hashable, Sendable { control, option, shift, command }`
  - `public struct HotKeyBinding: Codable, Hashable, Sendable`:
    - `var keyCode: UInt32; var modifiers: HotKeyModifiers`;
    - defaults: `static let defaultToggle = HotKeyBinding(keyCode: 2 /* kVK_ANSI_D */, modifiers: [.control, .option])` and `static let defaultHide = HotKeyBinding(keyCode: 4 /* kVK_ANSI_H */, modifiers: [.control, .option])`;
    - `var carbonModifiers: UInt32`: controlKey 0x1000, optionKey 0x0800, shiftKey 0x0200, cmdKey 0x0100;
    - `var displayString: String`: order ⌃⌥⇧⌘, then the key name (A–Z, 0–9, F1–F12, Space, arrows, else `"Phím \(keyCode)"`);
    - `init(keyCode: UInt32, modifiers: HotKeyModifiers)` and `init(keyCode: UInt16, flags: NSEvent.ModifierFlags)`.
  - `public enum HotKeyIssue: Equatable { case needsModifier, sameAsOther, reserved; var message: String }`, with Vietnamese messages: "Cần ít nhất một phím ⌃, ⌥ hoặc ⌘.", "Trùng với phím tắt còn lại.", "Tổ hợp này dành cho hệ thống.".
  - `static func validate(_ b: HotKeyBinding, other: HotKeyBinding) -> HotKeyIssue?`. `reserved` covers Esc, ⌘Q, ⌘W, ⌘Tab and ⌘Space.
  - `public struct OverlayPreferences: Codable, Equatable, Sendable`:
    - tool settings: `tool: OverlayTool = .pen`, `colors: [String: RGBA]` (keyed by tool raw value), `widthIndex: [String: Int]`, `shapeKind = .rectangle`, `polygonSides = 6`, `filled = false`, `dashed = false`, `arrowHeads = .end`, `arrowCurved = false`, `straightHighlighter = false`, `textSize = 24`, `sticker = "⭐"`;
    - toolbar: `toolbarOffsets: [DisplayID: CGPoint]`, `toolbarDisplay: DisplayID?`, `toolbarCollapsed = false`;
    - hotkeys and capture: `toggleHotKey = .defaultToggle`, `hideHotKey = .defaultHide`, `screenNotesNotebookID: UUID?`;
    - every field decodes with `decodeIfPresent`;
    - `static let defaultsKey = "overlay.preferences"`, `static func load(from: UserDefaults) -> OverlayPreferences`, `func save(to: UserDefaults)`;
    - `func drawSettings() -> OverlayDrawSettings`. A missing colour means `RGBA.penPalette[2]` (red) for laser, `highlighterPalette[0]` for the highlighter, else `penPalette[1]` (blue).
  - `public enum ToolbarPlacement`:
    - `static func origin(size: CGSize, savedOffset: CGPoint?, visibleFrame: CGRect) -> CGPoint` (AppKit bottom-left coordinates). The saved offset is relative to `visibleFrame.origin`, then clamped fully inside. Without one: top-centre, 12 pt below `visibleFrame.maxY`;
    - `static func offset(of origin: CGPoint, in visibleFrame: CGRect) -> CGPoint`.

- [ ] **Step 1: Write the failing tests:**
  - `testToggleCycle`: off → draw → use → draw.
  - `testEscapeOnlyInDraw`.
  - `testOptionHoldInUse`, `testOptionIgnoredInDrawAndOff`.
  - `testOptionStrippedInTemporaryDraw`: `interactionModifiers([.option, .shift]) == [.shift]` in temporaryDraw; unchanged in draw.
  - `testOptionUpDuringGestureDefersReturn`.
  - `testEnteringDrawUnhides`.
  - `testScratchForcesDrawAndHidesOnUse`.
  - `testDerivedFlagsPerMode`: a table over all four modes.
  - `testCarbonModifiers`: ⌃⌥ = 0x1800.
  - `testDisplayStrings`: "⌃⌥D", "⌃⌥H", "⌥⇧⌘F5".
  - `testValidate`: shift-only → `.needsModifier`; equal to the other → `.sameAsOther`; ⌘Q → `.reserved`.
  - `testInitFromEventFlagsIgnoresCapsLockAndFn`.
  - `testPreferencesDecodeFromEmptyObject` gives the defaults. `testPreferencesUnknownToolFallsBack`: `"tool":"hologram"` → `.pen`, with the other fields kept.
  - `testPreferencesRoundTripThroughUserDefaults`: use `UserDefaults(suiteName: UUID().uuidString)` and remove the domain in teardown.
  - `testToolbarDefaultTopCentre`, `testToolbarSavedOffsetClampedOnSmallerScreen`.
- [ ] **Step 2: Run** `swift test --filter 'OverlayModeTests|HotKeyBindingTests|OverlayPreferencesTests' > $S/logs/t7.log 2>&1`. Expected: FAIL.
- [ ] **Step 3: Implement.** The unknown-tool fallback needs a custom `init(from:)` that decodes `tool` with `try?`.
- [ ] **Step 4: Run** the filter, then the full suite. Expected: PASS.
- [ ] **Step 5: Commit** `feat(core): overlay modes, hotkey bindings and preferences`.

### Task 8: Drawing panels, canvas and controller (app), plus the debug driver

**Files:**
- Create:
  - `Sources/InkNote/Overlay/OverlayPanel.swift`
  - `Sources/InkNote/Overlay/OverlayCanvasView.swift`
  - `Sources/InkNote/Overlay/ScreenOverlayController.swift`
  - `Sources/InkNote/Overlay/NSScreen+Display.swift`
  - `Sources/InkNote/App/OverlayDebugDriver.swift` (`#if DEBUG`)
- Modify:
  - `Sources/InkNote/App/InkNoteApp.swift`: add a "Vẽ trên màn hình" menu item; route `performUndo` to the overlay when the key window is an `OverlayPanel`; flush the overlay in the willTerminate observer; start `OverlayDebugDriver` instead of `SnapshotDriver` when its variable is set.
  - `Sources/InkNote/App/SnapshotDriver.swift`: extract `static func isSafeLibrary(_ library: LibraryStore) -> Bool` from the existing guard.

**Interfaces:**
- Consumes: Tasks 1–7.
- Produces:
  - `NSScreen.displayDescriptor: DisplayDescriptor`: UUID string from `CGDisplayCreateUUIDFromDisplayID(deviceDescription[.init("NSScreenNumber")])`. `NSScreen.overlayKeys(_ screens: [NSScreen]) -> [DisplayID]` uses `OverlayDisplayKey.keys`.
  - `final class OverlayPanel: NSPanel`: `init(screen: NSScreen)`. It is borderless and non-activating at the level and collectionBehavior from Global Constraints. `backgroundColor = .clear`, `isOpaque = false`, `hasShadow = false`, `canBecomeKey == true`, `canBecomeMain == false`, `hidesOnDeactivate = false`.
  - `final class OverlayCanvasView: NSView` (`isFlipped = true`, layer-backed):
    - `init(display: DisplayID, editor: OverlayEditor, controller: ScreenOverlayController)`, `var interaction: OverlayInteraction`;
    - committed items are cached in a bitmap (a `CGContext` at the backing scale). Only the `onLayerChanged` dirty rect is re-rendered with `OverlayRenderer.drawItems(clip:)` and pushed to `layer.contents`;
    - the live stroke and preview live on a separate sublayer view, redrawn only in their dirty rect;
    - the laser is a `CAShapeLayer` path with an opacity fade over 1.5 s, removed when it finishes;
    - `flashEdge()`: a 4 pt accent-colour (`Theme.NS.accent`) border `CAShapeLayer` that fades out after 1 s;
    - selection chrome: a dashed accent border plus the corner handle, matching the editor's selection look;
    - mouse and tablet events: pressure via `PressureCurve` when `event.subtype == .tabletPoint`, modifiers through `controller.modeState.interactionModifiers`. It reports `gestureBegan`/`gestureEnded` to the controller;
    - keys when key: the tool keys from `OverlayTool.key`, ⌘Z, ⇧⌘Z, ⌘A, ⌘D, Delete/Backspace and Esc (→ `controller.handle(.escape)`).
  - `@MainActor final class ScreenOverlayController: ObservableObject`:
    - `static let shared` (built with `OverlayStore.fileURL()`, and `UserDefaults.standard` unless the driver injects a suite);
    - `@Published private(set) var modeState: OverlayModeState`, `let editor: OverlayEditor`, `@Published var preferences: OverlayPreferences` (saved on change);
    - `func handle(_ e: OverlayModeState.Event)`, `func toggle()`, `func turnOff()`, `func toggleHidden()`, `func flush()`;
    - `func canvas(for display: DisplayID) -> OverlayCanvasView?`, `func displayUnderMouse() -> DisplayID?`;
    - after each event it applies the state: order panels in or out, `ignoresMouseEvents = !acceptsMouse`, `makeKey()` on the panel under the mouse when `wantsKey`, else `resignKey()`. It also starts and stops the 60 Hz `Timer` (tolerance 4 ms) that samples `NSEvent.modifierFlags.contains(.option)`, only while `samplesModifiers`, and calls `flashEdge()` when entering draw;
    - it rebuilds the panels on `NSApplication.didChangeScreenParametersNotification`, and loads with `OverlayStore.load`. A corrupt-file backup shows one Vietnamese alert: "Không đọc được nét vẽ đã lưu. Bản cũ được giữ ở <tên tệp>.".
  - `OverlayDebugDriver` (DEBUG):
    - `INKNOTE_OVERLAY_SNAPSHOT_DIR=<dir>` plus the required `INKNOTE_LIBRARY_ROOT` (`SnapshotDriver.isSafeLibrary`). `INKNOTE_OVERLAY_SNAPSHOT_STAGES` takes a comma list; the default is all stages added so far.
    - It uses `UserDefaults(suiteName: "InkNote.overlay-snapshot")`, wiped at start, deletes `<root>/overlay.json` at start, and skips hotkey registration. A 60 s watchdog terminates the app.
    - Each stage synthesizes events with `NSEvent.mouseEvent`/`keyEvent(… windowNumber: panel.windowNumber …)` → `panel.sendEvent`, as `SnapshotDriver.dragTextHandle` does.
    - It saves `overlay-<stage>.png`: the main-screen panel captured with `WindowImage.capture(windowNumber:)` and composited over white, plus the toolbar panel when present.
    - It NSLogs `overlay <stage>: mode=… ignoresMouse=… level=… behavior=… key=… items=… modifierTimer=…`. It always turns the overlay off before terminating.

- [ ] **Step 1:** Build the panel, canvas and controller and the main-menu item. Then add driver stages:
  - `modes`: toggle → log; Esc key → log; simulate ⌥ by calling `controller.handle(.optionDown/.optionUp)` → log; turnOff → log.
  - `draw`: in draw mode, a pen stroke, a highlighter stroke, a ⇧ line, a both-headed arrow, a curve plus a bend, every shape kind in a row (filled and dashed variants), 3 counters, a sticker, a laser drag. Snapshot right after the laser and again after 2 s (laser gone). Then ⌘Z ×2 and ⇧⌘Z ×1 → log the item counts.
  - `persist`: flush, then decode `<root>/overlay.json` and log the item count. It must equal the live count.
- [ ] **Step 2: Verify:**
  - `swift build > $S/logs/t8-build.log 2>&1` and the full `swift test` are green;
  - run `INKNOTE_LIBRARY_ROOT=$S/lib INKNOTE_OVERLAY_SNAPSHOT_DIR=$S/shots .build/debug/InkNote > $S/logs/t8-run.log 2>&1`, then grep the `overlay ` lines;
  - expected: `ignoresMouse=true` in use/off and `false` in draw; `modifierTimer=true` only in use/temporaryDraw; `level=25`; `key=true` only in draw; counts match after undo/redo and after reloading;
  - Read the downscaled PNGs and check that every tool renders, that the highlighter overlap is even and that the laser has faded.
- [ ] **Step 3: Commit** `feat: screen overlay panels, canvas and modes`.

### Task 9: Floating toolbar, tool options, text and stickers (app)

**Files:**
- Create:
  - `Sources/InkNote/Overlay/OverlayToolbarPanel.swift`
  - `Sources/InkNote/Overlay/OverlayToolbarView.swift`
  - `Sources/InkNote/Overlay/OverlayOptionsView.swift`
  - `Sources/InkNote/Overlay/OverlayTextEditing.swift`
  - `Sources/InkNoteCore/Overlay/OverlayToolOptions.swift`
- Modify:
  - `Sources/InkNoteCore/Editor/TextStyleState.swift`: add the `TextStyleApplying` protocol;
  - `Sources/InkNoteCore/Editor/NotebookEditor.swift`: conform to it;
  - `Sources/InkNoteCore/Overlay/OverlayEditor.swift`: conform to it;
  - `Sources/InkNote/Editor/TextOptions.swift`: the controls take `any TextStyleApplying` instead of `NotebookEditor`;
  - `Sources/InkNote/App/OverlayDebugDriver.swift`: add stages.
- Test: `Tests/InkNoteCoreTests/OverlayToolOptionsTests.swift`

**Interfaces:**
- Consumes: Tasks 5–8, `RichTextView`, `RichTextEditing.configure/content/apply/mixedStyle`, `TextStyleState`.
- Produces:
  - `@MainActor public protocol TextStyleApplying: AnyObject { var textStyle: TextStyleState { get }; func applyTextStyle(_ change: TextStyleChange) }`.
  - `OverlayEditor` adds:
    - `let textStyle = TextStyleState()`;
    - `var textDefaults: TextContent`, which starts at size 24 in the current colour;
    - `weak var textHost: OverlayTextHost?`, where `@MainActor public protocol OverlayTextHost: AnyObject { func applyTextStyle(_ change: TextStyleChange) -> Bool }`;
    - `applyTextStyle` routes to the host first, then to the selected text items (one `mutate`, `fittedFrame`), then to `textDefaults`.
  - `public enum OverlayOptionSection: String, Sendable { case colors, widths, straighten, shapeKind, polygonSides, fillDash, arrowKind, textStyle, stickers, hint, recolor, duplicate, delete }`.
  - `public enum OverlayToolOptions { static func sections(for tool: OverlayTool, shapeKind: ShapeKind = .rectangle, hasSelection: Bool, selectionHasText: Bool = false) -> [OverlayOptionSection]; static func hint(for tool: OverlayTool) -> String? }`:
    - pen `[.colors, .widths]`; highlighter `[.colors, .widths, .straighten]`;
    - line/curve `[.colors, .widths, .fillDash]` (the dash toggle only), arrow `[.colors, .widths, .arrowKind, .fillDash]`;
    - shape `[.colors, .widths, .shapeKind, .fillDash]`, with `.polygonSides` after `.shapeKind` only when `shapeKind == .polygon`;
    - text `[.colors, .textStyle]`, sticker `[.stickers]`, counter `[.colors, .widths]`, laser `[.colors]`;
    - eraser `[.hint]` (hint "Chạm vào nét để xoá cả nét");
    - select: `[.hint]` without a selection (hint "Bấm hoặc kéo khung để chọn · ⌘A chọn hết"), else `[.recolor, .duplicate, .delete]`, with `.textStyle` inserted after `.recolor` when the selection has text.
    - The colour section is the `RGBA.penPalette` swatches (`highlighterPalette` for the highlighter) plus `CustomColorButton`.
  - `final class OverlayToolbarPanel: NSPanel`. It is non-activating at the toolbar level, `isMovableByWindowBackground = true`, and hosts `OverlayToolbarView` in an `NSHostingView`. `windowDidMove` saves `ToolbarPlacement.offset` under the screen it now sits on. It is always clickable: it never sets `ignoresMouseEvents`.
  - `OverlayToolbarView` (SwiftUI, same capsule/accent language as `ToolPalette`):
    - **Vẽ** (expanded):
      - a mode segment "Vẽ | Dùng máy" (`SegmentedPills`);
      - the 12 tool `IconButton`s with `help` from `OverlayTool.help`;
      - the options row;
      - undo/redo, "Xoá hết" (confirmation-free, because it is undoable), a "Bảng tạm" `IconMenu` (Task 11) and "Chụp vào sổ tay" (Task 11);
      - collapse and "Tắt".
    - **Dùng máy:** a compact pill at opacity 0.6 (1.0 on hover) with a "Dùng máy" label and a "Vẽ" button.
    - **Collapsed:** a pill with the current tool icon and an expand chevron.
  - Text: `OverlayTextEditing` attaches a `RichTextView` to the canvas through `RichTextEditing.configure(tv, content:, zoom: 1, paper: .clear)` and registers as `editor.textHost`. Esc or a click outside commits through `editor.commitText`. The first Esc while editing only commits; it does not switch mode.
  - Stickers: the palette lists `OverlayToolMetrics.stickers` plus "Khác…". "Khác…" makes a hidden 1×1 `NSTextView` in the canvas first responder and calls `NSApp.orderFrontCharacterPalette(nil)`. Its `insertText` takes the first grapheme as `preferences.sticker`.

- [ ] **Step 1: Write the failing test** `OverlayToolOptionsTests`: the lists above for each tool; `.polygonSides` appears only for `.polygon`; select with text; no duplicate sections in any combination.
- [ ] **Step 2: Run** `swift test --filter OverlayToolOptionsTests > $S/logs/t9.log 2>&1`. Expected: FAIL. Implement it, then run again. Expected: PASS.
- [ ] **Step 3: Implement** the protocol refactor (the notebook text controls keep working), the toolbar panel and view, the options, text editing and the sticker input.
- [ ] **Step 4: Verify:**
  - the full suite and `swift build` are green;
  - add driver stages:
    - `toolbar`: snapshot the toolbar in draw, use and collapsed states, light and dark (`INKNOTE_SNAPSHOT_APPEARANCE`). Log a hit-test of the toolbar panel in use mode: it must be the toolbar's hosting view, not nil;
    - `text`: click with the text tool, insert "Đạo hàm ∂f/∂x 👍🏽", apply bold through `editor.applyTextStyle(.bold)` with the text selected, Esc. Snapshot and log the committed `TextItem` string;
    - `select`: ⌘A, drag the handle +80 pt, recolor, ⌘D, Delete. Log the counts;
  - run the existing `SnapshotDriver` (`INKNOTE_SNAPSHOT_DIR`) as well: the notebook text tool palette must look unchanged after the `TextStyleApplying` refactor.
- [ ] **Step 5: Commit** `feat: screen overlay toolbar, text and stickers`.

### Task 10: Global hotkeys, Settings tab and entry points (app)

**Files:**
- Create: `Sources/InkNote/Overlay/HotKeyCenter.swift`, `Sources/InkNote/Overlay/OverlaySettingsView.swift`, `Sources/InkNote/Overlay/OverlayStatusItem.swift`
- Modify:
  - `Sources/InkNote/App/InkNoteApp.swift`: add a `Settings { SettingsView() }` scene (new, a `TabView` whose only tab is "Vẽ trên màn hình") and create the status item at launch;
  - `Sources/InkNote/Library/LibraryHeader.swift`: add a "Vẽ trên màn hình" `PillButton` (icon `pencil.and.scribble`);
  - `Sources/InkNote/Overlay/ScreenOverlayController.swift`: register the hotkeys and handle conflicts.

**Interfaces:**
- Consumes: `HotKeyBinding`, `HotKeyIssue`, `OverlayPreferences`, `ScreenOverlayController`.
- Produces:
  - `@MainActor final class HotKeyCenter`:
    - `enum Slot: UInt32 { case toggle = 1, hide = 2 }`;
    - `func register(_ b: HotKeyBinding, for slot: Slot) -> Bool` unregisters the old ref first and returns false on a non-`noErr` `OSStatus`;
    - `func unregisterAll()`, `var onPress: ((Slot) -> Void)?`;
    - one `InstallEventHandler` on `GetApplicationEventTarget()` for `kEventHotKeyPressed`, with signature `'INKN'`.
  - The controller maps `.toggle` → `handle(.toggle)` and `.hide` → `toggleHidden()`. If registration fails at launch, it shows a one-time Vietnamese notice in the status-item menu: "Không đăng ký được phím tắt ⌃⌥D — có thể ứng dụng khác đang dùng. Đổi trong Cài đặt → Vẽ trên màn hình.".
  - `ShortcutRecorder: View`. Click → "Nhấn tổ hợp phím…", which captures the next keyDown with `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` (Esc cancels). Then `HotKeyBinding.validate`, then `HotKeyCenter.register`. On failure it keeps the old binding and shows "Phím tắt này đang được dùng. Hãy chọn tổ hợp khác.". "Mặc định" restores the defaults.
  - `OverlaySettingsView`: two recorders ("Bật/chuyển chế độ vẽ", "Ẩn/hiện nét vẽ") and a short explanation of ⌥ and Esc.
  - `OverlayStatusItem`:
    - an `NSStatusItem` with symbol `pencil.and.scribble`. Its menu has "Vẽ trên màn hình" (on/off checkmark), "Chế độ: Vẽ / Dùng máy", "Ẩn nét vẽ" (checkmark, shows the hide shortcut), "Xoá hết nét vẽ" (`clearAllConnected`), "Chụp vào sổ tay…" (Task 11) and "Cài đặt…";
    - "Cài đặt…" opens Settings: `NSApp.sendAction(Selector(("showSettingsWindow:")), …)` and activate.
  - The main-menu and library buttons call `ScreenOverlayController.shared.toggle()`.

- [ ] **Step 1:** Implement `HotKeyCenter` and wire it into the controller (skipped under the debug driver).
- [ ] **Step 2:** Add the Settings scene, the recorder, the status item and the library button.
- [ ] **Step 3: Verify:**
  - `swift build` and the full suite are green;
  - add a driver stage `hotkeys`. It registers a throwaway pair (⌃⌥⇧F11 / ⌃⌥⇧F12, so it never collides with the user's running InkNote and its ⌃⌥D/⌃⌥H), logs both `register` results (expected true), invokes `onPress(.toggle)` → logs the mode (expected draw), then calls `unregisterAll()`;
  - run the existing `SnapshotDriver` and check `library.png` shows the new button without clipping at 1280 pt.
  - Manual (reported for the user): ⌃⌥D from another app turns the layer on; rebinding to a taken combination shows the message.
- [ ] **Step 4: Commit** `feat: overlay hotkeys, settings tab and entry points`.

### Task 11: Bảng tạm, "Chụp vào sổ tay", final checks

**Files:**
- Create: `Sources/InkNote/Overlay/ScreenCapture.swift`, `Sources/InkNote/Overlay/CaptureSheet.swift`
- Modify:
  - `Sources/InkNoteCore/Storage/LibraryStore.swift`: `appendImagePage`;
  - `Sources/InkNoteCore/Editor/NotebookEditor.swift`: `appendImagePage`;
  - `Sources/InkNoteCore/Import/DocumentImporter.swift`: extract `imagePageSize(pixel:)` from `imagePage`;
  - `Sources/InkNote/Overlay/OverlayCanvasView.swift`, `OverlayToolbarView.swift` and `OverlayStatusItem.swift`;
  - `Sources/InkNote/App/OverlayDebugDriver.swift`.
- Test: `Tests/InkNoteCoreTests/CaptureToNotebookTests.swift`

**Interfaces:**
- Consumes: `OverlayCapture`, `OverlayEditor.setScratch`, `OverlayModeState` `.showScratch`/`.hideScratch`, `OverlayPreferences.screenNotesNotebookID`.
- Produces:
  - `DocumentImporter.imagePageSize(pixel: CGSize) -> CGSize`: the existing 842/595 rule.
  - `public enum CaptureDestination: Equatable, Sendable { case notebook(UUID), screenNotes(existing: UUID?) }` and `LibraryStore.screenNotesTitle = "Sổ ghi chú màn hình"`.
  - `LibraryStore.appendImagePage(png: Data, pixelSize: CGSize, to dest: CaptureDestination) async throws -> UUID`. It returns the notebook used, and does the disk work in `Task.detached`.
    - For `.notebook`: read it, add the asset, append `Page(size: imagePageSize, background: .image(asset:))`, bump `modified` and write it.
    - For `.screenNotes` with a nil or missing id: create a notebook titled `screenNotesTitle` whose only page is the image.
    - A whiteboard target throws `CaptureError.notANotebook`.
    - It ends with `reload()`.
  - `LibraryStore.captureTargets: [NotebookMeta]`: kind `.notebook`, most recent first.
  - `NotebookEditor.appendImagePage(png: Data, pixelSize: CGSize) throws`: `assets.add(data:ext: "png")`, then `mutatePages` to append (undoable), then `goToPage`. The app uses it when `state.editor?.notebook.id` is the target, so an open editor never gets overwritten on disk.
  - `enum ScreenCapture`:
    - `static func hasPermission() -> Bool` (`CGPreflightScreenCaptureAccess`) and `static func requestPermission() -> Bool` (`CGRequestScreenCaptureAccess`, first use only);
    - `static func capture(_ screen: NSScreen) async throws -> CGImage`. It finds the `SCDisplay` by display ID and builds `SCContentFilter(display:excludingApplications: [own app from SCShareableContent], exceptingWindows: [])`. `SCStreamConfiguration` gets width and height = frame × `backingScaleFactor`, `showsCursor = false`. Then `SCScreenshotManager.captureImage`.
  - Capture flow (controller):
    - the screen is `displayUnderMouse()` at the moment of the press;
    - with permission: `composite(screenshot:, screenSize:, scale:, items: hidden ? [] : screen items, scratch: shown ? (bg, scratch items) : nil)`;
    - denied: `CaptureSheet` shows the explanation "InkNote cần quyền Ghi màn hình để chụp màn hình cùng nét vẽ.", "Mở Cài đặt hệ thống" (`x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`) and "Chỉ lưu nét vẽ" (`screenshot: nil`).
  - `CaptureSheet` (SwiftUI in a non-activating panel at the toolbar level, centred on the captured screen):
    - a preview;
    - "Thêm vào sổ tay…": a menu of `captureTargets` plus "Sổ ghi chú màn hình", which stores the returned id in `preferences.screenNotesNotebookID`;
    - "Lưu ảnh…" (`NSSavePanel`, `.png`) and "Chép" (`NSPasteboard` PNG);
    - Vietnamese confirmations ("Đã thêm vào “<tên sổ>”").
  - Bảng tạm: a toolbar `IconMenu` with "Nền trắng", "Nền đen", "Nền ô vuông" and "Ẩn bảng tạm". Showing it sends `.showScratch` and calls `editor.setScratch(true, background:, display:)`. `OverlayCanvasView` then draws `drawScratchBackground`, opaque, plus the scratch items instead of the screen layer. Leaving Vẽ mode hides it, and its items are kept.

- [ ] **Step 1: Write the failing tests** `CaptureToNotebookTests` (temp `LibraryStore(root:, moveToTrash: false)`):
  - `testAppendToClosedNotebookAddsImagePage`: page count +1; the last page's background is `.image(asset)`, the asset file exists, size is 842 wide for a 2000×1200 PNG (`Fixtures.png`), and `modified` increased.
  - `testScreenNotesCreatedOnceThenReused`: nil → creates one notebook with one page. Passing the returned id → the same notebook with 2 pages.
  - `testStaleScreenNotesIDCreatesNew`, `testWhiteboardTargetThrows`.
  - `testCaptureTargetsExcludeWhiteboards`.
  - `testEditorAppendImagePageIsUndoable` (`NotebookEditor` on a temp library).
- [ ] **Step 2: Run** `swift test --filter CaptureToNotebookTests > $S/logs/t11.log 2>&1`. Expected: FAIL. Implement, then expect PASS and a green full suite.
- [ ] **Step 3: Implement** Bảng tạm, `ScreenCapture`, `CaptureSheet` and the menu and toolbar entries.
- [ ] **Step 4: Verify with the driver:**
  - stage `scratch`: show grid, draw, hide, show again (the items are still there), switch to use (the board is hidden) → snapshots and logs;
  - stage `capture`: run the "Chỉ lưu nét vẽ" path only (no permission prompt in automation). Save the PNG to `$S/shots/capture.png`, add it to a notebook created in the temp library, then log that notebook's page count and the image pixel size (= the main screen's frame × scale). Never pass `.screenNotes` against anything but the temp library.
- [ ] **Step 5: Manual checklist** for the user on a `build_app.sh` build launched as `INKNOTE_LIBRARY_ROOT=<temp> build/InkNote.app/Contents/MacOS/InkNote`. The implementer reports these items as pending:
  1. In Dùng máy, clicks, scrolls and typing reach Safari, Preview and a video player. The pill toolbar stays clickable.
  2. Holding ⌥ then dragging draws; releasing ⌥ returns at once.
  3. After leaving Vẽ, typing goes to the app underneath. If it doesn't, change the controller to `orderOut` + `orderFrontRegardless` the panel instead of `resignKey`, and re-check.
  4. Over full-screen Safari and on another Space, the layer and toolbar are present.
  5. The first "Chụp vào sổ tay" shows the macOS Screen Recording prompt **above** the layer and it is clickable. If not, lower `OverlayPanel` to `.floating` and the toolbar to `.floating + 1`, and accept not covering the menu bar.
  6. Deny the permission → guidance plus "Chỉ lưu nét vẽ" works and nothing crashes. With ad-hoc signing, macOS may ask again after each rebuild; that is expected in development.
  7. Activity Monitor: under 1% CPU in idle Dùng máy, and 0% with the layer off.
  8. With 300 objects on each of 2 displays, drawing at 120 Hz has no visible lag.
  9. Unplug a display, draw on the other, quit, replug, relaunch → both screens' drawings are back.
  10. Pen pressure works with a tablet.
- [ ] **Step 6: Commit** `feat: overlay scratch board and capture to notebook`.
