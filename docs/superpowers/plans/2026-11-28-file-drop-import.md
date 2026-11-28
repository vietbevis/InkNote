# File Drop Import + Dock "New Window" Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dropping files on the library or the Dock icon creates notebooks (documents) / one whiteboard (images) and opens them; the Dock menu gets "Cửa sổ mới".

**Architecture:** Core gets a pure classifier (`DocumentImporter.classifyDrop`) and `LibraryStore.createWhiteboard(fromImages:)` that writes a populated board to disk. The app layer adds one entry point, `WindowManager.importDroppedFiles(_:from:)`, called from a SwiftUI drop destination on `LibraryView` and from `AppDelegate.application(_:open:)`; `Info.plist` declares document types so the Dock accepts drops.

**Tech Stack:** Swift 5.9 SPM, macOS 14, AppKit + SwiftUI, XCTest (`swift test`).

**Spec:** `docs/superpowers/specs/2026-11-28-file-drop-import-design.md`

## Global Constraints

- Images (UTType conforms to `.image`) → whiteboard; other `DocumentImporter.allowedTypes` (pdf, rtf/rtfd, plain text, html, docx/doc/odt, md/markdown) → notebook.
- All images of one drop → **one** whiteboard titled after the first readable image's file name (no extension); each document → its own notebook.
- Board layout: one column at x = 0 starting y = 0, gap 24 pt, each image scaled by `min(1, 800/w, 800/h)`.
- UI copy is Vietnamese; reuse `ImportError` messages; failure list format `"Không nhập được:\n" + lines` with lines `"• <file name>: <message>"` (same as `insertDocumentsAsImages`).
- Library busy → `refuseIfLibraryBusy` (existing message); import runs as a library task with message `"Đang nhập tài liệu…"`.
- Dock menu item title: `"Cửa sổ mới"`.
- Commit to `main` and push (project workflow); no PR.

## Review Focus

1. Launching the app by dropping a file on the Dock icon (app not running): the file must open after the first window exists, not be lost — Task 4 queues it; Task 5 verifies with `open -a`.
2. Drop of a mix (2 PDFs + 3 images + a `.zip`): 2 notebooks + 1 board are created and opened, the zip is reported, nothing silently dropped — Task 1 test `testClassifyMixedDrop`, Task 3 behaviour, Task 5 manual check.
3. Drop while a library task is running (e.g. during a previous import): refused with the busy message, no partial items — Task 3 guard; Task 5 manual check.
4. Some images unreadable (corrupt `.png`) in a drop: board is still made from the readable ones and the bad file is reported; all unreadable → error, no empty board or orphan folder left on disk — Task 2 tests `testWhiteboardFromImagesSkipsUnreadable`, `testWhiteboardFromImagesAllUnreadableLeavesNothing`.
5. Very large image (e.g. 4000×3000): appears scaled to fit 800×800, not huge — Task 2 test `testWhiteboardFromImagesLayout`.

---

### Task 1: Classify dropped files

**Files:**
- Modify: `Sources/InkNoteCore/Import/DocumentImporter.swift`
- Test: `Tests/InkNoteCoreTests/ImporterTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct DropClassification: Equatable, Sendable {
      public var documents: [URL]    // → one notebook each, input order kept
      public var images: [URL]       // → one whiteboard, input order kept
      public var unsupported: [URL]
  }
  extension DocumentImporter { public static func classifyDrop(_ urls: [URL]) -> DropClassification }
  ```

- [ ] **Step 1: Write failing tests** in `ImporterTests.swift`:
  - `testClassifyMixedDrop`: input `[a.pdf, b.PNG, c.docx, d.zip, e.jpg, f.md]` → documents `[a.pdf, c.docx, f.md]`, images `[b.PNG, e.jpg]`, unsupported `[d.zip]`.
  - `testClassifyDirectoryIsUnsupported`: a real temp directory URL → unsupported.
  - Use `URL(fileURLWithPath: "/tmp/x/a.pdf")` etc. (classification is by extension; files need not exist except the directory case).
- [ ] **Step 2: Run** `swift test --filter ImporterTests 2>&1 | tail -20` → FAIL (`classifyDrop` not defined).
- [ ] **Step 3: Implement** `classifyDrop`: directory (`hasDirectoryPath` or `isDirectoryKey`) → unsupported; UTType from lowercased extension; conforms to `.image` → images; conforms to any of `allowedTypes` → documents; else unsupported.
- [ ] **Step 4: Run** `swift test --filter ImporterTests 2>&1 | tail -5` → PASS.
- [ ] **Step 5: Commit** `feat(import): classify dropped files into documents / images`.

