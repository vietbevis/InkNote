# In-app trash ("Đã xoá gần đây") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deleting a notebook moves it into an in-app trash: a sidebar section where it can be restored or purged, and where it purges itself after 30 days.

**Architecture:** `LibraryStore.delete` moves `<root>/<uuid>/` to `<root>/.trash/<uuid>/` and writes `deleted.json` there. `reload()` lists the live notebooks and the trashed ones in separate published lists. `LibrarySection.trash` is a new sidebar section whose grid reads `library.trashed` instead of `library.notebooks`. `WindowManager` owns the user actions (trash, restore, purge, empty) and the purge that runs at launch and then once a day.

**Tech Stack:** Swift 5.9, SwiftPM, SwiftUI + AppKit, macOS 14, XCTest. No dependencies.

**Spec:** docs/superpowers/specs/2026-11-27-in-app-trash-design.md

## Global Constraints

- Platform: macOS 14, Swift 5.9, SwiftPM, no dependencies. Use `ObservableObject`/`@Published`, never `@Observable`.
- Layout on disk: a trashed notebook lives at `<library root>/.trash/<uuid>/`, with `deleted.json` = `{"deletedAt": <Date, JSONEncoder default>}`. `.trash/` is created lazily, on the first delete. Two existing tests assert that the library root is empty (`LibraryStoreTests.testCreateNotebookFromBadDocumentCleansUp` and `AsyncLibraryIOTests.testDuplicateFailureLeavesNoPartialCopy` in FinalReviewTests.swift).
- Retention: a trashed notebook is purged when `now.timeIntervalSince(deletedAt) >= 30 * 24 * 3600`. The boundary is inclusive: exactly 30 days is purged.
- `now` is injectable. Every time-dependent API takes `now: Date = Date()` as a parameter, the same way `LibraryFilter` already does.
- `moveToTrash` semantics change: `LibraryStore(moveToTrash:)` now applies only to purges (Xoá vĩnh viễn, Dọn sạch, auto-purge). `true` sends the folder to the macOS Trash with `trashItem`. `false` (tests, SNAP) removes it outright. `delete` always moves into `.trash/`, whatever the flag. Update the doc comment on `init`.
- UI strings, exact (Vietnamese; the curly quotes are part of the string):

| Where | String |
|---|---|
| Sidebar row, header title | `Đã xoá gần đây` |
| Header subtitle | `Trống` when the count is 0, otherwise `"\(n) mục · tự xoá sau 30 ngày"` |
| Header button | `Dọn sạch` |
| Card badge | `"còn \(n) ngày"` |
| Trash card menu and accessibility actions | `Khôi phục`, `Xoá vĩnh viễn` |
| Live card menu item (was `Xoá…`, and asks nothing now) | `Xoá` |
| Xoá vĩnh viễn dialog | title `"Xoá vĩnh viễn “\(title)”?"`, button `Xoá vĩnh viễn` (destructive), message `Sổ sẽ rời InkNote và được chuyển vào Thùng rác của macOS.` |
| Dọn sạch dialog | title `Dọn sạch Đã xoá gần đây?`, button `Dọn sạch` (destructive), message `"\(n) mục sẽ rời InkNote và được chuyển vào Thùng rác của macOS."` |
| Empty state | title `Không có sổ nào vừa xoá`, message `Sổ tay và bảng trắng bạn xoá sẽ nằm ở đây 30 ngày, sau đó tự chuyển vào Thùng rác của macOS.`, no buttons |
| Errors (`tab.errorMessage`) | `"Không xoá được “\(title)”."` · `"Không khôi phục được “\(title)”: thư viện đã có một sổ cùng mã."` · `"Không khôi phục được “\(title)”."` · `"Không xoá vĩnh viễn được “\(title)”."` · `"Không dọn sạch được \(n) mục."` · plus the existing `CardMenuItems.openHint` and `WindowManager.libraryBusyMessage` |

  An empty title shows as `TabModel.untitled`, as `duplicate` already does.
