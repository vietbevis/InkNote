# In-app trash ("Đã xoá gần đây")

Approved by the user on 2026-11-27.

## Why

Today, deleting a notebook calls `FileManager.trashItem` (LibraryStore.delete). The notebook vanishes from the app, and the only way to get it back is through Finder. The user wants deleted notebooks to be recoverable inside the app, and to clean themselves up after 30 days.

## Goals

- **Delete moves to an in-app trash.** A deleted notebook's folder moves to `<library root>/.trash/<uuid>/` and records its deletion date. `reload()` never lists trashed notebooks; it already ignores names that are not UUIDs.
- **No confirmation on delete.** Deleting is now recoverable, so it asks nothing. A notebook that is open in a tab still has to be closed first, as today.
- **A new sidebar section "Đã xoá gần đây".** It sits last in the sidebar, after a divider, with a trash icon and a count. Its grid shows trashed notebooks dimmed, each with a "còn N ngày" badge.
  - Context menu: **Khôi phục** and **Xoá vĩnh viễn**. Xoá vĩnh viễn asks for confirmation.
  - Double-clicking a card restores it.
  - The search field works in this section.
  - A trashed notebook cannot be opened.
- **The header shows "Dọn sạch" in this section.** It asks for confirmation, then removes everything in the trash.
- **Auto-purge after 30 days.** Notebooks whose deletion date is 30 or more days ago are purged at app launch, and once a day while the app runs.
- **What "purge" means.** Xoá vĩnh viễn, Dọn sạch and auto-purge all move the folder to the macOS Trash with `trashItem`. They never remove it outright, so a last safety net remains.
- **Restore.** The folder moves back to the root, and the notebook reappears with its original modified date.
- **Recently closed tabs.** When a notebook is trashed, it is removed from the tab search's recently-closed list.

## Non-goals

- Folders, tags and backups (dropped by the user).
- Opening or previewing a trashed notebook.
- Undo of delete through ⌘Z.

## Constraints

- macOS 14, Swift 5.9, SwiftPM, SwiftUI + AppKit, ObservableObject/@Published, no dependencies.
- UI strings are in Vietnamese.
- Tests cover only this feature: Core unit tests for trash, restore, purge with an injected `now`, and the count/filter; a SNAP PNG of the section. No full suite until the end.
- Tests construct `LibraryStore(moveToTrash: false)`. That flag now means "purge removes outright instead of using the macOS Trash"; the in-app trash still applies.

## Approaches

1. **A `.trash/` subfolder with a per-notebook `deleted.json`.** Chosen. It is atomic (one move), self-describing and survives relaunch, and the existing reload skips it.
2. **A flag in `meta.json`.** Rejected. The editor rewrites meta on every autosave, and a flagged notebook would still be listed by every scan.
3. **The macOS Trash plus a list of trashed paths.** Rejected. The user can empty the macOS Trash at any time, which breaks restore.

## Left to the builder

- Exact names, icons and badge styling within the app Theme.
- The daily purge timer mechanism.
