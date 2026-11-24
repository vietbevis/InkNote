# InkNote Performance, Infinite Whiteboard & UI Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make InkNote smooth with heavy PDF/Word notebooks, add an infinite whiteboard, and replace the default SwiftUI look with a polished design system — all covered by XCTest.

**Architecture:** Pure logic lives in the `InkNoteCore` library (tested); AppKit/SwiftUI lives in the `InkNote` executable. Heavy work (PDF rasterising, tiles, thumbnails, import/export) runs on background queues with byte-limited `NSCache`s; views only blit cached bitmaps (placeholder → crisp). Notebook pages are virtualised; the whiteboard is a viewport-sized view with a `Camera` and a level-of-detail tile cache.

**Tech Stack:** Swift 6.2 toolchain in Swift 5 mode (`swift-tools-version:5.9`), AppKit, SwiftUI, CoreGraphics, ImageIO, XCTest, SwiftPM.

**Spec:** `docs/PLAN.md` (audit P1–P11, target architecture, UI direction §5) + `docs/OSS_NOTES.md` (techniques from Rnote / Xournal++ / tldraw).

**Prerequisite (in progress, not part of this plan):** Task A+B (`scratchpad/taskAB.md`) — splits `InkNoteCore`, adds `NotebookKind`, binary stroke encoding, `PageDiff` undo, `SpatialGrid`, thread-safe `AssetStore`, async import/export, `PageCanvasHost`. Its report (`scratchpad/reportAB.md`) is the source of truth for the "Consumes" names below; reconcile before starting Task 1.

**Carried over from the A+B review (`scratchpad/reviewAB.md`, deferred minors):**
- M8: SpatialGrid is rebuilt on every erase sample. Fix this in Task 2: during an erase gesture, update the grid incrementally or rebuild once per gesture end.
- M7: the main thread can block on the per-PDF lock. Fix this in Task 3: the main thread must never call `withPDF`; only render queues may.
- M6: export draws images downsampled. Fix this in Task 4: export draws images at full resolution (maxPixel = nil).
- M4: menu items stay enabled while busy. Fix this in Task 10: disable import/export and page commands while `busyMessage != nil`.
- `SpatialGrid` is now a `Sendable` struct with a non-mutating `query`, which Task 6 consumes as a value snapshot. `NotebookEditor.close()` exists and must be used when an editor goes away.

## Global Constraints

- Deployment floor macOS 14 (`platforms: [.macOS(.v14)]`); newer APIs behind `if #available`.
- `swift-tools-version:5.9`; no third-party dependencies.
- All user-facing strings in Vietnamese.
- Notebook data stays in `~/Library/Application Support/InkNote/Notebooks/<uuid>/` and files written by the original version must still open.
- No rendering or file I/O inside SwiftUI `body` or `NSView.draw(_:)` beyond blitting cached images and drawing vector ink for the visible rect.
- Tests: XCTest in `Tests/InkNoteCoreTests`; run with `swift test`; build/test output redirected to `scratchpad/logs/*.log`, read only result lines.
- Never create or delete notebooks in the user's real library from tests (use `LibraryStore(root: tempDir)`).
- Commit after every task on branch `main` (git initialised with the original source as commit `e9648b1`).

## Review Focus

1. **Old notebooks after the upgrade** — a library folder written by the original app (`pts` float arrays, no `kind`, no camera) must open, edit, save and reopen with identical strokes. → test in Task 8.
2. **Broken/locked documents** — a password-protected or corrupt PDF/DOCX import shows an error and leaves no orphan asset file or half-created notebook folder. → test in Task 4.
3. **View recycling during interaction** — scrolling a page away while its text box is being edited or a stroke is in progress must not lose the text/stroke. → test in Task 3.
4. **Whiteboard extremes** — drawing at world coordinates around ±1,000,000 and at zoom 0.05 / 8 keeps tile keys valid and `viewToWorld(worldToView(p)) ≈ p` within 0.01 pt. → test in Task 5.
5. **Undo off-screen** — undoing an edit on a page/tile region that is not currently visible updates the model and the region is correct when scrolled back (no stale tile/bitmap). → tests in Task 3 and Task 6.

---

## File Structure

