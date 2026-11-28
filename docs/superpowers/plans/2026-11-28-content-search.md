# Content Search (⌘F) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** ⌘F in an open notebook searches text boxes and the PDF text layer (ignoring case and Vietnamese diacritics), lists results in the page sidebar, highlights matches on the canvas and jumps between them.

**Architecture:** InkNoteCore gets a pure matcher (`SearchText`), page-space rect mapping (`PDFUtil.notebookRect`, `TextMetrics.rangeRects`), a PDFKit text cache (`PDFTextCache`), a synchronous, cancellable page walker (`ContentSearch`) and a main-actor `SearchSession` owned by `NotebookEditor` (query, results, current match, debounce, live updates). The app adds a field in `EditorTopBar`, a results mode in the sidebar, highlight drawing in `PageCanvasView`, a reveal-rect scroll in `NotebookCanvas`, menu items, and a SNAP scene.

**Tech Stack:** Swift 6 toolchain (SwiftPM, tools 5.9), SwiftUI + AppKit (macOS 14), CoreText, PDFKit (new, imported in InkNoteCore only), Combine, XCTest, the SNAP snapshot driver.

**Spec:** docs/superpowers/specs/2026-11-28-content-search-design.md

## Global Constraints

- UI copy is Vietnamese, exactly as the spec gives it: menu `Tìm…` (⌘F), `Tìm tiếp` (⌘G), `Tìm lùi` (⇧⌘G); header `"\(n) kết quả"`, `Không tìm thấy`, `Hơn 1000 kết quả`; group header `"Trang \(n)"`; counter `"\(i)/\(n)"`.
- Copy the plan adds (not in the spec): field placeholder `Tìm trong sổ`; header while the first pass has found nothing yet `Đang tìm…`; help `Kết quả trước (⇧⌘G)`, `Kết quả tiếp (⌘G)`, `Đóng tìm kiếm (Esc)`.
- Matching: case- and diacritic-insensitive, `đ`/`Đ` → `d`; query trimmed at both ends, inner whitespace literal; no regex/whole-word/case options.
- Searched: text boxes (`ElementContent.text`) and `PageBackground.pdf(asset:index:)` (PDFKit text layer). Not searched: strokes, image pages/elements, PDFs without text. Whiteboards: no search (menu disabled, `begin()` no-op).
- Max 1000 matches (`ContentSearch.maxMatches`); past that the header says `Hơn 1000 kết quả` and the counter total is 1000.
- Query debounce 150 ms; a new query cancels the old run. PDF text is cached per (asset, page index) for the editor's life and dropped on `NotebookEditor.close()`.
- Highlights are drawn by `PageCanvasView` only; never by `PageRenderer`, thumbnails, exports or saved files. Nothing about search is persisted.
- Typing in the field never draws, switches tools or scrolls the canvas. The canvas scrolls only on Enter/⌘G/⇧⌘G/‹ ›/clicking a result.
- Text extraction runs off the main thread; results stream in page by page for a new query.
- Code comments are Vietnamese (match the surrounding files). Commit messages in English, no attribution lines. Work on `main`; do not push.
- Build/test output goes to log files; read back only result lines and failure excerpts. Never run two heavy builds (swift build/test, SNAP) at once.
- Tests never touch `UserDefaults.standard` (`NotebookEditor(id:library:)` uses `PenSettingsStore.shared`, which isolates itself under XCTest; keep it that way).
- Baseline: 621 tests pass. Every task ends with the full suite green.

Commands used below (`<s>` = the session scratchpad directory):
- Filtered tests: `swift test --filter <Name> > <s>/t.log 2>&1; tail -5 <s>/t.log` (and `grep -E "error|failed" <s>/t.log` on failure).
- Full suite: `swift test > <s>/all.log 2>&1; grep -E "Executed .* tests" <s>/all.log | tail -1`.
- Build: `swift build > <s>/b.log 2>&1; tail -3 <s>/b.log`.

## Review Focus

- A PDF asset that is missing, unreadable or password-locked → that page yields no matches, the rest of the notebook is still searched, no crash. Pinned in Task 2 (`testLockedOrMissingPDFHasNoText`) and Task 3 (`testUnreadablePDFPageIsSkipped`).
- Fast typing ("d", "di", "din"… within the debounce, or while a big PDF is still being read) → results of an older query never appear, not even briefly. Pinned in Task 4 (`testStaleRunNeverPublishes`).
- The page holding the current match is deleted (or the notebook shrinks) while the search is open → no crash, current moves to the nearest following match, or the last. Pinned in Task 4 (`testCurrentPageDeletedMovesToFollowing`).
- The tab/notebook closes while a search runs → the run is cancelled, nothing touches the closed editor, the PDF cache is emptied. Pinned in Task 4 (`testCloseEndsSearchAndDropsCache`).
- Whitespace-only queries and overlapping repeats ("   ", "aa" in "aaaa") → whitespace-only is treated as empty (no results mode); repeats are non-overlapping. Pinned in Task 1 (`testWhitespaceQueryIsNil`, `testRangesDoNotOverlap`).

---

### Task 1: Matcher `SearchText` in InkNoteCore

**Files:**
- Create: `Sources/InkNoteCore/Search/SearchText.swift`
- Test: `Tests/InkNoteCoreTests/SearchTextTests.swift`