- Tests: test only this feature, with `TEST LibraryStoreTests`, `TEST LibraryFilterTests` and `TEST RecentlyClosedStoreTests`, plus SNAP scene `trash`. Run the full suite once, at the end of Task 3.
- Commands:
  - `S=/private/tmp/claude-501/-Volumes-Data-Documents-InkNote/89ced170-ceaa-4f91-90b2-08ca8e53ba95/scratchpad`
  - BUILD = `swift build --build-tests > $S/build.log 2>&1; tail -5 $S/build.log`
  - TEST X = `swift test --skip-build --filter X > $S/test.log 2>&1; tail -15 $S/test.log`
  - SNAP = `[ -d $S/samplelib ] || .build/debug/InkNote --generate-samples $S/samplelib > $S/samples.log 2>&1; rm -rf $S/snap; env INKNOTE_LIBRARY_ROOT=$S/samplelib INKNOTE_SNAPSHOT_DIR=$S/snap INKNOTE_SNAPSHOT_ONLY=trash .build/debug/InkNote > $S/snap.log 2>&1; ls $S/snap; grep -E '^(TRASH|PROBE)' $S/snap.log | tail -40`
  - Never run two builds, or a build and a SNAP, at once.
- Commits: one per task, conventional (`feat(trash): …`). Use explicit paths, no attribution lines, and never `.codegraph/`.

## Review Focus

1. **Deleting a notebook that is open, or open in another window (or still loading).** Expected: nothing moves, and the deleting tab shows `Đang mở — đóng sổ trước`. `OpenNotebookRegistry` is shared by every window and claims the notebook before the load finishes, so `WindowManager.trash` re-checks `registry.owner(of:)` at the moment it acts, not only when the menu was built. Pinned by SNAP step `delete-open` (Task 2).
2. **Restoring when `<root>/<uuid>/` already exists**, for example when the user copied the folder back from the macOS Trash by hand. Expected: no overwrite and no merge. The trashed copy stays in the trash, `restore` returns `.alreadyInLibrary`, and the tab shows the "thư viện đã có một sổ cùng mã" message. Pinned by `testRestoreRefusesWhenLibraryHasSameID` (Task 1).
3. **A corrupt or missing `deleted.json`.** Expected: the notebook is still listed in the trash, and its deletion date is the trashed folder's modification date. `delete` sets that date to `now` explicitly, because moving a directory does not reliably update its own modification date; without that, the fallback would use the last-edit date and could purge at once. Pinned by `testMissingDeletedFileUsesFolderModificationDate` and `testCorruptDeletedFileUsesFolderModificationDate` (Task 1).
4. **The purge runs while the library is busy** (a rename, duplicate, import or create is running). Expected: the purge skips and retries 60 s later. A purge calls `reload()`, which could list a folder that a running duplicate has only half copied. User actions in the trash are refused with `libraryBusyMessage`, like every other library change. Pinned by SNAP step `purge-busy` (Task 3).
5. **A recently-closed entry that points at a trashed notebook.** Expected: trashing removes the entry. Each purge pass, the launch one included, also removes entries for any notebook in the trash, which covers entries left over from a crash. If one is still clicked, `reopenClosed` already shows `Sổ này không còn trong thư viện.`, because a trashed notebook is not in `library.notebooks`. Pinned by SNAP step `recent` (Task 2), `testRemoveNotebooksDropsThoseAndSavesOnce` and SNAP step `recent-prune` (Task 3).

---

### Task 1: Core trash store, restore and purge

**Files:**
- Create: `Sources/InkNoteCore/Storage/LibraryTrash.swift`
- Modify: `Sources/InkNoteCore/Storage/LibraryStore.swift` (the `init` doc comment, `reload()` and `delete(_:)`, plus the new members)
- Test: `Tests/InkNoteCoreTests/LibraryStoreTests.swift`

**Interfaces:**
- Consumes: `NotebookIO.readMeta(from:)` and `NotebookIO.read(from:)`, using the same meta fallback that `reload()` uses for live folders.
- Produces:

