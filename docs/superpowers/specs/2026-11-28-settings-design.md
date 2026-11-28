# Settings (⌘,): design

Date: 2026-11-28. Roadmap group 3 item "a Settings window (⌘,)".
User request (Vietnamese, paraphrased): a settings page for default pen, default colour, default text format, stopping the window's ✕ from quitting the app, changing the storage folder, launching with the Mac and opening the app at launch. Two areas, **App** and **Vẽ trên màn hình**: the user can have only the screen-drawing part start automatically, so it can be called any time through the shortcut without opening the app; the app is opened only when needed, which saves resources.
User decision on defaults: **A**. Every app launch starts with the pen, colour and text format set in Settings. Changes made while using the app are remembered only until the app quits. The user said "làm luôn" (no further questions), so every other call below is Claude's and is marked as such.

## Goals

1. A Settings screen opened by ⌘, (InkNote menu "Cài đặt…") and from the menu-bar item. **User decisions (2026-11-28):** it is not a separate window ("nó là 1 màn trong app hiện tại luôn"), and it is not a tab of its own either. It is a pane of the Library screen, with the library sidebar still visible; clicking the sidebar's storage footer opens it ("cài đặt nên là ở màn thư viện này luôn để có sidebar như kia, không làm thành 1 tab riêng"). One scrolling page with both areas, **Ứng dụng** and **Vẽ trên màn hình** (user decision 2026-11-28: no switch between them, "chuyển phần vẽ trên màn hình trong cài đặt vào chung với phần ứng dụng"). Changes apply immediately (no Save button).
2. **Default pen** (style, colour, width) and **default text format** (the options the text capsule already has: colour, size, bold, italic, underline, highlight, alignment).
3. **Closing the last window does not quit InkNote** (checkbox).
4. **Storage folder** can be changed, reset to the default, and shown in Finder.
5. **Launch at login**, with two independent choices: open the InkNote window, and have screen drawing ready.
6. **Lightweight background mode**: when InkNote runs with no window, it costs as little as possible. That means no Dock icon, no windows and no library loaded. Only the menu-bar item and the ⌃⌥D hotkey stay.

## Non-goals