**Interfaces:**
- Produces:
  - `public struct SearchQuery: Equatable, Sendable { public let text: String; public let folded: String; public init?(_ raw: String) }` — `text` = raw trimmed of `.whitespacesAndNewlines`; nil when that is empty; `folded = FoldedText(text).string`.
  - `public struct FoldedText: Sendable { public let string: String; public init(_ original: String); public func originalRange(of folded: NSRange) -> NSRange }` — internal storage: for each UTF-16 unit of `string`, the UTF-16 `NSRange` of the original `Character` it came from.
  - `public struct SearchSnippet: Equatable, Sendable { public let before: String; public let match: String; public let after: String }`
  - `public enum SearchText`:
    - `public static let snippetLength = 40`, `public static let snippetLead = 16` (in `Character`s)
    - `public static func ranges(of query: SearchQuery, in text: String) -> [NSRange]` — UTF-16 ranges in `text`, ascending, non-overlapping.
    - `public static func snippet(for range: NSRange, in text: String) -> SearchSnippet`

Folding (one rule, applied to text and query alike): walk `original` by `Character`; for each, `String(ch).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)` then replace `"đ"` with `"d"` (`Đ` is lowercased first by the case fold); append the result's UTF-16 units, each mapped to the Character's original range. A folded match `[a, b)` maps back to `origin[a].location ..< NSMaxRange(origin[b-1])`. Search the folded string with `NSString.range(of:options: .literal, range:)` in a loop, restarting after each match.

Snippet: `before` = up to `snippetLead` Characters preceding the match, prefixed with `"…"` if text was cut; `after` = up to `max(0, snippetLength - beforeCount - matchCount)` Characters, suffixed `"…"` if cut; in all three parts runs of whitespace/newlines collapse to one space.

- [ ] **Step 1: Write the failing tests** `SearchTextTests` (helper `q(_ s: String) -> SearchQuery { SearchQuery(s)! }`):
  - `testFoldIgnoresCaseAndDiacritics`: `SearchText.ranges(of: q("dinh luat"), in: "Định Luật Ôm") == [NSRange(location: 0, length: 9)]`
  - `testDStrokeFoldsToD`: `ranges(of: q("dd"), in: "Đđ") == [NSRange(location: 0, length: 2)]`; `ranges(of: q("ĐỊNH"), in: "dinh") == [NSRange(location: 0, length: 4)]`
  - `testCombiningMarksMapBack`: `ranges(of: q("dinh"), in: "Đi\u{0323}nh") == [NSRange(location: 0, length: 5)]`; `ranges(of: q("et"), in: "xe\u{0301}t") == [NSRange(location: 1, length: 3)]`
  - `testEmojiBeforeMatchMapsBack`: `ranges(of: q("dinh"), in: "👍🏽 Định") == [NSRange(location: 5, length: 4)]`
  - `testRangesDoNotOverlap`: `ranges(of: q("aa"), in: "aaaa") == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)]`
  - `testWhitespaceQueryIsNil`: `SearchQuery("   \n") == nil`; `SearchQuery("  dinh ")?.text == "dinh"`
  - `testInnerWhitespaceIsLiteral`: `ranges(of: q("a  b"), in: "a b") == []`; `ranges(of: q("a  b"), in: "a  b") == [NSRange(location: 0, length: 4)]`
  - `testSnippetCutsBothSides`: text `String(repeating: "x", count: 30) + "Định" + String(repeating: "y", count: 30)`, range of "Định" → `before == "…" + String(repeating: "x", count: 16)`, `match == "Định"`, `after == String(repeating: "y", count: 20) + "…"`
  - `testSnippetShortTextAndNewlines`: `snippet(for: NSRange(location: 5, length: 4), in: "Định luật")` → `("Định ", "luật", "")`; `"a\n\nb Định"` with the range of "Định" → `before == "a b "`
- [ ] **Step 2:** Run filtered `SearchTextTests` → fails to compile (types missing).
- [ ] **Step 3:** Implement `SearchText.swift` per the Interfaces and the folding/snippet rules above.
- [ ] **Step 4:** Filtered `SearchTextTests` → all pass; then the full suite → 621 + 9 pass.
- [ ] **Step 5:** Commit `feat(core): fold case and Vietnamese diacritics for content search`.

### Task 2: Page-space rects and the PDF text cache

**Files:**
- Modify: `Sources/InkNoteCore/Rendering/PDFUtil.swift` (add one function next to `draw`, L12-20)
- Modify: `Sources/InkNoteCore/Rendering/TextMetrics.swift` (add `rangeRects` after `inkBounds`, L152-177)
- Create: `Sources/InkNoteCore/Search/PDFTextCache.swift` (first `import PDFKit` in the package)
- Test: `Tests/InkNoteCoreTests/SearchGeometryTests.swift`