```
Sources/InkNoteCore/
  Rendering/PDFRenderService.swift      (Task 1) async, bucketed, cached PDF rasteriser
  Geometry/LiveStrokeBuilder.swift      (Task 2) O(1)-per-point live stroke geometry
  Geometry/PageLayout.swift             (Task 3) page frames + visible-range math for virtualisation
  Rendering/ThumbnailService.swift      (Task 4) async page thumbnails
  Geometry/Camera.swift                 (Task 5) infinite-canvas camera
  Geometry/TileMath.swift               (Task 5) tile keys / levels
  Rendering/BoardTileStore.swift        (Task 6) tile render queue + cache + staleness
  Editor/CanvasInteraction.swift        (Task 7) tool interaction shared by page & board views
Sources/InkNote/
  Canvas/NotebookCanvas.swift           (Task 3) virtualised container
  Canvas/PageCanvasView.swift           (Tasks 2,3,7) uses LiveStrokeBuilder, PDFRenderService, CanvasInteraction
  Whiteboard/WhiteboardView.swift       (Task 7) viewport view, camera input, tile blitting
  Theme/Theme.swift, Theme/Components.swift          (Task 8)
  Library/*.swift                       (Task 9) redesigned library
  Editor/*.swift                        (Task 10) redesigned editor chrome
Tests/InkNoteCoreTests/                 one test file per Core unit above
```

---

### Task 1: PDFRenderService

**Files:**
- Create: `Sources/InkNoteCore/Rendering/PDFRenderService.swift`
- Test: `Tests/InkNoteCoreTests/PDFRenderServiceTests.swift`

**Interfaces:**
- Consumes: `AssetStore.withPDF<T>(_ name: String, _ body: (CGPDFDocument) -> T) -> T?`, `PDFUtil.bitmap(_:size:scale:)`, `TextPaginator.pdfData(from:pageSize:)` (test fixture).
- Produces:
  - `public struct PDFPageKey: Hashable { folder: URL; asset: String; index: Int }`
  - `public final class PDFRenderService: @unchecked Sendable` with `init(cacheBytes: Int = 384 << 20, maxPixels: Int = 16_000_000)`, `static let shared`
  - `static func bucket(forDensity d: CGFloat, pageSize: CGSize, maxPixels: Int) -> CGFloat` — smallest of {0.25,0.5,1,2,4,8} ≥ d, reduced until w·h·b² ≤ maxPixels
  - `func bestAvailable(_ key: PDFPageKey) -> (image: CGImage, scale: CGFloat)?` (exact → higher → lower → preview)
  - `func request(_ key: PDFPageKey, pageSize: CGSize, assets: AssetStore, density: CGFloat, priority: RenderPriority, completion: @escaping @MainActor (CGImage, CGFloat) -> Void)`
  - `func cancel(_ key: PDFPageKey)`; `public enum RenderPriority { case visible, prefetch, thumbnail }`
  - `var renderCount: Int` (test hook, atomic)
  - `static func shouldRerender(displayed: CGFloat, needed: CGFloat) -> Bool` — true when needed > displayed·1.25 or needed < displayed·0.5

- [ ] **Step 1: Write failing tests**
```swift
func testBucketChoosesSmallestPowerOfTwoAboveDensity() {
    XCTAssertEqual(PDFRenderService.bucket(forDensity: 1.3, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 2)
    XCTAssertEqual(PDFRenderService.bucket(forDensity: 20, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 4) // 8 would exceed 16 MP
}
func testRenderProducesExpectedPixelSizeAndCaches() async  // 3-page fixture PDF, density 1 → image.width == 595; second request → renderCount unchanged
func testConcurrentRequestsForSameKeyRenderOnce() async    // 8 parallel requests → renderCount == 1
func testShouldRerenderHysteresis() { XCTAssertFalse(PDFRenderService.shouldRerender(displayed: 2, needed: 2.4)); XCTAssertTrue(PDFRenderService.shouldRerender(displayed: 2, needed: 2.6)) }
```
- [ ] **Step 2: Run `swift test --filter PDFRenderServiceTests` → FAIL (type not found)**
- [ ] **Step 3: Implement** — `OperationQueue` (maxConcurrent 3, QoS by priority), in-flight dictionary for dedupe, `NSCache<KeyBox, ImageBox>` cost = bytesPerRow·height, separate preview cache (bucket 0.25).
- [ ] **Step 4: Run `swift test --filter PDFRenderServiceTests` → PASS**
- [ ] **Step 5: Commit** `git commit -m "feat(core): async bucketed PDF render service"`

