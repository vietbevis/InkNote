# Vẽ trên màn hình (screen overlay), revision 2: design

Date: 2026-11-28. Supersedes `2026-11-25-screen-overlay-design.md` (kept for history).
User request: "các tool trong app hiện có bê nguyên chúng ra màn hình … không thêm cũng không bớt chức năng, nhưng có thể chuyển thao tác qua lại giữa dùng máy và vẽ trên màn hình".

## What changed from revision 1

Revision 1 designed a separate overlay toolset (stickers, counters, laser, curves, Bảng tạm, capture, its own model and renderer). Revision 2 drops all of that. The screen gets **exactly the editor's tools**, by reusing the editor itself:

- the screen layer is a hidden notebook edited by an ordinary `NotebookEditor`;
- each display shows one transparent page of that notebook in an ordinary `PageCanvasView`;
- the floating toolbar is the editor's own `ToolRail` plus the editor's own options capsule.

So every tool, option, shortcut and behaviour the editor has today (and gets later) works on the screen with no second implementation.

## Goals

1. **One transparent layer per display**, above normal apps, on every Space and over full-screen apps. Strokes are anchored to the screen: scrolling the app underneath does not move them.
2. **Same tools, nothing added, nothing removed.** The toolbar shows the editor's rail in the same order: Bút máy, Bút chì, Bút dạ quang, Nét đứt, Bút bi | Hình, Tẩy, Chọn (lasso), Chữ, Cuộn. The options capsule, the colour popover, widths, pen styles, pressure, "Tự kẻ thẳng", eraser modes and sizes, text styles, lasso recolour/duplicate/delete/scale all come from the existing views. Keyboard: P H S E L T G, Delete, Esc (clear selection), ⌘D, ⌘Z / ⇧⌘Z, ⌘X / ⌘C / ⌘V (across notebooks too, through `InkClipboard`), pen hold-to-snap, ⇧ while drawing, Space-hold. Dropping or pasting images works as on a page.
3. **Two modes, switchable back and forth:**
   - **Vẽ:** the layer takes mouse, trackpad and tablet pen input; the apps underneath get no clicks.
   - **Dùng máy:** the drawings stay visible and every click, scroll and keypress goes to the apps underneath.
4. **Switching:**
   - global shortcut **⌃⌥D**: layer off → on in Vẽ; Vẽ ↔ Dùng máy;
   - the toolbar's mode switch "Vẽ | Dùng máy";
   - the rail's **Cuộn** button (key G) means Dùng máy on the screen (there is nothing to scroll: the page is the screen). Picking any other rail item, or its key, goes back to Vẽ with that tool;
   - toggling back to Vẽ restores the last drawing tool.
5. **Entry points:** a menu-bar item "Vẽ trên màn hình" (Bật/Tắt, Vẽ, Dùng máy), a "Vẽ trên màn hình" pill in the library header, and a main-menu item. The toolbar's ⏻ button turns the layer off.
6. **Kept until deleted:** drawings survive turning the layer off and on, mode switches and app restarts. Each display has its own page. An unplugged display's page is kept until the display returns.
7. **Performance:** drawing feels like the editor. In Dùng máy the layer costs nothing while idle (no timers, no polling).

## Non-goals

Everything revision 1 had beyond the editor's tools: stickers, counters, laser, curves, arrows as a separate tool, Bảng tạm, "Chụp vào sổ tay", ⌃⌥H hide shortcut, ⌥-hold temporary drawing, a rebindable shortcut and a Settings tab (the shortcut becomes rebindable when the roadmap's Settings window ⌘, is built). Strokes following content in other apps.

## Anti-goals

- Clicks swallowed in Dùng máy, or the user unsure which mode is on.
- The layer covering macOS permission dialogs or system alerts.
- Losing drawings: an unreadable overlay notebook is never replaced with an empty one.
- The overlay notebook showing up in the library, in search or in the trash.
- Quitting InkNote by closing its last window while the layer is on.

## Design

**Storage.** The overlay is a notebook folder `<library root>/.screen-overlay/` (beside `.trash`; `LibraryStore.reload` lists only UUID-named folders, so it stays hidden). It is saved by the normal journal writer. A sidecar `displays.json` maps display keys to page ids. Pages are `.paper(.blank)` with `paperColor` alpha 0, so `PageRenderer` draws no paper. Root follows `INKNOTE_LIBRARY_ROOT`, so tests and probes never touch the real library.

**Display identity.** Key = `CGDisplayCreateUUIDFromDisplayID` string. Displays sharing a UUID get `"<uuid>#<rank>"`, rank ordered by frame minX then minY. A display with no page gets a new transparent page of its frame size. A display whose size changed gets its page resized. Neither creates an undo step.

**Canvas.** One borderless `NSPanel` per `NSScreen` (level `.statusBar`, `.nonactivatingPanel`, `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`, clear background, no shadow) whose content view is a `PageCanvasView` for that display's page, with no scroll view (magnification 1). `PageCanvasView` gains a non-opaque option. Vẽ: `ignoresMouseEvents = false` and the panel under the pointer becomes key without activating InkNote. Dùng máy: `ignoresMouseEvents = true`, key is given up.

**Highlighter.** The editor multiplies the highlighter onto paper. Over a transparent window the window server blends normally, so on screen it is a 50 % tint. That is accepted.

**Toolbar.** One non-activating `NSPanel` (level `.statusBar + 1`), dragged by its header, position remembered. Header: mode switch "Vẽ | Dùng máy", Hoàn tác, Làm lại, ⏻ Tắt. Everything sits in one horizontal row of fixed height, anchored at its top-left: header, then (in Vẽ) the rail laid out horizontally (same buttons, same order), then the options capsule. Switching tools only lengthens or shortens the row's right end. In Dùng máy only the header shows, so less of the screen is covered.

**Keys.** The main menu targets tab editors, so the overlay panel answers ⌘Z, ⇧⌘Z, ⌘X, ⌘C and ⌘V itself (unless a text box is being edited, which keeps its own text undo and clipboard). Everything else goes through the existing `CanvasKeys`.

**Shortcut.** Carbon `RegisterEventHotKey`, no Accessibility permission. If registration fails, the menu-bar item shows "Không đăng ký được phím tắt ⌃⌥D — có thể ứng dụng khác đang dùng.".

**App lifecycle.** While the layer is on, closing the last InkNote window does not quit. Quitting saves the overlay like any open notebook.