**Interfaces:**
- Produces:
  - `PDFUtil.notebookRect(fromPDF rect: CGRect, page: CGPDFPage, size: CGSize) -> CGRect` — exactly the mapping of `PDFUtil.draw`: apply `page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)`, then flip: `y' = size.height - maxY`. Returns notebook-page coordinates (origin top-left).
  - `TextMetrics.rangeRects(_ tc: TextContent, range: NSRange, in frame: CGRect, cache: TextLayoutCache = .shared) -> [CGRect]` — one rect per laid-out line the range touches, from the same `TextLayout` that `TextMetrics.draw` uses (`layout(tc, width: frame.width, cache:)`, or `tallLayout` when `frame.height > TextLayout.pathHeight`), read inside `withFrame`. Per line: `x` from `CTLineGetOffsetForStringIndex` at the clamped range ends, height = ascent + descent, converted with the same `toPage` math as `inkBounds` (`frame.minX + x`, `frame.minY - maxY`). No `boxPadding` offset: the padding is decoration only, `frame` is the text frame. Empty string, empty or out-of-bounds range → `[]` (clamp to the string length, never crash).
  - `public final class PDFTextCache: @unchecked Sendable` (one `NSLock` guards everything; PDFKit objects are only touched under it):
    - `public init(assets: AssetStore)`; `public let assets: AssetStore`
    - `public func text(asset: String, index: Int) -> String?` — opens `PDFDocument(url: assets.url(for: asset))` once per asset (kept until `removeAll`); nil if unopenable, `isLocked`, page missing, or `page.string` empty/nil. Result (including nil) cached per `(asset, index)`.
    - `public func rects(asset: String, index: Int, range: NSRange, pageSize: CGSize) -> [CGRect]` — `page.selection(for: range)?.selectionsByLine()`, each `bounds(for: page)` mapped with `PDFUtil.notebookRect(fromPDF:page: page.pageRef!, size: pageSize)`; drops empty/zero-area rects; `[]` when unresolved.
    - `public func removeAll()`
    - Test hooks (internal): `var extractionCount: Int` (number of `page.string` reads), `var cachedPageCount: Int`.
  - Index convention: `PageBackground.pdf(index:)` is 0-based; PDFKit `document.page(at: index)` is 0-based (CGPDF is 1-based, as in `DocumentImporter.pdfPages`).

Fixtures for the tests: text PDFs from `TextPaginator.pdfData(from: NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 14)]), pageSize: CGSize(width: 595, height: 842))` (margin 56); rotated/offset variants by opening that data (or `Fixtures.pdf(pages: 1)`) as `PDFDocument`, setting `page.rotation = 90` / `page.setBounds(_, for: .cropBox)`, and re-reading `dataRepresentation()` via `CGPDFDocument(CGDataProvider(data:))`. Assets via `AssetStore(notebookFolder: tempDir())` + `try assets.add(data:ext: "pdf")`. Locked PDF as in `ImportFailureTests.lockedPDF(in:)`.

- [ ] **Step 1: Write the failing tests** `SearchGeometryTests` (accuracy 0.5 unless noted):
  - `testNotebookRectUnrotated`: 300×400 page, `size = PDFUtil.displaySize(p)`; `CGRect(x: 0, y: 0, width: 10, height: 10)` → `CGRect(x: 0, y: 390, width: 10, height: 10)`
  - `testNotebookRectOffsetCropBox`: crop box `(50, 50, 200, 300)`, size 200×300: `(50, 50, 10, 10)` → `(0, 290, 10, 10)`; `(240, 340, 10, 10)` → `(190, 0, 10, 10)`
  - `testNotebookRectRotated90`: 300×400 page with `rotation = 90`, size 400×300: PDF bottom-left `(0, 0, 10, 10)` → `(0, 0, 10, 10)`; PDF top-left `(0, 390, 10, 10)` → `(390, 0, 10, 10)`
  - `testRangeRectsSingleLine`: `TextContent(string: "Xin chào Định luật", fontSize: 16, color: .ink)`, frame `(100, 200, 300, 60)`, range of "Định" → 1 rect; `rect.minX > 100`, `rect.maxX < 400`, `rect.minY >= 199`, and `TextMetrics.inkBounds(tc, in: frame)!.insetBy(dx: -1, dy: -1).contains(rect)`
  - `testRangeRectsWrappedRangeGivesOneRectPerLine`: frame width 80, a range spanning a forced wrap (`"aaaa bbbb cccc"` all) → `count >= 2`, rects ordered top to bottom
  - `testRangeRectsEmptyOrOutOfBounds`: empty range → `[]`; `NSRange(location: 500, length: 3)` → `[]`
  - `testPDFTextCacheExtractsOnce`: text PDF "Định luật Ôm" → `text(asset:index: 0)` contains "Định luật"; second call same string; `extractionCount == 1`
  - `testPDFMatchRectOnText`: range of "Định" in the extracted string → 1 rect; `abs(rect.minX - 56) < 6`, `rect.minY > 40`, `rect.maxY < 100`
  - `testPDFMatchRectRotatedPage`: same PDF rotated 90 (size = rotated display size) → rect inside `CGRect(origin: .zero, size: size)`, `rect.minX > size.width / 2`, `rect.minY < size.height / 2`
  - `testLockedOrMissingPDFHasNoText`: locked PDF → `text == nil`, `rects == []`; asset name not on disk → nil; `removeAll()` → `cachedPageCount == 0`