```swift
// LibraryTrash.swift
public struct TrashedNotebook: Identifiable, Hashable, Sendable {
    public var meta: NotebookMeta
    public var deletedAt: Date
    public var id: UUID { meta.id }
    public init(meta: NotebookMeta, deletedAt: Date)
    /// "còn N ngày": ceil((retention − age) / 1 day), clamped to 1...30.
    public func daysLeft(now: Date = Date()) -> Int
    /// now − deletedAt >= LibraryTrash.retention
    public func isExpired(now: Date = Date()) -> Bool
}
public enum LibraryTrash {
    public static let folderName = ".trash"
    public static let deletedFile = "deleted.json"
    public static let retentionDays = 30
    public static let retention: TimeInterval = 30 * 24 * 3600
}
public enum TrashRestoreResult: Equatable, Sendable { case restored, alreadyInLibrary, failed }

// LibraryStore
@Published public private(set) var trashed: [TrashedNotebook]   // newest deletion first, ties by id
public var trashRoot: URL                                       // root/.trash
public func trashFolder(for id: UUID) -> URL
public func trashThumbnailURL(for id: UUID) -> URL
@discardableResult public func delete(_ id: UUID, now: Date = Date()) -> Bool
@discardableResult public func restore(_ id: UUID) -> TrashRestoreResult
@discardableResult public func purge(_ id: UUID) -> Bool
@discardableResult public func emptyTrash() -> Int            // number purged
@discardableResult public func purgeExpired(now: Date = Date()) -> [UUID]
```

Behavior that the signatures leave open:
- `delete`:
  1. Create `trashRoot` if it is missing.
  2. If `trashFolder(for:)` already exists (a stale copy), purge it first.
  3. `moveItem` the live folder there.
  4. `setAttributes([.modificationDate: now])` on the moved folder.
  5. Write `deleted.json` atomically.
  6. `reload()`.

  If the live folder is missing or the move fails, return `false` and change nothing.
- `restore`:
  - If `folder(for:)` already exists, return `.alreadyInLibrary` and touch nothing.
  - Otherwise `moveItem` the folder back, remove `deleted.json` from it (`try?`) and `reload()`.
  - A missing trash folder or a failed move returns `.failed`.
  - `meta.json` is untouched, so `modified` keeps its original value.
- `purge`: `trashItem` when `moveToTrash` is true, `removeItem` when it is false. If the trash folder is already gone, return `true` (a timer may have purged it while a dialog was open). Then `reload()`.
- `emptyTrash` and `purgeExpired` purge their items, then `reload()` once.
- `reload()` also scans `trashRoot`, reading only folders whose names are UUIDs. Folders with no readable meta are skipped. The deletion date is decoded from `deleted.json`; if that fails, it is the folder's `.contentModificationDateKey`.

