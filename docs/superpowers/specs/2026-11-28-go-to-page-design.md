# Go to page N from the page pill

Agreed with the user on 2026-11-28 ("Ok"). Small change.

## Why

Today the only ways to move between pages are the ‹ › chevrons on the page pill and the thumbnails in the sidebar. In a long notebook (an imported PDF with hundreds of pages) reaching page 140 means a lot of clicking or scrolling. The user wants to click the page number and type the page to go to.

## Scope

The user asked for this one thing only ("Bấm vào viên số trang "1 / 1" để gõ số trang cần tới. Chỉ cần cái này thôi nhé"). Bookmarks, a TOC from the PDF outline, and page links are dropped.

## Behaviour

- Clicking the current page number in the page pill ("3 / 12", bottom centre, notebooks only) turns the "3" into a text field with the current number selected, so typing replaces it. The "/ 12" and both chevrons stay. The pill keeps its size.
- **Enter** goes to the typed page through the existing `NotebookEditor.goToPage(_:)`. A number out of range goes to the nearest valid page: 0 goes to page 1, 99 in a 12-page notebook goes to page 12.
- **Esc**, clicking elsewhere (the field losing focus), or Enter on an empty field cancels and keeps the current page.
- The field accepts digits only.
- The page number shows the system help text "Bấm để tới trang…", like other buttons.
- Whiteboards have no page pill, so nothing changes there.

## Approaches

- **Inline field in the pill (picked).** No new window or popover, stays where the eye already is.
- A "Go to page" sheet or popover from a menu command was not considered worth it: more chrome for a single number.

## Decisions made by Claude

- Parsing and clamping live in InkNoteCore as a pure function with unit tests; the view only calls it.
- While the field is being edited, typed digits must not reach the canvas's tool shortcuts (the field is first responder, so the canvas does not see them).
- A SNAP image of the pill while editing.

## Left to the builder

- The exact field width and look (match `Theme.Fonts.number`, plain field, no bezel), and a sensible cap on typed length.
