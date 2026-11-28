# Content search (⌘F) in the open notebook

Agreed with the user on 2026-11-28. They picked "A" (search only the open notebook), then "Theo bạn đề xuất" for the layout (field in the top bar, results in the page sidebar) and for matching that ignores case and Vietnamese diacritics.

## Why

A notebook that holds imported PDFs, Word files and typed text boxes can run to hundreds of pages. Today the only way to find a passage is to scroll and read. The user wants to type a word, see every place it appears, and jump there.

## Goals

- **⌘F in a notebook** shows a search field in the editor's top bar (`EditorTopBar`, between the title and the save indicator) and focuses it. The menu item is Sửa ▸ Tìm… (⌘F), plus Tìm tiếp (⌘G) and Tìm lùi (⇧⌘G).
- **What is searched:**
  - text in text boxes (`PageElement` with `.text(TextContent)`, the `string`);
  - the text layer of PDF page backgrounds (`PageBackground.pdf(asset:index:)`), read with PDFKit. Word, RTF, HTML and TXT imports become PDFs at import, so they are covered.
- **Not searched:** handwriting, image pages, and scanned PDFs without a text layer. OCR is out of scope (the user dropped handwriting OCR earlier).
- **Matching** ignores case and Vietnamese diacritics: "dinh luat" finds "Định Luật". "đ"/"Đ" count as "d", which plain diacritic folding does not do. Whitespace in the query is matched literally after trimming the ends; no regex, no whole-word mode.
- **Results in the page sidebar.** While the query is non-empty, the sidebar shows a results list instead of the thumbnails:
  - a header with the total ("17 kết quả", or "Không tìm thấy");
  - results grouped by page in page order ("Trang 3"), then each match as a one-line snippet of about 40 characters around it, with the matched part bold.
  - If the sidebar was hidden it opens while searching and hides again when the search closes.
- **Navigating:**
  - Clicking a result goes to its page (`NotebookEditor.goToPage`) and scrolls so the match is visible.
  - Enter / ⌘G goes to the next match, ⇧Enter / ⇧⌘G to the previous; both wrap around.
  - The field shows "3/17" and ‹ › buttons.
  - The current result is highlighted in the list.
- **Highlights on the page:** every match on visible pages gets a translucent yellow box, and the current match gets a stronger one. They are drawn by the on-screen canvas only, never in exports, thumbnails or the saved notebook.
- **Live:** results follow edits while the search is open (a text box is typed into, a page added, deleted, moved or imported), recomputed after a short pause.
- **Closing:** Esc in the field, or clearing it, ends the search. Highlights go away, the sidebar returns to thumbnails (or hides again), and keyboard focus goes back to the page canvas through the existing `.inkNoteFocusCanvasRequest` notification, so tool shortcuts keep working.

## Non-goals

- Searching across the library or other notebooks (option B, maybe later on top of this).
- Whiteboards: no ⌘F there in this round (no sidebar, no pages). The menu item is disabled.
- Replace, regex, whole-word or case-sensitive options.
- Persisting the query or a search index on disk.

## Anti-goals

- Typing in the field must never draw, switch tools or move the canvas.
- A big PDF (hundreds of pages) must not freeze the window. Text extraction runs off the main thread and results appear as pages are read.
- Search highlights must never end up in an export or a saved file.

## Approaches

Where the search lives (picked by the user: A):

- **A, the open notebook only (picked).** No index; searches when the field changes.
- **B, the whole library.** Needs pre-extracted text for every notebook. Much larger; can build on A later.

Where results show (picked: 1):

- **1, field in the top bar, results in the page sidebar (picked).** Like Preview. Room for snippets, and the list stays open while reading.
- **2, a floating find bar with a drop-down list.** Covers the page and closes on outside clicks.
- **3, field and ‹ › only, no list.** Dropped because the user wants a results list.

## Decisions made by Claude (the user may still overrule)