- [ ] **Step 1: Write the failing tests** in `LibraryStoreTests`. Every test uses `makeStore()` (`moveToTrash: false`), with `let now = Date(timeIntervalSinceReferenceDate: 800_000_000)` and `let day: TimeInterval = 86_400`.
  - `testDelete` (replaces the existing test): create X and Y, then `XCTAssertTrue(store.delete(x, now: now))`. Then:
    - `store.notebooks.map(\.id) == [y]` and `store.trashed.map(\.id) == [x]`.
    - `store.trashed[0].deletedAt == now`, and `store.trashed[0].meta.title == "X"`.
    - The live folder is gone, and `trashFolder(for: x)` exists.
    - `deleted.json` decodes to `now`.
  - `testDeleteMissingNotebookReturnsFalse`: `XCTAssertFalse(store.delete(UUID(), now: now))`, `trashed` is empty, and `trashRoot` does not exist.
  - `testTrashSurvivesReload`: delete X with `now`. A new `LibraryStore(root: store.root, moveToTrash: false)` shows `trashed.map(\.id) == [x]`, the same `deletedAt`, the same `meta.kind`, and an empty `notebooks`.
  - `testRestoreBringsBackWithOriginalModifiedDate`: save `modified` from `store.notebooks`, delete, then:
    - `restore(x) == .restored`.
    - `store.notebooks.first { $0.id == x }?.modified == modified`.
    - `trashed` is empty, the trash folder is gone, and `<folder(for: x)>/deleted.json` does not exist.
  - `testRestoreRefusesWhenLibraryHasSameID`: delete X, then `copyItem(trashFolder(for: x) → folder(for: x))`. Then:
    - `restore(x) == .alreadyInLibrary`.
    - `trashed.map(\.id) == [x]`, and the trash folder still exists.
  - `testRestoreOfUnknownIDFails`: `restore(UUID()) == .failed`.
  - `testPurgeRemovesOutright`: delete X and Y, then `XCTAssertTrue(purge(x))`. Then `trashed.map(\.id) == [y]`, `trashFolder(for: x)` is gone, and a second `purge(x)` also returns `true`.
  - `testEmptyTrashPurgesEverythingAndKeepsLiveNotebooks`: create X, Y and Z, delete X and Y. Then `emptyTrash() == 2`, `trashed` is empty, and `notebooks.map(\.id) == [z]`.
  - `testPurgeExpiredBoundaryIsThirtyDaysInclusive`: delete A at `now - 30*day`, B at `now - 30*day + 60` and C at `now - 31*day`. Then:
    - `Set(purgeExpired(now: now)) == [a, c]`.
    - `trashed.map(\.id) == [b]`.
  - `testMissingDeletedFileUsesFolderModificationDate`: delete X with `now`, remove `deleted.json`, then set the folder's `.modificationDate` to `now - 40*day` (after the remove). After `reload()`:
    - `trashed[0].deletedAt` is within 1 s of `now - 40*day`.
    - `purgeExpired(now: now) == [x]`.
  - `testCorruptDeletedFileUsesFolderModificationDate`: write `Data("{oops".utf8)` to `deleted.json` first, then set the folder's modification date to `now - 5*day`. After `reload()`:
    - `deletedAt` is within 1 s of `now - 5*day`.
    - `purgeExpired(now: now)` is empty, and `trashed.count == 1`.
  - `testDeleteReplacesStaleTrashedCopy`: create X, then `copyItem(folder(for: x) → trashFolder(for: x))` after creating `trashRoot`. Then `delete(x, now: now)` is true, `trashed.count == 1`, and `trashed[0].deletedAt == now`.
  - `testDaysLeftCountsDownFromThirty`: with `t = TrashedNotebook(meta: m, deletedAt: now)`:
    - `daysLeft(now:)` at `now` → 30, `+0.5*day` → 30, `+day` → 29, `+29.5*day` → 1, `+30*day` → 1, and `-2*day` (clock skew) → 30.
    - `isExpired(now: now + 30*day) == true` and `isExpired(now: now + 30*day - 1) == false`.
- [ ] **Step 2: Run BUILD.** Expected: it fails with `value of type 'LibraryStore' has no member 'trashed'` (and similar errors).
- [ ] **Step 3: Implement** `LibraryTrash.swift` and the `LibraryStore` members above. Update the `init` doc comment for `moveToTrash` with the new meaning from Global Constraints.
- [ ] **Step 4: Run BUILD, then TEST LibraryStoreTests.** Expected: all pass, including the unchanged `testCreateNotebookFromBadDocumentCleansUp`, which shows that `.trash` is not created eagerly. Then run TEST AsyncLibraryIOTests/testDuplicateFailureLeavesNoPartialCopy: it passes.
- [ ] **Step 5: Commit** `feat(trash): deleted notebooks move to an in-app trash and purge after 30 days`, with the paths `Sources/InkNoteCore/Storage/LibraryTrash.swift`, `Sources/InkNoteCore/Storage/LibraryStore.swift` and `Tests/InkNoteCoreTests/LibraryStoreTests.swift`.

### Task 2: "Đã xoá gần đây" section, card actions and header