### Task 2: LiveStrokeBuilder + culled drawing in PageCanvasView

**Files:**
- Create: `Sources/InkNoteCore/Geometry/LiveStrokeBuilder.swift`
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift` (live ink, draw culling, image maxPixel)
- Test: `Tests/InkNoteCoreTests/LiveStrokeBuilderTests.swift`

**Interfaces:**
- Consumes: `StrokeGeometry`, `StrokeGeometry.pressureFactor`, `RenderOptions.visibleStrokeIndices`, `editor.strokeIndices(on:in:)`.
- Produces: `public final class LiveStrokeBuilder { init(kind: StrokeKind, width: CGFloat); func append(_ p: InkPoint) -> CGRect /* dirty rect of the new segment incl. width pad */; var points: [InkPoint]; var geometry: StrokeGeometry; var bounds: CGRect }`

- [ ] **Step 1: Write failing tests** — `testBoundsContainAllPoints` (random 500 points, every point inside `bounds`), `testDirtyRectCoversNewSegment`, `testHighlighterIsSinglePath` (`geometry.buckets.count == 1`), `testAppendIsLinear` (`measure` appending 20_000 points).
- [ ] **Step 2: Run `swift test --filter LiveStrokeBuilderTests` → FAIL**
- [ ] **Step 3: Implement** — pen: per-width-bucket `CGMutablePath`, key `Int((w*8).rounded())` as in `StrokeGeometry.make`; no Catmull-Rom while live (smoothing stays in `finishInk`). In `PageCanvasView`: use builder, `setNeedsDisplay(dirty)`; after commit invalidate `stroke.bounds` only; `draw` passes `visibleStrokeIndices = editor.strokeIndices(on: pageID, in: dirtyRect)`; image elements request `maxPixel = max(frame.w, frame.h) · magnification · backingScale`.
- [ ] **Step 4: `swift test` → PASS; `swift build` → no new warnings**
- [ ] **Step 5: Commit** `git commit -m "perf: incremental live strokes and culled page drawing"`

### Task 3: Virtualised notebook canvas with placeholder → crisp PDF backgrounds

**Files:**
- Create: `Sources/InkNoteCore/Geometry/PageLayout.swift`
- Modify: `Sources/InkNote/Canvas/NotebookCanvas.swift`, `Sources/InkNote/Canvas/PageCanvasView.swift`
- Test: `Tests/InkNoteCoreTests/PageLayoutTests.swift`, `Tests/InkNoteCoreTests/EditorOffscreenTests.swift`

**Interfaces:**
- Consumes: Task 1 `PDFRenderService` (`bestAvailable`, `request`, `cancel`, `shouldRerender`), `PageCanvasHost`, `editor.register/unregister(pageID:)`.
- Produces:
  - `public struct PageLayout { init(sizes: [CGSize], margin: CGFloat = 40, gap: CGFloat = 24); let frames: [CGRect]; let documentSize: CGSize; func pageIndex(atY y: CGFloat) -> Int /* binary search */; func indices(intersecting rect: CGRect) -> Range<Int>; func viewsToKeep(visible: Range<Int>, busy: Set<Int>) -> Set<Int> }`
  - `PageCanvasView.prepareForReuse(pageID: UUID)`; `PageCanvasView.isBusy: Bool` (text editing or drag in progress)
  - `public func revision(of pageID: UUID) -> Int` on `NotebookEditor`

- [ ] **Step 1: Write failing tests**
```swift
func testIndicesIntersectingReturnsOnlyVisiblePages() { let l = PageLayout(sizes: Array(repeating: CGSize(width: 595, height: 842), count: 500)); XCTAssertEqual(l.indices(intersecting: CGRect(x: 0, y: 40, width: 800, height: 900)), 0..<2) }
func testPageIndexAtYBinarySearchMatchesLinearScan()   // 500 mixed sizes, 1_000 random y
func testLayoutOf500PagesIsFast()                      // measure < 5 ms
func testUndoOnOffscreenPageUpdatesModelAndRevision()   // Review Focus 5: no host registered for page 400; addStroke → undo → strokes == [] and revision increased
func testRecyclingBusyPageIsRefused()                   // Review Focus 3: model-level: CanvasCoordinator policy `PageLayout`-driven keep-set always includes busy page ids (pure helper `func viewsToKeep(visible: Range<Int>, busy: Set<Int>) -> Set<Int>` on PageLayout)
```
- [ ] **Step 2: Run `swift test --filter "PageLayoutTests|EditorOffscreenTests"` → FAIL**
- [ ] **Step 3: Implement** `PageLayout` + `viewsToKeep`; `CanvasCoordinator` keeps views only for `indices(intersecting: visibleRect expanded by one viewport height)` ∪ busy, reuse pool max 6, scroll handling coalesced to once per runloop; `PageCanvasView.draw` blits `bestAvailable` stretched, requests better bucket only when `shouldRerender` and ≥250 ms after the last magnification change; never calls a synchronous PDF render.
- [ ] **Step 4: `swift test` → PASS; launch built binary 3 s, no crash**
- [ ] **Step 5: Commit** `git commit -m "perf: virtualised page views with progressive PDF backgrounds"`

### Task 4: Async thumbnails, library thumbnails, import/export busy overlay

**Files:**
- Create: `Sources/InkNoteCore/Rendering/ThumbnailService.swift`, `Sources/InkNote/Views/BusyOverlay.swift`
- Modify: `Sources/InkNote/Views/EditorView.swift` (`PageThumb`), `Sources/InkNote/Views/LibraryView.swift` (`NotebookCard`, import)
- Test: `Tests/InkNoteCoreTests/ThumbnailServiceTests.swift`, `Tests/InkNoteCoreTests/ImportFailureTests.swift`

**Interfaces:**
- Consumes: `PageRenderer.renderImage`, `PDFRenderService.bestAvailable`, `editor.revision(of:)`, `editor.busyMessage`, async import APIs from A+B.
- Produces: `public final class ThumbnailService: @unchecked Sendable { static let shared; func thumbnail(for page: Page, revision: Int, assets: AssetStore, width: CGFloat) async -> CGImage? }`

- [ ] **Step 1: Write failing tests** — `testThumbnailWidthMatches` (width 128 → image.width == 256), `testSameRevisionIsCached` (second call returns identical object), `testNewRevisionRerenders`; Review Focus 2: `testLockedPDFImportLeavesNoOrphans` (encrypted fixture via `CGContext(consumer:mediaBox:auxiliaryInfo: [kCGPDFContextUserPassword: "x"])` → `createNotebook(fromDocument:)` throws `ImportError.locked`, library root contains no new folder) and `testCorruptDocxLeavesNoOrphanAsset` (random bytes `.docx` inserted into an open notebook → throws, `assets/` file count unchanged).
- [ ] **Step 2: Run filters → FAIL**
- [ ] **Step 3: Implement** — service renders off-main, NSCache keyed `"\(id)-\(rev)-\(width)"`; `PageThumb` uses `.task(id:)` with placeholder rect; `NotebookCard` loads `thumb.png` in `.task`; importers clean up asset files on failure; `BusyOverlay(message:)` shown when `busyMessage != nil`.
- [ ] **Step 4: `swift test` → PASS**
- [ ] **Step 5: Commit** `git commit -m "perf: async thumbnails and non-blocking import/export"`

### Task 5: Camera + TileMath

**Files:**
- Create: `Sources/InkNoteCore/Geometry/Camera.swift`, `Sources/InkNoteCore/Geometry/TileMath.swift`
- Modify: `Sources/InkNoteCore/Models/Models.swift` (`Notebook.boardCamera: Camera?`, decodeIfPresent)
- Test: `Tests/InkNoteCoreTests/CameraTests.swift`, `Tests/InkNoteCoreTests/TileMathTests.swift`

**Interfaces:**
- Produces:
  - `public struct Camera: Codable, Equatable { var offset: CGPoint; var zoom: CGFloat /* clamped 0.05...8 */; func viewToWorld(_ p: CGPoint) -> CGPoint; func worldToView(_ p: CGPoint) -> CGPoint; func visibleWorldRect(viewSize: CGSize) -> CGRect; mutating func zoom(by f: CGFloat, anchor viewPoint: CGPoint); mutating func pan(byViewDelta d: CGSize); mutating func fit(_ world: CGRect, viewSize: CGSize, padding: CGFloat = 48); var transform: CGAffineTransform }`
  - `public struct TileKey: Hashable { let level: Int; let tx: Int; let ty: Int }`
  - `public enum TileMath { static let tilePixels = 512; static func level(forZoom z: CGFloat, backingScale: CGFloat) -> Int /* ceil(log2(z·backing/2)), clamp -6...3 */; static func tileWorldSize(level: Int) -> CGFloat /* 256 / 2^level */; static func tiles(covering r: CGRect, level: Int) -> [TileKey]; static func worldRect(of k: TileKey) -> CGRect }`

- [ ] **Step 1: Write failing tests** — round-trip transforms; `testZoomKeepsAnchorFixed` (anchor world point unchanged within 1e-6 after zoom by 1.7); `testZoomClamped`; `testFitCentersContent`; `testTilesCoverRectExactly` (union ⊇ rect, every tile intersects, no duplicates); `testLevelMonotonic`; Review Focus 4: `testExtremeCoordinates` (offset ±1_000_000, zoom 0.05 and 8: round-trip error < 0.01, `tiles(covering:)` count ≤ 64 for a 1920×1080 viewport).
- [ ] **Step 2: Run filters → FAIL**
- [ ] **Step 3: Implement** (pure value types; `Int(floor(x / size))` for tile indices).
- [ ] **Step 4: Run → PASS**
- [ ] **Step 5: Commit** `git commit -m "feat(core): camera and tile math for infinite board"`

### Task 6: BoardTileStore (background tile rendering, staleness, LOD placeholders)

**Files:**
- Create: `Sources/InkNoteCore/Rendering/BoardTileStore.swift`
- Modify: `Sources/InkNoteCore/Rendering/PageRenderer.swift` (LOD: skip strokes < 0.75 px on screen when `RenderOptions.minStrokeScreenSize` set)
- Test: `Tests/InkNoteCoreTests/BoardTileStoreTests.swift`

**Interfaces:**
- Consumes: Task 5 `TileKey/TileMath`, `PageRenderer.drawPage` with `clipToPage: false`, `SpatialGrid` (value snapshot), `AssetStore`.
- Produces: `public final class BoardTileStore: @unchecked Sendable { init(cacheBytes: Int = 320 << 20); func tile(_ k: TileKey) -> (image: CGImage, stale: Bool)?; func placeholder(for k: TileKey) -> (image: CGImage, sourceRect: CGRect)? /* coarser then finer level */; func request(_ keys: [TileKey], snapshot: BoardSnapshot, completion: @escaping @MainActor (TileKey) -> Void); func invalidate(worldRect: CGRect) /* marks stale at all levels */; func retainOnly(_ keys: Set<TileKey>); var renderCount: Int }` and `public struct BoardSnapshot { let page: Page; let index: SpatialGrid; let assets: AssetStore; let version: Int }`

- [ ] **Step 1: Write failing tests** — `testRenderedTileIs512px`; `testInvalidateMarksStaleButKeepsImage` (Review Focus 5: after `invalidate`, `tile(k)?.stale == true` and image non-nil); `testPlaceholderUsesCoarserLevel`; `testRetainOnlyEvicts`; perf `testRenderTileWith50kStrokes` (measure; one tile at zoom 1 < 30 ms avg).
- [ ] **Step 2: Run → FAIL**
- [ ] **Step 3: Implement** — `OperationQueue` maxConcurrent 3, cancel ops not in latest request set, NSCache cost = bytes, version stamp per tile.
- [ ] **Step 4: Run → PASS**
- [ ] **Step 5: Commit** `git commit -m "feat(core): background tile store for infinite board"`

### Task 7: Shared CanvasInteraction + WhiteboardView + integration

**Files:**
- Create: `Sources/InkNoteCore/Editor/CanvasInteraction.swift`, `Sources/InkNote/Whiteboard/WhiteboardView.swift`, `Sources/InkNote/Whiteboard/WhiteboardCanvas.swift` (NSViewRepresentable)
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift` (delegate tool logic), `Sources/InkNote/Views/EditorView.swift`, `Sources/InkNote/Views/LibraryView.swift`, `Sources/InkNote/App/InkNoteApp.swift` (⌥⌘N, disable page menu for boards)
- Test: `Tests/InkNoteCoreTests/CanvasInteractionTests.swift`