- [ ] **Step 2:** Filtered `SearchGeometryTests` → fails to compile.
- [ ] **Step 3:** Implement the three pieces per Interfaces. Confirm `import PDFKit` builds in InkNoteCore with no Package.swift change (system framework, autolinked like AppKit).
- [ ] **Step 4:** Filtered `SearchGeometryTests` → pass; full suite → green.
- [ ] **Step 5:** Commit `feat(core): map PDF and text-box match ranges to page rects`.

### Task 3: Page walker `ContentSearch`

**Files:**
- Create: `Sources/InkNoteCore/Search/ContentSearch.swift`
- Test: `Tests/InkNoteCoreTests/ContentSearchTests.swift`

**Interfaces:**
- Consumes: `SearchQuery`, `SearchText.ranges(of:in:)`, `SearchText.snippet(for:in:)` (Task 1); `PDFTextCache.text/rects`, `TextMetrics.rangeRects` (Task 2).
- Produces:
  - `public enum SearchSource: Hashable, Sendable { case pdf(asset: String, index: Int); case text(elementID: UUID) }`
  - `public struct SearchMatchKey: Hashable, Sendable { public let pageID: UUID; public let source: SearchSource; public let range: NSRange }`
  - `public struct SearchMatch: Identifiable, Equatable, Sendable { public let pageID: UUID; public let source: SearchSource; public let range: NSRange; public let rects: [CGRect]; public let snippet: SearchSnippet; public var id: SearchMatchKey }` — `rects` in notebook-page coordinates, `[]` = unresolved.
  - `public struct SearchablePage: Equatable, Sendable { public let id: UUID; public let background: PageBackground; public let texts: [PageElement] }`
  - `public struct SearchRunResult: Equatable, Sendable { public let total: Int; public let truncated: Bool }`
  - `public enum ContentSearch`:
    - `public static let maxMatches = 1000`
    - `public static func signature(of pages: [Page]) -> [SearchablePage]` — only text elements kept; strokes, image elements and paper colour ignored (used by Task 4 to skip re-runs).
    - `public static func matches(on page: Page, query: SearchQuery, cache: PDFTextCache) -> [SearchMatch]` — order: PDF background matches by range location, then text elements sorted by `frame.minY`, then `frame.minX`, each by range location. Text-box rects: `TextMetrics.rangeRects(tc, range:, in: el.frame)`; PDF rects: `cache.rects(asset:index:range:pageSize: page.size)`.
    - `@discardableResult public static func run(_ query: SearchQuery, pages: [Page], cache: PDFTextCache, limit: Int = maxMatches, isCancelled: () -> Bool, onPage: ([SearchMatch]) -> Void) -> SearchRunResult?` — synchronous; checks `isCancelled()` before each page (returns nil when cancelled); calls `onPage` only for pages with matches, trimmed to the remaining budget; once `limit` is reached it keeps scanning only until one more match exists (then `truncated = true`) and stops.

- [ ] **Step 1: Write the failing tests** `ContentSearchTests` (pages built in memory; PDF fixtures as in Task 2):
  - `testOrderPDFThenTextBoxesTopThenLeft`: one PDF page containing "định luật" plus text boxes A at `y: 500`, B at `(x: 300, y: 100)`, C at `(x: 50, y: 100)`, each containing "dinh luat" → sources `[.pdf(asset:, index: 0), .text(C.id), .text(B.id), .text(A.id)]`
  - `testPagesAreWalkedInOrder`: three paper pages with one matching text box each → `onPage` called 3× with page ids in notebook order
  - `testMatchCarriesSnippetAndRects`: text box match → `snippet.match == "Định"`, `rects.count == 1`
  - `testLimitTruncates`: a text box with `"a "` × 1005, `limit: 1000` → collected count 1000, result `SearchRunResult(total: 1000, truncated: true)`; with exactly 1000 occurrences → `truncated == false`
  - `testCancelledBeforeNextPage`: 5 matching pages, `isCancelled` returns true after the first `onPage` → `onPage` called once, result nil
  - `testUnreadablePDFPageIsSkipped`: page 0 `.pdf(asset: "missing.pdf", index: 0)`, page 1 matching text box → one batch, for page 1
  - `testSignatureIgnoresStrokesAndImages`: adding a stroke or an image element leaves `signature(of:)` equal; changing a text box string or frame makes it differ
- [ ] **Step 2:** Filtered `ContentSearchTests` → fails to compile.
- [ ] **Step 3:** Implement `ContentSearch.swift`.
- [ ] **Step 4:** Filtered → pass; full suite → green.
- [ ] **Step 5:** Commit `feat(core): search a notebook's pages in order with a match cap`.

### Task 4: `SearchSession` and editor wiring