**Files:**
- Modify Core: `Sources/InkNoteCore/Storage/LibraryFilter.swift` (adds `.trash`, the trash count and the trash search).
- Test: `Tests/InkNoteCoreTests/LibraryFilterTests.swift`.
- Modify UI:
  - `Sources/InkNote/Library/LibrarySection+UI.swift`: title, symbol, subtitle and `browsing`.
  - `Sources/InkNote/Library/LibrarySidebar.swift`: browsing rows, then a divider, then the trash row.
  - `Sources/InkNote/Library/LibraryHeader.swift`: in the trash section, hide the sort and Mới menus and show Dọn sạch.
  - `Sources/InkNote/Library/LibraryGrid.swift`: a generic grid, plus the `.trash` empty state.
  - `Sources/InkNote/Library/NotebookCard.swift`: extract `CardCover`; the menu item `Xoá…` becomes `Xoá`.
  - `Sources/InkNote/Views/LibraryView.swift`: the trash branch, the two dialogs, and removal of the old delete dialog.
  - `Sources/InkNote/Windows/WindowManager.swift`: the trash actions, and the SNAP library flag.
  - `Sources/InkNote/App/SnapshotDriver.swift`: scene `trash`.
- Create UI: `Sources/InkNote/Library/TrashCard.swift`.

**Interfaces:**
- Consumes: Task 1's `TrashedNotebook`, `TrashRestoreResult`, `LibraryStore.trashed`, `trashThumbnailURL(for:)`, `delete(_:now:)`, `restore(_:)`, `purge(_:)` and `emptyTrash()`.
- Produces:

```swift
// Core, LibraryFilter.swift
public enum LibrarySection { case all, notebooks, whiteboards, recent, trash }   // .trash last
// belongs(_, to: .trash, now:) == false: live notebooks are never in the trash.
public static func counts(_ metas: [NotebookMeta], trashCount: Int = 0, now: Date = Date()) -> [LibrarySection: Int]   // [.trash] = trashCount
public static func filterTrash(_ items: [TrashedNotebook], query: String) -> [TrashedNotebook]  // same tokens as search; deletedAt desc, ties by id
// LibraryIndex
public func counts(trashCount: Int = 0, now: Date = Date()) -> [LibrarySection: Int]

// UI
extension LibrarySection { static let browsing: [LibrarySection] = [.all, .notebooks, .whiteboards, .recent] }
struct CardCover: View { let meta: NotebookMeta; let thumbnailURL: URL; let version: Int; let lifted: Bool }
struct TrashCardActions { let restore: () -> Void; let purge: () -> Void; let isLibraryBusy: Bool }
struct TrashMenuItems: View { let actions: TrashCardActions }
struct TrashCard: View { let item: TrashedNotebook; let thumbnailURL: URL; let version: Int; let now: Date; let actions: TrashCardActions }
struct LibraryGrid<Item: Identifiable, Card: View>: View { let items: [Item]; @ViewBuilder let card: (Item) -> Card }
// LibraryHeader gains: let canEmptyTrash: Bool; let onEmptyTrash: () -> Void

// WindowManager
@discardableResult func trash(_ notebook: UUID, from tab: TabModel, now: Date = Date()) -> Bool
@discardableResult func restoreFromTrash(_ notebook: UUID, from tab: TabModel) -> Bool
@discardableResult func purgeFromTrash(_ notebook: UUID, from tab: TabModel) -> Bool
func emptyTrash(from tab: TabModel)
```

Behavior:
- `WindowManager.trash`:
  - Return `false` on `refuseIfLibraryBusy(tab)`.
  - Return `false` if `registry.owner(of:) != nil`, after setting `tab.errorMessage = CardMenuItems.openHint`.
  - Otherwise call `library.delete(_, now:)`. On success, call `recentlyClosed.remove(notebook:)`; on failure, show the delete error.