### Task 2: `LibraryStore.createWhiteboard(fromImages:)`

**Files:**
- Modify: `Sources/InkNoteCore/Storage/LibraryStore.swift` (next to `createNotebook(fromDocument:)`, ~line 125)
- Test: `Tests/InkNoteCoreTests/LibraryStoreTests.swift`

**Interfaces:**
- Consumes: `AssetStore.importFile(_:) throws -> String`, `Page.whiteboardNominalSize`, `PageElement(frame:content: .image(asset:))`, `NotebookIO.write`, `PageRenderer.thumbnailPNG`.
- Produces:
  ```swift
  public struct ImageBoardImport: Sendable { public let id: UUID; public let unreadable: [URL] }
  public func createWhiteboard(fromImages urls: [URL]) async throws -> ImageBoardImport
  ```
  Throws `ImportError.unreadable` when no image is readable (and `ImportError.empty` for `[]`).

- [ ] **Step 1: Write failing tests** (use `Fixtures.png(width:height:)`, `LibraryStore(root: tempDir("lib"), moveToTrash: false)`):
  - `testWhiteboardFromImagesLayout`: images 400×300 then 4000×3000 named `"Ảnh 1.png"`, `"b.png"` → `lib.load(id)`: `kind == .whiteboard`, `title == "Ảnh 1"`, one page with 2 image elements; frames `(0,0,400,300)` and `(0,324,800,600)`; both asset files exist in the board's assets; `unreadable.isEmpty`; `lib.notebooks` contains `id`.
  - `testWhiteboardFromImagesSkipsUnreadable`: `[bad.png (random bytes), ok.png]` → 1 element, title `"ok"`, `unreadable == [bad.png]`, no extra files in assets beyond the one image.
  - `testWhiteboardFromImagesAllUnreadableLeavesNothing`: `[bad.png]` → throws `ImportError.unreadable`; library root entries unchanged (pattern from `ImportFailureTests.entries`).
- [ ] **Step 2: Run** `swift test --filter LibraryStoreTests 2>&1 | tail -20` → FAIL (not defined).
- [ ] **Step 3: Implement** mirroring `createNotebook(fromDocument:)`: create folder; off main (`Task.detached`) read each image size with `NSImage(contentsOf:)` (nil → unreadable) and `importFile`; build page `Page(size: Page.whiteboardNominalSize, background: .paper(.dotted), paperColor: .white)` with elements per Global Constraints layout; `Notebook(..., kind: .whiteboard)`; write with thumbnail; on any throw remove the folder; `reload()`.
- [ ] **Step 4: Run** `swift test --filter LibraryStoreTests 2>&1 | tail -5` → PASS.
- [ ] **Step 5: Commit** `feat(library): create a whiteboard from dropped images`.

### Task 3: `WindowManager.importDroppedFiles` + library drop target

**Files:**
- Modify: `Sources/InkNote/Windows/WindowManager.swift` (MARK "Tác vụ thư viện", after `importDocument(from:)`)
- Modify: `Sources/InkNote/Views/LibraryView.swift`

**Interfaces:**
- Consumes: Task 1 `classifyDrop`, Task 2 `createWhiteboard(fromImages:)`, existing `createNotebook(fromDocument:)`, `targetTab(for:)`, `open(_:in:)`, `refuseIfLibraryBusy`, `ensureFront()`, `controller(containing:)`.
- Produces: `func importDroppedFiles(_ urls: [URL], from tab: TabModel?)` — `tab == nil` means "from the Dock".

- [ ] **Step 1: Implement `importDroppedFiles`**:
  - Source tab: `tab ?? ensureFront().selectedTab`; if `tab == nil` open targets start with a new `TabModel` inserted via `ensureFront().insertTabAfterSelected`; otherwise first target is `targetTab(for: tab)`.
  - Classify; nothing importable → set error on source tab listing unsupported (`ImportError.unsupported(name)` text) and return. `refuseIfLibraryBusy` → return.
  - Set `libraryBusy = LibraryBusy(message: "Đang nhập tài liệu…", tab: source.id)`; in a `Task` (`defer { libraryBusy = nil }`): create notebooks for each document in order, then the board if any images; collect failures (per-file messages + board `unreadable` + unsupported) in the Global Constraints format.
  - Open created ids in order: first in the first target; each next in `targetTab(for: previousTarget)` (previous is no longer a library tab once `open` starts, so this yields a new tab to its right). Recompute targets after `await` as `importDocument` does (source tab may be gone → `ensureFront()`).
  - Failures non-empty → `errorMessage` on the last opened tab (or source tab if none opened).