- A rebindable ⌃⌥D (the overlay spec deferred it to this window, but the user did not ask for it; it can follow later).
- A separate helper app or process for the overlay (Claude's call: two processes writing the same overlay notebook risks corruption, and one process in background mode already gives the resource saving).
- Settings sync, import/export, per-notebook defaults.
- Changing favourites (⭐ presets), recent colours, highlighter or eraser defaults.

## Anti-goals

- Losing or duplicating notebooks when the storage folder changes. The old folder is removed only after every item has been copied and verified, and a failed move leaves the old library in use.
- Writing to the user's real defaults or library from tests, snapshots or probes (same isolation as `PenSettingsStore.shouldIsolate`).
- `INKNOTE_LIBRARY_ROOT` losing priority: when set, it always wins over the stored folder.
- A login launch that pops a window when the user chose "screen drawing only".
- Quitting by ✕ while screen drawing is meant to stay ready.

## Design

### Settings store (Core)

`AppSettingsStore` in InkNoteCore. It is backed by `UserDefaults` and isolated exactly like `PenSettingsStore` (it reuses `shouldIsolate`). Values:

| Setting | Type | Built-in default |
|---|---|---|
| default pen style | `PenStyle` | `.ballpoint` |
| default pen colour | `RGBA` | `.ink` |
| default pen width | `Double` | the editor's current ballpoint default |
| default text | font size, colour, bold, italic, underline, highlight (optional colour), alignment | 16 pt, `.ink`, off, off, off, none, leading |
| keep running when last window closes | `Bool` | `false` |
| library folder | path string, optional | nil = Application Support/InkNote/Notebooks |
| open window at login | `Bool` | `false` |
| screen drawing ready at login | `Bool` | `false` |

It publishes changes, so the Settings UI and the app react.

### Defaults behaviour (choice A)

- **At app launch**, before any editor is created, `PenSettingsStore` is reset from the settings:
  - the current pen = default style, colour and width;
  - every pen style's remembered colour = the default colour, and its width = that style's built-in width (the default style gets the default width);
  - the shape tool's colour = the default colour.
  - Highlighter, favourites and recent colours are untouched.
- During the session the store remembers changes as today. They are lost on the next launch, which is choice A.
- Each new `NotebookEditor`, including the overlay editor, starts its `textDefaults` from the default text format instead of the hard-coded 16 pt / ink.
- Changing a default in Settings while the app runs (Claude's call): the pen store is reset immediately, as at launch (current pen and all styles), and text defaults apply to editors opened afterwards. Open editors keep their in-session text defaults.

### Settings pane in the Library screen (App)

- Settings is a pane of the library view, not a tab kind. A library tab shows either a browsing section (Tất cả, Sổ tay, Bảng trắng, Gần đây, Đã xoá gần đây) or Settings in its main area. The sidebar stays visible in both cases.
- **Entry point in the sidebar:** the storage footer at the bottom of the sidebar ("Lưu trên máy này", subtitle changed from "Mở thư mục trong Finder" to "Cài đặt"). It becomes a button that opens Settings and shows the selected state while Settings is showing. "Hiện trong Finder" stays available in Settings › Thư mục lưu sổ (Claude's call: the footer can no longer do both).
- Clicking any sidebar section leaves Settings. While Settings shows, the library header's search, sort and new-item controls are hidden or disabled (Claude's call; the builder picks whichever fits the existing header).
- ⌘, ("Cài đặt…", replacing the empty `.appSettings` group) and the menu-bar item's "Cài đặt…" do this:
  - if the front window's selected tab is a library tab, it switches to Settings;
  - otherwise, if the front window has a library tab, that tab is selected and switched to Settings;
  - otherwise a new library tab showing Settings is added to the front window;
  - with no window, a window opens whose library tab shows Settings.
- The pane is per tab, like the selected section. It is not restored on relaunch: a relaunched library opens on its section, never on Settings.
- Controls reuse the app's existing views where they fit:
  - pen style buttons with the rail's symbols;
  - the existing colour swatches and colour popover;
  - the width dots;
  - the text capsule's B/I/U, size and alignment controls.
- One page, no segmented switch. The **Ứng dụng** groups come first, then a **Vẽ trên màn hình** group, each under the same uppercase group headers the page already uses (order is Claude's call):
  - Bút mặc định: style, colour, width, with a small live sample stroke.
  - Chữ mặc định: colour, size, B/I/U, highlight, alignment, with a sample line "Chữ mẫu".
  - ☐ "Đóng cửa sổ cuối cùng không thoát InkNote" (subtitle: InkNote stays in the menu bar).
  - Thư mục lưu sổ: the current path, plus buttons "Đổi…", "Mặc định", "Hiện trong Finder". When `INKNOTE_LIBRARY_ROOT` is set, show it and disable the buttons.
  - ☐ "Mở InkNote khi đăng nhập máy".
- Group **Vẽ trên màn hình** (the existing hero card with the ⌃ ⌥ D key caps):
  - ☐ "Sẵn sàng khi đăng nhập máy". Subtitle: it runs in the background with only the menu-bar icon; press ⌃⌥D to draw without opening InkNote.
  - The shortcut ⌃⌥D, shown read-only, with the registration error if any (the same text as the menu-bar item).
  - The highlighter note is not needed.

### Launch at login

- `SMAppService.mainApp` is registered when either login checkbox is on, and unregistered when both are off.
- If the status is `.requiresApproval`, the window shows "Cần cho phép trong Cài đặt hệ thống › Chung › Mục đăng nhập" with a button that calls `SMAppService.openSystemSettingsLoginItems()`.
- Errors are shown inline, and the checkbox reflects the real status.
- **Detecting a login launch:** the launch Apple event's `keyAELaunchedAsLogInItem` property (Claude's call). The builder must verify it is set for `SMAppService.mainApp` launches on macOS 15. If it is not, use the fallback the builder finds (for example `SMAppService.agent` with a `--login` argument). In either case there is a DEBUG env override `INKNOTE_FAKE_LOGIN_LAUNCH=1` for probes.
- What a login launch does:
  - "open window" on → a normal launch;
  - "open window" off and "screen drawing ready" on → background mode;
  - both off → never launched at login.

### Background mode and the window lifecycle

- **Background mode** = `NSApp.setActivationPolicy(.accessory)`, no InkNote windows, and the library not loaded (`WindowManager`'s library load becomes lazy, on the first window). The status item and the ⌃⌥D hotkey stay. The overlay notebook needs only the library root path.
- Leaving background mode happens when:
  - "Mở InkNote" is chosen in the menu-bar item;
  - the user launches the app again (Dock, Finder, Spotlight → `applicationShouldHandleReopen`);
  - or ⌘, is used.
  - Any of these switches to `.regular` and opens a window (showing Settings in the library for ⌘, / "Cài đặt…").
- **Closing the last window:**
  - InkNote quits unless "keep running" is on, screen drawing is on, or "screen drawing ready at login" is on.
  - Claude's call for the last case: otherwise ✕ would kill the hotkey the user wants available.
  - When it keeps running with no windows, it enters background mode (Dock icon hidden).
- **Menu-bar item:** it gains "Mở InkNote", "Cài đặt…" and "Thoát InkNote", because in background mode there is no main menu.

### Changing the storage folder

- "Đổi…" opens an `NSOpenPanel` (folders only, can create folders). The chosen folder `F`:
  - **is the current library** → nothing;
  - **contains an InkNote library** (at least one UUID folder holding `notebook.json`, or `.trash` / `.screen-overlay`) → switch to it. The old library stays where it is. A confirmation alert says so;
  - **is empty** → move the current library into `F`;
  - **otherwise** → move it into `F/InkNote` (created if needed).
- Moving is done as:
  1. flush and close every notebook tab (tabs reopen afterwards from the new root, where possible);
  2. flush the overlay and turn it off;
  3. copy every item to the destination;
  4. verify that the file counts and sizes match;
  5. only then remove the originals.
  - On any failure, the copies are removed and the old root stays in use; an alert gives the reason.
  - The move runs off the main thread, with a progress sheet.
- **"Mặc định"** returns to Application Support with the same rules (move if the target is empty, otherwise switch).
- After the change, the library reloads from the new root and the overlay reopens there next time.
- The stored path wins over Application Support, and `INKNOTE_LIBRARY_ROOT` wins over both.
- If the stored folder is missing at launch (an unplugged drive), Claude's call is:
  - show an alert "Không tìm thấy thư mục lưu sổ …" with the choices "Chọn thư mục khác…" and "Dùng thư mục mặc định";
  - never silently create an empty library at the missing path.

### Testing

- **Core tests:**
  - `AppSettingsStore` round trip and isolation;
  - pen store reset from defaults;
  - `NotebookEditor` text defaults from settings;
  - library location resolution (env > stored > default);
  - folder classification (current / library / empty / other);
  - move with verification and rollback on an injected failure.
- **App:** a DEBUG probe or snapshot for the Settings pane, the background-mode launch (`INKNOTE_FAKE_LOGIN_LAUNCH`), and the window lifecycle, run against a temp library.
- **Manual checklist:** real login launch, the approval flow, and moving a library to another volume.
