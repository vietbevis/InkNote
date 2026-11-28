# Drop files to create notebooks / whiteboards; Dock "New Window"

## Intent
Drag a file from Finder onto the library or onto InkNote's Dock icon and get a ready-to-use notebook or whiteboard
from it, opened immediately. Right-click the Dock icon to open a new window.

## Goals
- Drop on the library's main area (card grid / empty state) creates items from the dropped files.
- Drop on the Dock icon (app running or not) does the same.
- Type rule (user's pick): **PDF / Word / RTF / TXT / MD / HTML → notebook** (existing
  `LibraryStore.createNotebook(fromDocument:)`); **images → whiteboard**.
- Dock right-click menu gains **"Cửa sổ mới"** (macOS lists open windows itself).

## Non-goals
- No dialog asking notebook vs whiteboard; no way to make a whiteboard from a PDF via drop.
- No drop targets on the sidebar; no "Sổ tay mới"/"Bảng trắng mới" in the Dock menu.
- Dropping onto an open notebook/whiteboard keeps its current behaviour (insert into it).

## Approaches
1. **Build the whiteboard with images on disk, then open it (chosen).** New
   `LibraryStore.createWhiteboard(fromImages:)` mirroring `createNotebook(fromDocument:)`: import each image into the
   board's assets, lay them out in a column, write, reload. Opens already populated; independent of an open editor
   (works at launch from the Dock); unit-testable in InkNoteCore.
2. Create a blank board, open it, wait for the editor, then call `insertDocumentsAsImages`. Reuses code but races the
   editor load, shows an empty board first, and leaves the import as an undo step. Rejected.

## Behaviour
- **Multiple files in one drop:** each document → its own notebook; all images in the drop → **one** whiteboard,
  titled after the first image's file name. Images stacked in one column (gap 24 pt, like `insertDocumentsAsImages`),
  each scaled down to fit 800×800 (the whiteboard insert limit).
- **Where items open:** library drop → first item opens in that library tab (same as the "Nhập" button,
  `targetTab(for:)`), the rest in new tabs to its right. Dock drop → new tab(s) in the front window; no window → a new
  window.
- **Busy / errors:** library task running → refuse with the existing busy message. Unsupported types are skipped and
  reported; per-file import failures are collected and shown in one message on the target tab. Work runs as a library
  task (busy overlay) like the current import.
- **Launch from Dock drop:** files that arrive before the first window exists are queued and handled after
  `applicationDidFinishLaunching` creates the window.

## Constraints
- `Resources/Info.plist` needs `CFBundleDocumentTypes` (role Viewer) for pdf, images, rtf/rtfd, plain text, html,
  docx/doc/odt, md — side effect: InkNote appears in Finder's "Open With".
- Classification reuses `DocumentImporter.allowedTypes` / UTType conformance (`.image` → whiteboard).
- Library drop overlay: highlight the drop area while a supported file is dragged over it.

## Left to the builder
Exact highlight styling (use Theme accent), queuing mechanism for launch-time opens, test coverage shape for
`createWhiteboard(fromImages:)` and the classifier.
