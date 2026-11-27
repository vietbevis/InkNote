# Lasso Clipboard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** ⌘C, ⌘X and ⌘V for the lasso selection across pages, notebooks and whiteboards, with a PNG copy for other apps. Also fix plain-text paste.

**Architecture:**
- A Core `InkClipboard` encodes a self-contained, versioned payload into a private pasteboard type, with image bytes embedded, and also writes a PNG.
- `NotebookEditor` gains `copySelection`, `cutSelection` and an InkNote-first `pasteFromClipboard`, all against an injectable `pasteboard`.
- The app routes the Edit menu's `cut:`, `copy:` and `paste:` through the window delegate, so they work without the canvas having focus. Notebook tabs also focus their canvas when shown.

**Tech Stack:** macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, XCTest.

**Spec:** docs/superpowers/specs/2026-11-27-lasso-clipboard-design.md

## Global Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published (never @Observable), no dependencies.
- UI strings in Vietnamese.
- Tests never touch `NSPasteboard.general`. They use `NSPasteboard(name: .init("inknote-test-\(UUID())"))` and release it in tearDown.
- SNAP never touches `NSPasteboard.general` or the user's real library.
- Test only the changed parts: filtered `swift test --filter`. The full suite runs only at the end of the plan.
- Build and test output goes to log files. Expect 0 warnings.
- Commits carry no attribution lines. Never commit `.codegraph/`.
- Pasted items always get fresh UUIDs. A paste is exactly one undo step. A cut is exactly one undo step.
- Offset for a repeated paste: 16 pt × n, where n is the count of consecutive pastes onto the same page.

## Root cause of today's text-paste bug (diagnosed; see $S/paste-diagnosis.md)

- **(a)** Nothing makes a canvas first responder when a notebook opens. `WindowChrome.swift:58` runs `makeFirstResponder(nil)`. `TabViewHost.show()` only restores a saved focus. Only `PageCanvasView.paste` and `WhiteboardView.paste` answer `paste:`, so Dán is greyed out and ⌘V beeps until the user clicks the canvas.
- **(b)** Text sources that also publish PDF or TIFF (for example Pages) make `NSImage(pasteboard:)` succeed first. The paste then becomes an image instead of a text box.

## Review Focus

1. Pasting into notebook B after notebook A was closed or trashed: images must still appear, because their bytes are embedded and re-imported into B's AssetStore.
2. Clipboard holds both InkNote content and other types (our PNG): ⌘V in InkNote must pick the InkNote payload, never the PNG.
3. Clipboard holds text plus PDF or TIFF: ⌘V must make a text box.
4. A text box is being edited: ⌘C, ⌘X and ⌘V must stay plain text-view operations and must not copy the lasso selection.
5. Pasting a group taller or wider than the target page: it is pinned to the page's top-left inside the margins, with no scaling and no crash. Pasting from a whiteboard with huge coordinates onto a page must land on the page.

---

### Task 1: Core clipboard payload, copy, cut and paste

**Files:**
- Create: `Sources/InkNoteCore/Editor/InkClipboard.swift`
- Modify: `Sources/InkNoteCore/Editor/NotebookEditor.swift` (around `pasteFromClipboard`, line ~800, and `deleteSelection`, line ~463)
- Test: `Tests/InkNoteCoreTests/ClipboardTests.swift` (new). Use helpers in `TestSupport.swift` for creating editors.

