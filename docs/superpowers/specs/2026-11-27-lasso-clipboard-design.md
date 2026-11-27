# Lasso cut, copy and paste (⌘X / ⌘C / ⌘V)

Approved by the user on 2026-11-27. The user also reported that pasting text copied from another app currently does nothing, and asked for that to be fixed as part of this work.

## Why

Roadmap group 2, part 1. Lasso can already select strokes, images and text boxes on one page or board, and it can duplicate (⌘D) and delete them. It cannot copy or move them to another page, another notebook or a whiteboard. ⌘V today only pastes files, images and plain text from other apps, and the plain-text case is broken (see "Known bug").

## Goals

- **⌘C copies the lasso selection** to the general pasteboard in a private InkNote format. The format carries:
  - the strokes;
  - the elements: text boxes, and images with **their bytes embedded**;
  - the source notebook id and page id, and the selection's bounding box.
- The same copy also writes a **PNG of the selection**, with a transparent background and rendered at 2x, so that pasting into other apps (Messages, Notes, Mail) works.
- **⌘X** copies, then deletes the selection. One ⌘Z restores it.
- **⌘V** chooses what to paste in this order:
  1. If the pasteboard holds InkNote content, paste that.
  2. Otherwise, keep today's behaviour: files, then images, then text. Text must actually work.
- **Where pasted content goes:**
  - **Notebook page, different page from the source:** same coordinates as in the source.
  - **Notebook page, same page:** offset by 16 pt × the number of consecutive pastes, like ⌘D.
  - **Whiteboard:** centred in the current viewport. Repeated pastes are offset by 16 pt × n, so they don't stack exactly. (Builder's call: the editor knows only the viewport centre, not its rect, so "source still visible" can't be tested reliably.)
  - **On a page,** the pasted group is shifted inside the page bounds when it would spill out. It is not scaled.
- **After paste:** the tool switches to lasso and the pasted items are selected. All pasted items carry new ids. The paste is one undo step.
- **Works across** pages, notebooks and whiteboards, in both directions, including when the source notebook has been closed or trashed. That is why the image bytes travel in the pasteboard.
- **The Edit menu's Cắt / Sao chép / Dán items** act on the lasso selection when a canvas has focus. They are disabled when there is nothing to cut or copy. While a text box is being edited, the text view keeps its own text cut, copy and paste.
- **Known bug: plain-text paste does nothing today.** Find the root cause and fix it in this work.

## Non-goals

- No new buttons in the lasso options bar. It is already at its width limit in a 1024 pt window.
- Pasting InkNote content into other apps as editable ink. Other apps get only the PNG.
- Paste between two running InkNote instances with different pasteboard formats or versions. The format is versioned, and an unknown version is ignored.
- Lasso resize and rotate (part 2 of group 2).

## Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published, no dependencies.
- UI strings are in Vietnamese.
- Core logic goes in InkNoteCore with unit tests: encode and decode, placement, id remapping, image asset import, and the undo step. Use a private named pasteboard in tests and never `NSPasteboard.general`.
- Test only the changed parts, and run the full suite only at the end.
- Never write to the user's real library in SNAP or tests.

## Approaches

1. **Self-contained private pasteboard type plus a PNG representation.** Chosen. It survives the source being closed or deleted, it works across windows and notebooks, and other apps get a picture.
2. **A reference to the source (notebook id plus selected ids), resolved at paste time.** Rejected. It breaks when the source is closed, trashed or edited between copy and paste.
3. **PNG only.** Rejected. Pasting back into InkNote would lose editable strokes and text.

## Left to the builder

- The exact pasteboard type identifier and the JSON shape, which must be versioned.
- How the PNG is rendered. Reuse PageRenderer on a temporary page that holds only the selection.
- How the "consecutive paste" offset counter resets. A reasonable rule: reset on a new copy, or when pasting onto a different page.