- [ ] **Step 2: Add the drop target in `LibraryView`**: on the main `VStack` (header + grid), `.dropDestination(for: URL.self) { urls, _ in manager.importDroppedFiles(urls, from: tab); return !urls.isEmpty } isTargeted: { dropTargeted = $0 }` with `@State private var dropTargeted = false`; overlay when targeted: `RoundedRectangle(cornerRadius: Theme.Radius.md)` stroked `Theme.accent` 2 pt with `Theme.accentSoft` fill at low opacity, inset 8, `allowsHitTesting(false)`. (Check `Theme.Radius` has `md`; else use the nearest existing radius.)
- [ ] **Step 3: Build** `swift build 2>&1 | grep -E "error|warning: unre|Compiling|Build complete" | tail -5` → `Build complete`.
- [ ] **Step 4: Commit** `feat(library): drop files on the library to create notebooks / a whiteboard`.

### Task 4: Dock drop + Dock menu

**Files:**
- Modify: `Resources/Info.plist`
- Modify: `Sources/InkNote/App/InkNoteApp.swift` (`AppDelegate`)

**Interfaces:**
- Consumes: Task 3 `importDroppedFiles(_:from: nil)`, `WindowManager.newWindow(cascadeFrom:)`, `manager.front`.

- [ ] **Step 1: `Info.plist`** — add `CFBundleDocumentTypes`: one dict, `CFBundleTypeName` "Tài liệu", `CFBundleTypeRole` Viewer, `LSHandlerRank` Alternate (never become default app), `LSItemContentTypes`: `com.adobe.pdf`, `public.image`, `public.rtf`, `com.apple.rtfd`, `public.plain-text`, `public.html`, `org.openxmlformats.wordprocessingml.document`, `com.microsoft.word.doc`, `org.oasis-open.opendocument.text`, `net.daringfireball.markdown`. Validate: `plutil -lint Resources/Info.plist` → OK.
- [ ] **Step 2: `AppDelegate.application(_ application: NSApplication, open urls: [URL])`** — if `WindowManager.shared.windows.isEmpty` (launch not finished) append to `private var pendingOpen: [URL]`; else `importDroppedFiles(urls, from: nil)`. In `applicationDidFinishLaunching`, right after `manager.newWindow()`, flush `pendingOpen` the same way. Activate the app (`NSApp.activate`) on open.
- [ ] **Step 3: `applicationDockMenu(_:) -> NSMenu?`** — menu with one item "Cửa sổ mới", target `self`, `@objc func dockNewWindow(_:)` → `manager.newWindow(cascadeFrom: manager.front)` then bring it front (match the existing "Cửa sổ mới" command in `InkNoteCommands`).
- [ ] **Step 4: Build** as Task 3 Step 3 → `Build complete`.
- [ ] **Step 5: Commit** `feat(app): open dropped files from the Dock; Dock menu "Cửa sổ mới"`.

### Task 5: End-to-end verification

- [ ] **Step 1:** `swift test > <scratch>/test.log 2>&1; tail -3 <scratch>/test.log` → all tests pass (`<scratch>` = session scratchpad dir).
- [ ] **Step 2:** `./build_app.sh > <scratch>/build.log 2>&1 && tail -1` → `✓ Xong`; register with Launch Services: `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f build/InkNote.app`.
- [ ] **Step 3: Cold launch (Review Focus 1):** quit InkNote; `open -a build/InkNote.app <scratch>/a.pdf` → app launches with library tab + a tab with notebook "a".
- [ ] **Step 4: Running app, mixed (Review Focus 2):** `open -a build/InkNote.app a.pdf b.pdf x.png y.jpg z.zip` → note: `open` delivers only declared types, so the zip check is done via library drop in Step 5; expect notebooks "a", "b" and board "x" (2 images) in new tabs.
- [ ] **Step 5: Manual (user):** drag the mixed set onto the library → highlight shows, items created, zip reported; drag during an import → busy message; right-click Dock icon → "Cửa sổ mới" opens a window.
- [ ] **Step 6:** `git push`.