**Interfaces:**
- Consumes: Tasks 2, 5, 6; `LibraryStore.createWhiteboard`, `Notebook.isWhiteboard`, `PageRenderer.contentBounds(of:)`.
- Produces: `@MainActor public final class CanvasInteraction { init(editor: NotebookEditor, pageID: UUID); func down(at world: CGPoint, pressure: CGFloat, modifiers: NSEvent.ModifierFlags, clickCount: Int) -> CGRect?; func dragged(to: CGPoint, pressure: CGFloat) -> CGRect?; func up(at: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGRect?; var live: LiveStrokeBuilder?; var lassoPath: [CGPoint]; var moveOffset: CGSize; var isBusy: Bool }` (returned rects = world rects to redraw).

- [ ] **Step 1: Write failing tests** — with a whiteboard editor: `testPenDragAddsOneStroke` (down/dragged×20/up → 1 stroke, 1 undo step); `testEraserGestureIsOneUndoStep`; `testLassoSelectsAndMoves` (lasso around stroke → selection; drag inside → translateSelection applied); `testNegativeWorldCoordinatesWork` (stroke at (-5000,-5000) stored unchanged).
- [ ] **Step 2: Run → FAIL**
- [ ] **Step 3: Implement** `CanvasInteraction` by moving the tool state machine out of `PageCanvasView` (both views map event points to page/world coords then call it). `WhiteboardView`: viewport-sized, `isFlipped`; draw = paper fill → pattern (LOD: double spacing until ≥ 8 px) → tiles via `camera.transform` (stale/placeholder allowed) → vector overlay of strokes changed since their tiles' version → live stroke → selection/lasso/eraser. Input: precise scroll = pan, wheel or ⌘-scroll = zoom at cursor, `magnify` = zoom at cursor; level switch + tile requests debounced 250 ms; Space/hand drag pans; shortcuts as pages; paste at viewport centre; camera saved via `scheduleSave`. EditorView shows `WhiteboardCanvas` when `isWhiteboard`. Library: "Bảng trắng mới" + ⌥⌘N. Board export: PNG/PDF of `contentBounds`.
- [ ] **Step 4: `swift test` → PASS; build app, launch 3 s, no crash**
- [ ] **Step 5: Commit** `git commit -m "feat: infinite whiteboard"`