- `restoreFromTrash`, `purgeFromTrash` and `emptyTrash` are refused when the library is busy. They map each failure to its error string from Global Constraints and read titles from `library.trashed`.
- In `WindowManager.init`, under `#if DEBUG`, construct `LibraryStore(moveToTrash: SnapshotDriver.directory == nil)`. SNAP purges then never reach the user's macOS Trash; release builds keep `LibraryStore()`.
- `LibraryView`:
  - Remove `pendingDelete` and its `confirmationDialog`. `CardActions.delete` now calls `manager.trash(nb.id, from: tab)` directly, and `refuseIfOpen` is no longer used for delete.
  - `Result` gains `trash: [TrashedNotebook]`, which is `LibraryFilter.filterTrash(library.trashed, query: debouncedQuery)`. `counts` comes from `index.counts(trashCount: library.trashed.count, now:)`. Recompute on `.onChange(of: library.trashed)` too.
  - When `section == .trash`, the grid shows `TrashCard`s, or `LibraryEmptyState` when the list is empty. The header count is the filtered trash count.
  - Add `@State pendingPurge: TrashedNotebook?` for the Xoá vĩnh viễn dialog and `@State confirmEmptyTrash = false` for the Dọn sạch dialog. Both use `.whenSelected(isSelected)`, like the existing dialogs, and the strings in Global Constraints.
- `TrashCard`:
  - Shows `CardCover` dimmed (`.opacity(0.55)`, `.saturation(0.3)`) and its title in `Theme.textSecondary`.
  - Shows a top-left capsule `"còn \(item.daysLeft(now: now)) ngày"`, styled like `OpenBadge` but in `Theme.textSecondary`. A whiteboard also keeps `BoardBadge`.
  - The "…" button and `.contextMenu` show `TrashMenuItems`: `Khôi phục`, a divider, and `Xoá vĩnh viễn` (`role: .destructive`). Both are disabled when `isLibraryBusy`.
  - `.onTapGesture(count: 2)` restores. There is no single-tap open, because a trashed notebook cannot be opened.
  - Accessibility actions are `Khôi phục` and `Xoá vĩnh viễn`.
- `LibrarySection.trash`: title `Đã xoá gần đây`, symbol `trash`, and the subtitle from Global Constraints.
- Sidebar: `ForEach(LibrarySection.browsing)`, then `Divider().padding(.vertical, 6)`, then a `SidebarRow` for `.trash`.
- Header in `.trash`: the search field stays. Instead of the sort menu and `newMenu`, show `PillButton(title: "Dọn sạch", symbol: "trash", kind: .danger, action: onEmptyTrash)`, disabled when `!canEmptyTrash || busy`. The trash list is always ordered by deletion date, so the sort menu does not apply there.

**Scene `trash`** (`INKNOTE_SNAPSHOT_ONLY=trash`, sample library). Add `if shouldRun("trash") { await trashScene(manager: manager, dir: dir) }` and a line in the header comment's scene list. All lines go through `emit`.

| Step | Action | Expected line |
|---|---|---|
| setup | Library tab `lib` of the first window. Call `library.emptyTrash()` to clear leftovers. Record `start = library.notebooks.count`. Create notebook `Rác — Giải tích` (A), whiteboard `Rác — Sơ đồ` (B) and notebook `Rác — Đang mở` (O). | `TRASH setup ok=true` |
| `delete-open` | `openInNewTab(O, from: c)` and wait for its editor. `reveal(lib)`. `r = manager.trash(O, from: lib)`. | `TRASH delete-open refused=true msg=true listed=true` (`msg`: `lib.errorMessage == CardMenuItems.openHint`; `listed`: O is still in `library.notebooks`) |
| `recent` | Clear `lib.errorMessage`. `c.closeTabFromCommand(O's tab)`. Set `before` = O is in `recentlyClosed.items`. `manager.trash(O, from: lib)`. | `TRASH recent before=true after=false trashed=true` |
| `section` | Trash A with the default `now`, and B with `now: Date() - 12.5 days`. Set `lib.librarySection = .trash` and wait 1 s. Capture `trash.png`. | `TRASH section count=3 badges=Rác — Giải tích:30,Rác — Đang mở:30,Rác — Sơ đồ:18` (from `filterTrash(library.trashed, query: "")`) |
| `menu` | Best effort. Observe `NSMenu.didBeginTrackingNotification`, post a right-click at the first card's centre, and from a `.common`-mode `Timer` 0.3 s later capture the screen rect around the card and menu to `trash-menu.png` (own windows only), then `cancelTracking()`. If no menu opens within 1 s, report `captured=false`. | `TRASH menu captured=<bool> items=Khôi phục,Xoá vĩnh viễn` (`items` from the tracked menu, or `-` when not captured) |
| `search` | `lib.libraryQuery = "so do"` and wait 0.5 s. Capture `trash-search.png`, then clear the query. | `TRASH search shown=1` |
| `restore` | Save A's `modified` from `library.notebooks` before A is trashed in `section`. `manager.restoreFromTrash(A, from: lib)`. | `TRASH restore ok=true listed=true modifiedKept=true trashCount=2` |
| `purge-one` | `manager.purgeFromTrash(O, from: lib)` | `TRASH purge-one ok=true trashCount=1` |
| `empty` | `manager.emptyTrash(from: lib)` and wait 0.5 s. Capture `trash-empty.png`. | `TRASH empty trashCount=0` |
| cleanup | `manager.trash(A, from: lib)`, then `library.emptyTrash()`, then `lib.librarySection = .all`. | `TRASH cleanup same=true` (`library.notebooks.count == start`, and `trashed` is empty) |