- Matching folds case and diacritics (the user accepted the proposal), with "đ" → "d" added by hand.
- Whiteboards are left out of this round.
- Menu items: Sửa ▸ Tìm… ⌘F, Tìm tiếp ⌘G, Tìm lùi ⇧⌘G.
- PDF page text is cached in memory per (asset, page index) for the life of the editor, so typing more letters does not re-extract. The cache is dropped when the notebook closes.
- Matches inside one page are ordered: PDF text in reading order first, then text boxes top to bottom (by frame `minY`, then `minX`).
- At most 1,000 matches are listed. Past that the header says "Hơn 1000 kết quả" and the counter stops at 1000.
- The search starts after a short debounce (~150 ms) of typing. A new query cancels the old one.
- **Text box rects come from the renderer's layout** (`PageRenderer.drawElement` / `RichTextBridge`, the same frame and padding), the source of truth for how a text box looks when not being edited. While a text box is open for editing, its live `NSTextView` is on screen and its matches are not boxed (they stay in the list). The matcher still uses the latest string.
- **Matches whose rect cannot be resolved** (PDFKit returns no selection or an empty box for the range, e.g. odd ligatures or hyphenation) stay in the list. Clicking one goes to its page with no box drawn. The list and the highlights may differ only in this case.
- **Rects are computed with the match**, in the same background pass that extracts the text (page-space rects, already mapped to notebook-page coordinates). So the current match's rect is known before its page renders, and "go to match" can scroll to that rect. The existing page-level scroll command gets a variant that scrolls a rect of a page into view (centred when it is off screen, unchanged when it is already fully visible).
- **⌘F, ⌘G and ⇧⌘G belong to the app search** in a notebook, even while a text box is being edited: the command ends text editing (`endAllTextEditing`) and focuses the search field. The text view's own find bar is not used.
- **Live updates keep the same match current**, identified by its source (text element id or PDF asset+page) plus its range. When that match is gone, the nearest following match becomes current, or the last one if none follow.

## Consequences for the code

- **InkNoteCore:** a pure matcher (normalise text + map ranges back to the original string, with "đ" folding) and a search model that walks `notebook.pages`, yields matches (`pageID`, the source (text element id + range, or PDF asset + page index + range), a snippet) in order, and supports cancellation. Unit tests cover the matcher (Vietnamese folding, "đ", ranges mapping back correctly in strings with combining marks and emoji) and ordering.
- **PDF text and boxes:** PDFKit `PDFDocument` opened from the asset's file URL (`AssetStore`). `PDFPage.string` gives the text, and `PDFPage.selection(for: NSRange)` → `bounds(for:)` gives the rect. That rect is in PDF page space and must be mapped to the notebook page's coordinates the same way `PDFUtil.draw` maps the page (crop box, rotation, `getDrawingTransform` into `page.size`, then flipped). Pin it with a test on a rotated page and a page whose crop box is offset.
- **Text box rects:** the glyph rects of the matched range use the same TextKit layout the renderer uses for text elements (`RichTextBridge.attributedString`, the element's frame and padding), so the box sits on the drawn text.
- **App:**
  - `EditorTopBar` gets the field.
  - `PageSidebar` gets a results mode.
  - `PageCanvasView` draws the highlight boxes for its page from the search state.
  - `NotebookEditor`, or a search object it owns, holds the query, the results and the current index.
  - Scrolling to a match within a page reuses the existing scroll commands, extended to a rect if needed.
- **SNAP scene `search`:** a notebook with an imported multi-page PDF and a text box. Type a query without diacritics, then log the match count, the current page after Enter and after ⇧Enter, that the tool is unchanged, and the first responder after Esc. Capture images of the sidebar results and the page highlights.

## Left to the builder

- The exact look of the field, the counter and the results rows (match `Theme`, `SearchField` in `LibraryHeader` and the sidebar's style).
- The debounce length and how progress shows while a big PDF is being read (e.g. the count growing, or a small spinner in the field).
- How the canvas learns about highlight changes (an observable on the editor, as `PageCursor` does, so that highlight changes do not re-render every view).