**Files:**
- Create: `Sources/InkNoteCore/Search/SearchSession.swift`
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift` — `CanvasCommand` (L5-8), display objects next to `pageCursor` (L66-71), `init` (L184-196), `goToPage` (L794-799), `close()` (L1214-1220)
- Modify: `Sources/InkNote/Whiteboard/WhiteboardView.swift:287-295` (`handle(_:)`: add `case .revealRect: break` so the app still compiles)
- Test: `Tests/InkNoteCoreTests/SearchSessionTests.swift`

**Interfaces:**
- Consumes: Task 1–3 types; `NotebookEditor.revisionChanges`, `pageIndex(_:)`, `currentPageIndex`, `endAllTextEditing()`, `notebook.isWhiteboard`, `assets`.
- Produces:
  - `CanvasCommand.revealRect(page: Int, rect: CGRect)` (rect in that page's coordinates).
  - `NotebookEditor.goToPage(_ idx: Int, revealing rect: CGRect? = nil)` — replaces `goToPage(_:)` (existing callers keep compiling); sends `.revealRect(page:rect:)` when `rect != nil`, else `.scrollToPage(idx)`, still inside the existing `Task { @MainActor … }`.
  - `NotebookEditor.search: SearchSession` (`public let`, created in `init` with `PDFTextCache(assets: assets)`, then `search.attach(to: self)` as the last line of `init`). `close()` calls `search.end()` and `search.cache.removeAll()`.
  - `@MainActor public final class SearchSession: ObservableObject`:
    - `public init(cache: PDFTextCache)`; `func attach(to editor: NotebookEditor)` (internal; keeps the editor `weak`, subscribes to `revisionChanges`).
    - `@Published public private(set) var isActive = false`
    - `@Published public var query = ""` — on change: schedule a run after `queryDelay`; going from a non-empty trimmed query to an empty one calls `end()`.
    - `@Published public private(set) var showsResults = false` (= `isActive && SearchQuery(query) != nil`)
    - `@Published public private(set) var matches: [SearchMatch] = []`, `currentIndex: Int?`, `isSearching = false`, `truncated = false`, `finishedOnce = false` (first pass for this query done)
    - `public let cache: PDFTextCache`
    - `public let highlightsChanged = PassthroughSubject<Set<UUID>, Never>()` — page ids whose highlights changed (results appended/replaced/cleared, current moved).
    - `public let focusFieldRequest = PassthroughSubject<Void, Never>()`
    - `public func begin()` — no-op on whiteboards; `editor.endAllTextEditing()`, `isActive = true`, `focusFieldRequest.send()` (also when already active).
    - `public func end()` — bumps the generation (stale deliveries dropped), cancels the run, clears query/matches/current/truncated, `isActive = false`, sends `highlightsChanged` for pages that had matches.
    - `public func next()`, `public func previous()` — no-op without matches; wrap around. With `currentIndex == nil`, `next()` picks the first match whose page index ≥ `editor.currentPageIndex` (else 0) and `previous()` the last match whose page index < `currentPageIndex` (else the last). Both call `select(_:)`.
    - `public func select(_ index: Int)` — sets `currentIndex`, then `editor.goToPage(pageIndex, revealing: rects.isEmpty ? nil : rects.reduce(.null) { $0.union($1) })`.
    - `public var counterText: String?` — nil without matches; `"\(i + 1)/\(matches.count)"` with a current; `"\(matches.count)"` without.
    - `public var headerText: String` — `truncated` → `"Hơn 1000 kết quả"`; `matches.isEmpty && !finishedOnce` → `"Đang tìm…"`; `matches.isEmpty` → `"Không tìm thấy"`; else `"\(matches.count) kết quả"`.
    - `public var pageGroups: [SearchPageGroup]` with `public struct SearchPageGroup: Equatable, Identifiable { public let pageID: UUID; public let pageNumber: Int /* 1-based */; public let indices: Range<Int>; public var id: UUID { pageID } }` — consecutive runs of `matches` by page.
    - `public func highlightRects(on pageID: UUID, excludingElement: UUID?) -> (all: [CGRect], current: [CGRect])` — `current` = rects of the current match if it is on this page; matches whose source is `.text(excludingElement)` are left out of both.
    - Test hooks (internal): `var queryDelay: Duration = .milliseconds(150)`, `var liveDelay: Duration = .milliseconds(300)`, `private(set) var runCount = 0`, `func waitForIdle() async` (returns once no debounce or run is pending; 5 s timeout).
  - Run mechanics: each run snapshots `editor.notebook.pages`, bumps `generation`, and calls `ContentSearch.run` inside `Task.detached(priority: .userInitiated)` with `isCancelled: { Task.isCancelled }`; batches go back with `DispatchQueue.main.async { MainActor.assumeIsolated { … } }` (FIFO) and are dropped if their generation is stale. A **new query** clears `matches` and appends batches as they arrive, `currentIndex = nil`. A **live re-run** (debounced `liveDelay` after `revisionChanges`, only when `ContentSearch.signature(of:)` differs from the last run's) collects into a buffer and swaps at the end, keeping the current match by `SearchMatchKey`. If that key is gone, the new current is the first match with `(pageIndex, ordinalInPage)` ≥ the old one's (old page index taken before the change, clamped to the new page count), else the last match.

- [ ] **Step 1: Write the failing tests** `SearchSessionTests` (`@MainActor`; editor via `LibraryStore(root: tempDir("lib"), moveToTrash: false)` + `NotebookEditor(id:library:)` as in `EditorTests.makeEditor`; text boxes added with `mutatePage`; `queryDelay = .zero`, `liveDelay = .zero`; every assertion after `await search.waitForIdle()`):
  - `testQueryFindsMatchesWithoutMovingCanvas`: two boxes with "Định luật" → `query = "dinh"` → `matches.count == 2`, `currentIndex == nil`, `headerText == "2 kết quả"`, `counterText == "2"`, no `editor.commands` value received
  - `testNextStartsAtCurrentPageAndWraps`: matches on pages 0 and 2, `currentPageIndex = 1` → `next()` → match on page 2, `counterText == "2/2"`; `next()` → index 0; `previous()` → index 1
  - `testSelectRevealsRectOrPage`: `select(0)` on a text-box match → command `.revealRect(page: 0, rect:)` equal to the union of its rects and `currentPageIndex == 0`; a match with `rects == []` → `.scrollToPage`
  - `testHeaderTexts`: no match → `"Không tìm thấy"`; 1005 matches → `"Hơn 1000 kết quả"`, `matches.count == 1000`, after `next()` `counterText == "1/1000"`
  - `testWhitespaceQueryShowsNoResults`: `begin()`; `query = "   "` → `showsResults == false`, `runCount == 0`; `query = "a"` → `showsResults == true`
  - `testClearingQueryEndsSearch`: `query = "a"` then `""` → `isActive == false`, `matches.isEmpty`, `highlightsChanged` received the page id that had a match
  - `testBeginEndsTextEditingAndRequestsFocus`: register `MockHost` (from `EditorTests.swift`) → `begin()` → `commits == 1`, one `focusFieldRequest` value
  - `testBeginOnWhiteboardIsNoOp`: whiteboard notebook (`notebook.isWhiteboard`) → `isActive == false`
  - `testStaleRunNeverPublishes`: one box `"a ab a ab"`; `query = "a"`, then `query = "ab"` in the same turn; record every `$matches` value → every match in every recorded value has `FoldedText(m.snippet.match).string == "ab"`
  - `testLiveUpdateKeepsCurrentMatch`: boxes A (y 100) and B (y 300); `next(); next()` → current is B; append "dinh" to A via `mutatePage` → `matches.count == 3`, current key still B's
  - `testCurrentGoneMovesToFollowingOrLast`: boxes A (y 100), B (y 300), C (y 500) each `"dinh"`; current A, replace A's text with `"x"` → current is B's key; `next()` → C; replace C's text → current is B's key (the last match)
  - `testCurrentPageDeletedMovesToFollowing`: matches on pages 0, 1, 2, current on page 1; `deletePage(at: 1)` → current is the old page 2 match
  - `testStrokesDoNotRerun`: after the first run, `addStroke` on a page → `runCount` unchanged
  - `testHighlightRectsExcludeEditingBox`: two matches on one page, current = first → `highlightRects(on:excludingElement: nil)` gives 2 in `all`, 1 in `current`; excluding the first box's id → `all` 1, `current` 0
  - `testPageGroups`: matches on pages 0, 0, 2 → groups `[(pageNumber 1, 0..<2), (pageNumber 3, 2..<3)]`
  - `testCloseEndsSearchAndDropsCache`: PDF page + query, `editor.close()` before `waitForIdle()` → `isActive == false`, `matches.isEmpty`, `cache.cachedPageCount == 0`
- [ ] **Step 2:** Filtered `SearchSessionTests` → fails to compile.
- [ ] **Step 3:** Implement `SearchSession.swift` and the `NotebookEditor` / `WhiteboardView` changes per Interfaces.
- [ ] **Step 4:** Filtered → pass; `swift build` (app target compiles with the new enum case); full suite → green.
- [ ] **Step 5:** Commit `feat(core): search session with live results and match navigation`.

### Task 5: Reveal-rect scrolling and canvas highlights

**Files:**
- Create: `Sources/InkNoteCore/Geometry/RevealScroll.swift`
- Modify: `Sources/InkNote/Canvas/NotebookCanvas.swift` — `handle(_:)` (L433-442), new `reveal(_:onPage:)` beside `scroll(toPage:)` (L476-486)
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift` — `init` (L45-53, subscription), `draw(_:)` (L75-172, after `PageRenderer.drawPage`), new `drawSearchHighlights(in:)`
- Test: `Tests/InkNoteCoreTests/RevealScrollTests.swift`