- [ ] **Step 1: Write the failing tests** in `LibraryFilterTests`, using its `now`, `day` and `sample`:
  - `testCounts` (extended): `c[.trash] == 0`; `LibraryFilter.counts(sample, trashCount: 2, now: now)[.trash] == 2`, with `.all` still 5.
  - `testTrashSectionListsNoLiveNotebooks`: `LibraryFilter.filter(sample, section: .trash, query: "", sort: .modified, now: now)` is empty.
  - `testFilterTrashSearchesAndOrdersByDeletion`: three trashed items, "Giải tích 2" at `now - day`, "Đại số tuyến tính" at `now - 3*day` and "Hoá học" at `now - 2*day`. Then:
    - With query `""`, the titles are `["Giải tích 2", "Hoá học", "Đại số tuyến tính"]`.
    - With `"dai so"`, they are `["Đại số tuyến tính"]`.
    - With `"xyz"`, the result is empty.
  - `testIndexMatchesStaticFunctionsAndPrecomputesTitles` is unchanged and loops over the new case. Add `XCTAssertEqual(index.counts(trashCount: 4, now: now), LibraryFilter.counts(sample, trashCount: 4, now: now))`.
- [ ] **Step 2: Run BUILD.** Expected: it fails, because `.trash`, `filterTrash` and `trashCount:` are missing.
- [ ] **Step 3: Implement the Core changes in `LibraryFilter.swift`**, plus the minimal `.trash` cases in `LibrarySection+UI.swift` and `LibraryEmptyState` so the app target compiles. Run BUILD, then TEST LibraryFilterTests. Expected: all pass.
- [ ] **Step 4: Implement the UI and the `WindowManager` actions** described above.
- [ ] **Step 5: Add scene `trash`.** Run BUILD, then SNAP. Expected: every `TRASH` line in the table, with `captured` allowed to be `false`. `ls $S/snap` shows `trash.png`, `trash-search.png` and `trash-empty.png`, plus `trash-menu.png` when it was captured.
  - `trash.png` shows "Đã xoá gần đây 3" last in the sidebar, below a divider and selected. The header shows "Dọn sạch" and no sort or Mới button. The three cards are dimmed with badges "còn 30 ngày", "còn 30 ngày" and "còn 18 ngày" (A, O, B: newest deletion first).
  - `trash-empty.png` shows the empty state strings.
- [ ] **Step 6: Run TEST LibraryStoreTests and TEST LibraryFilterTests.** Expected: all pass.
- [ ] **Step 7: Commit** `feat(trash): "Đã xoá gần đây" section with restore, permanent delete and Dọn sạch`, with the explicit paths: the Files list above, `TrashCard.swift` included.

### Task 3: Launch and daily purge, recently-closed cleanup

**Files:**
- Modify: `Sources/InkNoteCore/Tabs/RecentlyClosed.swift`.
- Test: `Tests/InkNoteCoreTests/RecentlyClosedStoreTests.swift`.
- Modify: `Sources/InkNote/Windows/WindowManager.swift`.
- Modify: `Sources/InkNote/App/InkNoteApp.swift` (`AppDelegate.applicationDidFinishLaunching`).
- Modify: `Sources/InkNote/App/SnapshotDriver.swift` (new steps in `trashScene`).