### Task 8: Design system (Theme + components) + legacy-library check

**Files:**
- Create: `Sources/InkNote/Theme/Theme.swift`, `Sources/InkNote/Theme/Components.swift`
- Test: `Tests/InkNoteCoreTests/LegacyLibraryTests.swift`

**Interfaces:**
- Produces: `enum Theme { static let accent, accentSoft, canvasBackground, surface, surfaceElevated, hairline, textPrimary, textSecondary, danger: Color; enum Space { static let xs: CGFloat = 4, s = 8, m = 12, l = 16, xl = 24, xxl = 32 }; enum Radius { static let sm: CGFloat = 8, md = 12, lg = 16 } }` (colors dynamic light/dark: canvasBackground `#EEECE7`/`#1B1B1F`, surface white/`#26262B`, accent `#4F46E5`/`#818CF8`); components `FloatingPanel`, `IconButton(symbol:selected:help:action:)`, `PillButton`, `ColorSwatch(color:selected:)`, `WidthDot`, `SearchField(text:)`, `SegmentedPills<T>`.

- [ ] **Step 1: Write failing test** (Review Focus 1) `testOriginalFormatNotebookRoundTrips`: write a `notebook.json` by hand in the original format (`"pts": [Float]`, no `kind`) + `meta.json` into a temp `LibraryStore` root → `reload()` lists it → open `NotebookEditor`, add a stroke, `saveNow(sync: true)` → reopen → original stroke points equal (±1e-4) and new stroke present.
- [ ] **Step 2: Run → expect PASS if A+B is correct; if FAIL, fix the decoder before continuing**
- [ ] **Step 3: Implement Theme + components** (invoke `swiftui-expert-skill`); Reduce Motion respected; `.tint(Theme.accent)` at app root.
- [ ] **Step 4: `swift build` + `swift test` → PASS**
- [ ] **Step 5: Commit** `git commit -m "feat(ui): design system"`