**Interfaces:**
- Consumes: `CanvasCommand.revealRect(page:rect:)`, `SearchSession.highlightsChanged`, `SearchSession.highlightRects(on:excludingElement:)` (Task 4).
- Produces:
  - `public enum RevealScroll { public static func origin(revealing target: CGRect, visible: CGRect, obscuredTop: CGFloat) -> CGPoint? }` — usable area = `visible` minus `obscuredTop` at the top. nil when usable contains `target`. Otherwise per axis: keep `visible.minX` if target's x-span fits inside usable's, else centre (`target.midX - visible.width / 2`); y: keep if it fits, else `target.midY - obscuredTop - (visible.height - obscuredTop) / 2`.
  - `CanvasCoordinator.reveal(_ rect: CGRect, onPage i: Int)` — doc rect = `rect.offsetBy(dx: layout.frames[i].minX, dy: layout.frames[i].minY)`; `RevealScroll.origin(revealing:visible: clip.bounds, obscuredTop: (topInset + 8) / magnification)`; nil → no scroll; else `clip.scroll(to: clip.constrainBoundsRect(NSRect(origin:size: clip.bounds.size)).origin)`, `reflectScrolledClipView`, `updateVisibleViews()` (same tail as `scroll(toPage:)`).
  - Highlight drawing: `PageCanvasView` keeps an `AnyCancellable` on `editor.search.highlightsChanged`, comparing against the view's current `pageID` at delivery time (views are pooled and re-targeted by `prepareForReuse`), and sets `needsDisplay = true`. `drawSearchHighlights` uses `highlightRects(on: pageID, excludingElement: editingID)` and fills with `.multiply` blend: all matches `CGColor(red: 1, green: 0.86, blue: 0.1, alpha: 0.35)`, current `CGColor(red: 1, green: 0.62, blue: 0, alpha: 0.6)`, each rect outset by 1 pt and rounded with radius 2 pt. Only `PageCanvasView` draws them; `PageRenderer` is untouched.