**Interfaces (Produces):**
- `public enum InkClipboard`
  - `static let type = NSPasteboard.PasteboardType("app.inknote.selection")`
  - `struct Payload: Codable, Equatable` with:
    - `version: Int` (current = 1)
    - `sourceNotebook: UUID`, `sourcePage: UUID`
    - `bounds: CGRect`: the union of stroke bounds and element frames
    - `strokes: [Stroke]`, `elements: [PageElement]`
    - `images: [String: Data]`: the asset name mapped to the file bytes for every `.image(asset:)` element
  - `static func write(_ p: Payload, png: Data?, to pb: NSPasteboard)`. It clears the pasteboard, then writes the JSON under `type`, then the PNG under `.png` when it is non-nil.
  - `static func read(from pb: NSPasteboard) -> Payload?`. It returns nil when the type is absent, the JSON is invalid, or `version != 1`.
  - `static func png(of p: Payload, assets: AssetStore?, scale: CGFloat = 2) -> Data?`. It renders a temporary `Page` that holds only the payload's items, translated so `bounds.origin` is (0,0). The background is transparent and the page size is the bounds size plus 8 pt padding on each side. Reuse `PageRenderer`. Image elements resolve from the given store.
  - `static func placement(bounds: CGRect, targetPageSize: CGSize?, viewportCenter: CGPoint?, samePage: Bool, repeatCount: Int) -> CGSize`. It is pure and returns the translation to apply.
    - Page target (`targetPageSize != nil`): start from `.zero`. Add `16 × repeatCount` on both axes when `samePage`. Then shift so the moved bounds lies inside `0...size`. If the bounds is larger than the page, pin its origin to (0,0).
    - Board target (`targetPageSize == nil`): move the bounds centre to `viewportCenter`, or `.zero` when it is nil. Then add `16 × repeatCount` on both axes.
- `NotebookEditor`
  - `public var pasteboard: NSPasteboard = .general`
  - `public var canCopySelection: Bool`. True when the selection holds at least one item that still exists.
  - `@discardableResult public func copySelection() -> Bool`. It writes the payload and PNG, and resets the repeat counter.
  - `@discardableResult public func cutSelection() -> Bool`. It copies, then calls `deleteSelection()`, which is one undo step.
  - `public var pasteboardHasPastable: Bool`. True for InkNote, file URL, image or string content (for menu validation).
  - `pasteFromClipboard(onto:at:)` keeps its signature and reads `self.pasteboard`. Order: InkNote payload, then file URLs, then **string when present**, then image.
    - Pasting a payload:
      1. Import every `images` entry with `assets.add(data:ext:)`, using the source extension or `png`.
      2. Remap the element assets to the new names.
      3. Give every stroke and element a fresh UUID.
      4. Translate by `placement(...)`.
      5. Append everything in ONE `mutatePage`.
      6. Set `tool = .lasso` and select the new ids.
    - Repeat counter: `samePage` is true when the target page id equals the payload's `sourcePage`, and also when it equals the page of the previous paste of this same payload. The counter increments per paste of the same payload onto the same page. It resets when a new payload is copied or when the target page changes.
    - The whiteboard target uses `viewportCenter`. The `at` argument, when given, overrides the centre.

- [ ] **Step 1: Write the failing tests** in `ClipboardTests`, using a private named pasteboard set as `editor.pasteboard`:
  - `testRoundTripPayload`: write, then read, gives an equal Payload. Wrong version → nil. Garbage data → nil.
  - `testCopyWritesInkTypeAndPNG`: after `copySelection()`, the pasteboard types contain `InkClipboard.type` and `.png`. The PNG decodes to an image of non-zero size.
  - `testPasteOtherPageKeepsPositionAndFreshIDs`: copy from page 0, then paste onto page 1. Stroke points and element frames are equal to the source's, and every id differs. The selection is the new ids, and the tool is `.lasso`.
  - `testPasteSamePageOffsetsAndRepeats`: two pastes on the source page offset by 16 and then 32.
  - `testPasteIsOneUndoStep` and `testCutIsOneUndoStep`. After a cut, the source items are gone, and one `undo()` restores them.
  - `testPasteImageIntoOtherNotebook`: copy an image element from editor A, close A (`close()`), and paste into editor B. B's element points to a new asset name, and that file exists in B's AssetStore with the same bytes.
  - `testPastePrefersInkOverPNG` (Review Focus 2).
  - `testPasteTextWithPDFMakesTextBox`: the pasteboard has `.string` "xin chào" plus `.pdf` data from a 1-page PDF. The result is one `.text` element whose string is "xin chào" (Review Focus 3).
  - `testPlacementClampsToPage` and `testPlacementOversizePinsOrigin` (Review Focus 5). `testPlacementBoardCentres`.