### Task 9: Library redesign

**Files:**
- Create: `Sources/InkNote/Library/LibrarySidebar.swift`, `LibraryGrid.swift`, `NotebookCard.swift`, `NewNotebookSheet.swift`; Modify/trim `Sources/InkNote/Views/LibraryView.swift`, `Sources/InkNote/App/InkNoteApp.swift` (`.windowStyle(.hiddenTitleBar)`)

**Interfaces:**
- Consumes: Task 8 components; `LibraryStore.notebooks` (`NotebookMeta.kind`).
- Produces: `enum LibrarySection { case all, notebooks, whiteboards, recent }`, `func filter(_ metas: [NotebookMeta], section:, query:, sort:) -> [NotebookMeta]` (pure, in Core `Storage/LibraryFilter.swift`, tested).

- [ ] **Step 1: Write failing test** `LibraryFilterTests`: section filtering, recent = modified within 7 days, Vietnamese diacritic-insensitive search ("giai tich" matches "Giải tích"), sort by title uses localized compare.
- [ ] **Step 2: Run → FAIL**
- [ ] **Step 3: Implement** filter + views per `docs/PLAN.md` §5 / `scratchpad/taskE.md` "Library" (sidebar 220 pt with counts, header + SearchField + sort menu + accent "Mới" menu, cards with hover lift, whiteboard badge, empty states, restyled sheet, window drag area for macOS 14).
- [ ] **Step 4: `swift test` → PASS; `./build_app.sh` → screenshot `build/InkNote.app` into `scratchpad/shots/library-*.png` (light + dark via `defaults`-free approach: `NSApp.appearance` debug env var `INKNOTE_APPEARANCE=dark`), review and fix visual issues**
- [ ] **Step 5: Commit** `git commit -m "feat(ui): redesigned library"`