- [ ] **Step 1: Write the failing tests** `RevealScrollTests` (visible `(0, 0, 800, 600)`, `obscuredTop: 60`):
  - `testFullyVisibleReturnsNil`: target `(100, 100, 50, 20)` → nil
  - `testUnderTopBandScrollsAndCentres`: target `(100, 30, 50, 20)` → `CGPoint(x: 0, y: -290)`
  - `testBelowScrollsAndCentres`: target `(100, 2000, 50, 20)` → `CGPoint(x: 0, y: 1680)`
  - `testOffscreenHorizontallyCentresX`: target `(1500, 100, 50, 20)` → `CGPoint(x: 1125, y: 0)`
- [ ] **Step 2:** Filtered `RevealScrollTests` → fails to compile.
- [ ] **Step 3:** Implement `RevealScroll`, then the canvas pieces per Interfaces.
- [ ] **Step 4:** Filtered → pass; `swift build` → succeeds; full suite → green. (Visual check is in Task 7.)
- [ ] **Step 5:** Commit `feat(editor): scroll to a match and highlight matches on the canvas`.

### Task 6: Search field, menu commands and sidebar results

**Files:**
- Create: `Sources/InkNote/Editor/ContentSearchViews.swift` (`ContentSearchSlot`, `ContentSearchField`, `SearchResultsList`)
- Modify: `Sources/InkNote/Editor/EditorTopBar.swift:17-50` (slot between `Spacer(minLength: 12)` and `SaveIndicator`, notebooks only)
- Modify: `Sources/InkNote/Views/EditorView.swift:8-24` (sidebar switch + auto-open)
- Modify: `Sources/InkNote/App/InkNoteApp.swift` (new `CommandGroup` after the `.undoRedo` group, L117-122)

**Interfaces:**
- Consumes: `SearchSession` API (Task 4); `.inkNoteFocusCanvasRequest` (`TabViewHost.swift:192`, posted with `object: editor`); `PageSidebar`, `Theme`, `IconButton`, `hairlineBorder`; the look of `SearchField` (`Theme/Controls.swift`).
- Produces (app-internal):
  - `struct ContentSearchSlot: View { let editor: NotebookEditor; @ObservedObject var search: SearchSession }` — `ContentSearchField` when `search.isActive`, else nothing. When `isActive` turns false: `DispatchQueue.main.async { NotificationCenter.default.post(name: .inkNoteFocusCanvasRequest, object: editor) }` (same pattern as `PagePill.endEditing`; the field must already be gone so `focusCanvasIfUnfocused` sees no first responder).
  - `ContentSearchField`: capsule like `SearchField` (magnifier, plain `TextField("Tìm trong sổ", text: $search.query)`, width ~220); `@FocusState` set true on appear and on `focusFieldRequest` (text selected); `.onKeyPress(.return)` → `press.modifiers.contains(.shift) ? search.previous() : search.next()`, `.handled` (if the field editor swallows Return before `onKeyPress` sees it, use `.onSubmit` and read `NSApp.currentEvent?.modifierFlags.contains(.shift)` instead); `.onExitCommand { search.end() }`; then `ProgressView().controlSize(.mini)` while `isSearching`, `Text(counterText)` in `Theme.Fonts.number`, `IconButton` chevron.up / chevron.down (help `Kết quả trước (⇧⌘G)` / `Kết quả tiếp (⌘G)`, disabled without matches), an xmark button (help `Đóng tìm kiếm (Esc)`) → `end()`.
  - `struct SearchResultsList: View { let editor: NotebookEditor; @ObservedObject var search: SearchSession }` — 180 pt wide, same background/hairline as `PageSidebar`; header `headerText`; `ScrollViewReader` + `LazyVStack` over `pageGroups`: `"Trang \(pageNumber)"` then one row per index: `Text(before) + Text(match).bold() + Text(after)`, `lineLimit(1)`; current row on `Theme.accentSoft`; tap → `search.select(i)`; `onChange(of: currentIndex)` scrolls the row into view. Accessibility label `"Trang \(n): \(before)\(match)\(after)"`.
  - EditorView: the sidebar slot shows `SearchResultsList` while `editor.search.showsResults`, else `PageSidebar` (needs a small wrapper view observing `editor.search`, so `EditorView` itself does not observe the session). `@State openedForSearch`: on `showsResults` → true with `!showSidebar`: open and set the flag; on `isActive` → false with the flag: hide and clear it; the user toggling the sidebar during the search clears the flag.
  - Menus:
    ```swift
    CommandGroup(after: .pasteboard) {
        Divider()
        Button("Tìm…") { editor?.search.begin() }.keyboardShortcut("f")
        Button("Tìm tiếp") { editor?.search.next() }.keyboardShortcut("g")
        Button("Tìm lùi") { editor?.search.previous() }.keyboardShortcut("g", modifiers: [.command, .shift])
    }
    ```
    The whole group is `.disabled(notebookDisabled || (editor?.notebook.isWhiteboard ?? true))`. Next/previous are not disabled per result count (the menu only refreshes on `MenuTarget`); they no-op without matches.