**Interfaces:**
- Consumes: Task 1's `LibraryStore.purgeExpired(now:)` and `trashed`. Task 2's `WindowManager.trash(_:from:now:)` and scene `trash`.
- Produces:

```swift
// RecentlyClosedStore
/// Removes every item whose notebook is in `notebooks`; saves once, and only if something was removed.
public func remove(notebooks: Set<UUID>)

// WindowManager
static let trashPurgeInterval: TimeInterval = 24 * 3600
static let trashPurgeRetryDelay: TimeInterval = 60
/// Busy → schedules a one-shot retry after trashPurgeRetryDelay and returns false. Otherwise cancels any pending
/// retry, calls library.purgeExpired(now:), then recentlyClosed.remove(notebooks: Set(library.trashed.map(\.id))), returns true.
@discardableResult func purgeExpiredTrash(now: Date = Date()) -> Bool
/// purgeExpiredTrash() now, then a repeating Timer every trashPurgeInterval, added in RunLoop.main .common mode.
func startTrashPurgeSchedule()
```

- `AppDelegate.applicationDidFinishLaunching`: call `manager.startTrashPurgeSchedule()` right before `manager.newWindow()`, so the first library render never shows expired items.
- Keep the timers as `private var trashPurgeTimer: Timer?` and `private var trashPurgeRetry: Timer?` on `WindowManager`.

- [ ] **Step 1: Write the failing test** `testRemoveNotebooksDropsThoseAndSavesOnce` in `RecentlyClosedStoreTests`, with `MemoryRecentlyClosedStorage`. Record A, B and C, then call `remove(notebooks: [a, c])`. Then:
  - `items.map(\.notebook) == [b]`.
  - A new store built from the same storage has `[b]`.
  - Save `storage.data`, call `remove(notebooks: [UUID()])`, and check that `storage.data` is byte-identical.
- [ ] **Step 2: Run BUILD.** Expected: it fails, because `remove(notebooks:)` is missing.
- [ ] **Step 3: Implement `remove(notebooks:)`.** Run BUILD, then TEST RecentlyClosedStoreTests. Expected: all pass.
- [ ] **Step 4: Add the SNAP steps** to `trashScene`, after `empty` and before cleanup:

| Step | Action | Expected line |
|---|---|---|
| `purge-busy` | Create notebook `Rác — Cũ` (E) and trash it with `now: Date() - 31 days`. Set `manager.libraryBusy = .init(message: "x", tab: lib.id)` and call `r = manager.purgeExpiredTrash()`. | `TRASH purge-busy skipped=true left=1` |
| `purge` | Within the same second, set `manager.libraryBusy = nil` and call `manager.purgeExpiredTrash()`. | `TRASH purge expired=1 left=0` |
| `recent-prune` | Create notebook `Rác — Gần đây` (F) and trash it. Then `recentlyClosed.record(ClosedTab(notebook: F, title: "Rác — Gần đây", kind: .notebook, closedAt: Date()))`, then `manager.purgeExpiredTrash()`. | `TRASH recent-prune removed=true kept=true` (`removed`: F is not in `recentlyClosed.items`; `kept`: F is still in `trashed`, because it is not expired). Cleanup then empties it. |

- [ ] **Step 5: Implement** `purgeExpiredTrash`, `startTrashPurgeSchedule` and the `AppDelegate` call. Run BUILD, then SNAP. Expected: every Task 2 `TRASH` line is unchanged, plus the three lines above. `TRASH cleanup same=true` still prints.
- [ ] **Step 6: Run the full suite once**, with `swift test --skip-build > $S/test.log 2>&1; grep -E 'Executed|error|failed' $S/test.log | tail -15`. Expected: `Executed N tests, with 0 failures`.
- [ ] **Step 7: Commit** `feat(trash): purge expired notebooks at launch and daily, drop them from recently closed`, with the explicit paths of the five files above.