### Task 10: Editor chrome redesign

**Files:**
- Create: `Sources/InkNote/Editor/EditorTopBar.swift`, `ToolPalette.swift`, `ToolOptionsBar.swift`, `ZoomPill.swift`, `PagePill.swift`, `ShortcutHelp.swift`, `PageSidebar.swift`; Modify: `Sources/InkNote/Views/EditorView.swift` (compose; delete `StatusBar`), `Sources/InkNote/Canvas/NotebookCanvas.swift` (shadow blur 12 / alpha 0.12 light, 0.4 dark, gap 24, background `Theme.canvasBackground`)

**Interfaces:**
- Consumes: Task 8 components; editor published state; `editor.commands`.

- [ ] **Step 1: Write failing test** `ToolOptionsModelTests` for the one piece of pure logic: `ToolOptionsModel.sections(for tool: Tool, hasSelection: Bool) -> [ToolOptionSection]` (pen → [.colors, .widths, .pressure]; lasso without selection → [.hint]; lasso with selection → [.recolor, .duplicate, .delete]) — in Core `Editor/ToolOptionsModel.swift`.
- [ ] **Step 2: Run → FAIL**
- [ ] **Step 3: Implement** model + views per `scratchpad/taskE.md` "Editor" (top bar 48 pt material, centred floating capsule palette with contextual options, zoom pill bottom-right, page pill bottom-centre, sidebar 180 pt with accent ring, "?" shortcut popover, whiteboard variant without sidebar and with "Vừa nội dung").
- [ ] **Step 4: `swift test` → PASS; `./build_app.sh`; screenshots of notebook + whiteboard editors (light/dark) into `scratchpad/shots/`, review, fix**
- [ ] **Step 5: Commit** `git commit -m "feat(ui): redesigned editor chrome"`

### Task 11: Final verification & docs

**Files:**
- Modify: `README.md` (features: whiteboard, perf notes, tests, new structure), `docs/PLAN.md` (status)

- [ ] **Step 1: Run full suite** `swift test > scratchpad/logs/final-test.log 2>&1` → all pass; `swift build -c release` → 0 warnings in our sources.
- [ ] **Step 2: Whole-branch review** with `superpowers:requesting-code-review` against `e9648b1..HEAD`; fix Critical/Important findings with tests.
- [ ] **Step 3: Update README** (Vietnamese) and commit `git commit -m "docs: update README for whiteboard, performance, tests"`