- [ ] **Step 2:** Run `swift test --filter ClipboardTests > $LOG 2>&1` and expect it to FAIL to compile, because `InkClipboard` is undefined.
- [ ] **Step 3:** Implement `InkClipboard.swift` and the `NotebookEditor` changes above. `Stroke` and `PageElement` are already Codable for notebook storage; reuse that coding.
- [ ] **Step 4:** Run `swift test --filter 'ClipboardTests|EditorTests|CanvasInteractionTests|WhiteboardSupportTests' > $LOG 2>&1` and expect all to pass with 0 failures.
- [ ] **Step 5:** Commit: `feat(clipboard): lasso copy/cut/paste payload with embedded images and PNG; text wins over image on paste`.

### Task 2: App wiring for the Edit menu, canvas focus and SNAP

**Files:**
- Modify: `Sources/InkNote/Windows/InkWindowController.swift`, which is the window's `NSWindowDelegate` and therefore in the nil-target action chain after the window.
- Modify: `Sources/InkNote/Canvas/PageCanvasView.swift:504` and `Sources/InkNote/Whiteboard/WhiteboardView.swift:765`, the existing `paste(_:)` methods.
- Modify: `Sources/InkNote/Windows/TabViewHost.swift` (`show()`, lines ~70-90)
- Modify: `Sources/InkNote/App/SnapshotDriver.swift`, to add the scene `clipboard`.

**Interfaces (Consumes):** from Task 1, `copySelection()`, `cutSelection()`, `pasteFromClipboard(onto:at:)`, `canCopySelection`, `pasteboardHasPastable` and `pasteboard`.

- [ ] **Step 1: Add `@objc cut(_:)`, `copy(_:)` and `paste(_:)` to `InkWindowController`**, together with `NSMenuItemValidation.validateMenuItem`.
  - Each acts on the selected tab's notebook editor, when it has one and it is not busy.
  - Cut and copy are enabled iff `canCopySelection`. Paste is enabled iff `pasteboardHasPastable`.
  - `paste` passes `onto: nil`, so the editor uses the current page or board, with `at: nil`.
  - A text view that is first responder is earlier in the chain, so text editing keeps its own handling (Review Focus 4). Do not add anything to `RichTextView`.
- [ ] **Step 2: Give the canvases `copy(_:)` and `cut(_:)`**, calling the editor, and keep their `paste(_:)`. The page canvas keeps passing its own `pageID`. The whiteboard keeps its viewport-centre point. They also need `validateMenuItem`, with the same rules as step 1.
- [ ] **Step 3: Focus the canvas in `TabViewHost.show()`** when a notebook tab is shown with no saved focus, or when the window's first responder is the window or nil. Make the visible canvas first responder: the page canvas of the current page, or the whiteboard view. Do not steal focus from a text field that already has it.
- [ ] **Step 4: Add the SNAP scene `clipboard`.** It sets `editor.pasteboard = NSPasteboard(name: .init("inknote-snap-\(UUID())"))` on every editor it uses. Then:
  1. Draw or seed strokes, a text box and an image on page 1 of notebook A, and lasso-select them.
  2. Send `copy:` through `NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)` **without clicking the canvas first**, so the scene proves the focus and routing fix.
  3. Paste on page 2. Log `SNAP clipboard page2 count=… ids-fresh=…`.
  4. Paste into a whiteboard B. Log `SNAP clipboard board count=…`.
  5. Put plain text plus PDF on the snap pasteboard and paste it. Log `SNAP clipboard text kind=text`.
  6. Capture `clipboard-page.png` and `clipboard-board.png`.

  Use INKNOTE_LIBRARY_ROOT under the scratchpad, as the existing scenes do.
- [ ] **Step 5:** `swift build > $LOG 2>&1`, expecting 0 warnings. Then run the SNAP `clipboard` scene and check the log lines and PNGs. Re-run the Task 1 filtered tests.
- [ ] **Step 6:** Commit: `feat(clipboard): Edit menu cut/copy/paste work without clicking the canvas; canvas gets focus when a notebook tab shows`.