- [ ] **Step 1:** Implement `ContentSearchViews.swift` and the three modifications per Interfaces.
- [ ] **Step 2:** `swift build` → succeeds.
- [ ] **Step 3: Menu check.** `INKNOTE_MENU_PROBE=1 INKNOTE_LIBRARY_ROOT=<s>/lib .build/debug/InkNote > <s>/menu.log 2>&1; grep -E "Tìm|⌘f|⌘g" <s>/menu.log` → exactly one `⌘f` (`Tìm…`), one `⌘g` (`Tìm tiếp`), one `⇧⌘g` (`Tìm lùi`). If a system Find submenu still owns ⌘F/⌘G, replace that group (`CommandGroup(replacing: .textEditing)`) only if spelling items stay available in text boxes; otherwise report back before going further.
- [ ] **Step 4:** Full suite → green.
- [ ] **Step 5:** Commit `feat(editor): find field in the top bar, results in the page sidebar`.

### Task 7: SNAP scene `search`

**Files:**
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` — register `if shouldRun("search") { await searchScene(manager: manager, dir: dir) }` after the `gotopage` line (L110); add `searchScene` after `gotopageScene` (L2480-2556), reusing its window setup, `send`/`key` helpers and `capture`, `canvasPage(of:in:)` (L2144) and `firstView(_:in:where:)` (L1521).

**Interfaces:**
- Consumes: everything above; `NotebookEditor.insertDocuments(_:after:)`, `TextPaginator.pdfData(from:pageSize:)`, `PageCanvasView.beginTextEditing(existing:at:)` / `textView`.

Setup: new lined notebook "Tìm — Sổ", window 1280×800. Write three one-page PDFs to `<dir>` from `TextPaginator.pdfData`: `"Định luật Ôm: U = I·R."`, `"Không có gì ở đây."`, `"Định luật bảo toàn năng lượng."`; `await e.insertDocuments([u1, u2, u3], after: 0)` → 4 pages. On page 0 add a text box `(x: 80, y: 120, w: 300, h: 40)` with `"Ghi chú về định luật"`. `e.tool = .pen`, `e.goToPage(0)`. Expected matches for `dinh luat`: page 1 box, page 2 PDF, page 4 PDF → 3.

- [ ] **Step 1: Write the scene.** Steps and log lines (prefix `SNAP search`):
  1. ⌘F through `NSApp.mainMenu?.performKeyEquivalent` (event built like `MenuProbe`) → log `active=<isActive> focus=<type of firstResponder>`.
  2. Type `dinh luat` one key at a time with `key(_:code:)`, wait 1 s → log `count=<matches.count> header=<headerText> tool=<tool> canvasPage=<canvasPage>`; expected `count=3 header=3 kết quả tool=pen` and `canvasPage` unchanged from before typing.
  3. Enter → wait 0.8 s → log `enter1 counter=<counterText> matchPage=<page index of current + 1> page=<currentPageIndex + 1>`; expected `counter=1/3 matchPage=1`. Enter again → `counter=2/3 matchPage=2`. Capture `search-sidebar.png` (window) and `search-highlights.png`.
  4. ⇧Enter → `counter=1/3`. ⌘G three times (menu key equivalent), logging after each → `2/3` (matchPage=2), `3/3` (matchPage=4), `1/3` (wrapped).
  5. Esc → wait 0.5 s → log `esc active=<isActive> focus=<type>`; then key `e` → log `afterEscE tool=<tool>`; expected `active=false`, focus `PageCanvasView`, `tool=eraser`. Reset `e.tool = .pen`.
  6. Text-box case: begin editing the page-1 box via its `PageCanvasView.beginTextEditing(existing:at:)`; ⌘F → log `editEnded=<view.textView == nil> active=<isActive>`; expected `editEnded=true active=true`. Esc.
- [ ] **Step 2:** `swift build`, then `INKNOTE_SNAPSHOT_DIR=<s>/snap INKNOTE_LIBRARY_ROOT=<s>/lib INKNOTE_SNAPSHOT_ONLY=search .build/debug/InkNote > <s>/snap.log 2>&1; grep "SNAP search" <s>/snap.log` → every expected value above holds.
- [ ] **Step 3:** Look at `search-sidebar.png` (results header, "Trang 1/2/4" groups, bold matches, current row highlighted, field shows `2/3`) and `search-highlights.png` (yellow boxes on the PDF text and text box, the current one stronger). Fix and re-run until both look right.
- [ ] **Step 4:** Re-run the `gotopage` and `pens` scenes (one at a time) → their SNAP lines unchanged. Full suite → green (621 + new).
- [ ] **Step 5:** Commit `test(snap): content search scene`.
