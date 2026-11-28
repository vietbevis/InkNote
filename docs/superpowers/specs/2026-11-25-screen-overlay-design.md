# Vẽ trên màn hình (screen overlay): design

> **Superseded** by `docs/superpowers/specs/2026-11-28-screen-overlay-design.md` (revision 2: reuse the editor's own tools). Kept for history.

Date: 2026-11-25. Status: approved (user: "ok ổn, lập kế hoạch trước đi").

## Purpose

The user studies on a Mac and wants to draw and highlight **directly on the whole screen**, over any app (browser, PDF, video, slides). The apps underneath must keep working. Today InkNote only draws inside its own notebook and whiteboard windows.

The user's own words cover four things:
- a toolbar that lives outside the InkNote window;
- drawings anchored to **the screen, not to content**: scrolling the app underneath leaves the strokes where they are on screen;
- a mode to switch between "using the computer" and "drawing", with a keyboard shortcut;
- many tools for studying: lines, curves, shapes, arrows, emoji and more, done to a polished standard.

Also confirmed with the user: by default, drawings are **kept until the user deletes them**, and a **"Chụp vào sổ tay"** button saves the screen with the drawings when needed.

## Goals

1. **One transparent layer per display**, above all apps, Spaces, full-screen apps and the menu bar (the Dock and menu bar stay visible under the layer). Strokes use screen coordinates.
2. **Two modes:**
   - **Vẽ (draw):** the layer receives the mouse, trackpad and tablet pen. Apps underneath get no clicks.
   - **Dùng máy (use the computer):** strokes stay visible and every click, scroll and keypress passes through to the apps underneath.
3. **Switching modes:**
   - A global shortcut (default **⌃⌥D**, rebindable) toggles Vẽ and Dùng máy. When the layer is off entirely, the shortcut turns it on in Vẽ mode.
   - **Holding ⌥** while in Dùng máy draws temporarily. Releasing it returns to Dùng máy immediately.
   - **Esc** in Vẽ mode switches to Dùng máy.
   - A second global shortcut **⌃⌥H** hides or shows all drawings without deleting them.
   - Entry points:
     - a menu bar item (NSStatusItem) "Vẽ trên màn hình" with on/off, mode, hide drawings, delete all, capture, and settings;
     - a "Vẽ trên màn hình" button in the InkNote library toolbar;
     - a menu item in the app's main menu.
4. **Floating toolbar:**
   - Draggable, it remembers its position on each screen, and it is always clickable in both modes.
   - In Dùng máy mode it is semi-transparent and shrinks to a small pill showing the mode and a "Vẽ" button.
   - It can be collapsed. It uses the same visual language as the InkNote editor toolbar (capsule, accent, Vietnamese strings).
   - It shows which mode is on clearly. The layer also shows a thin accent border around the screen edge for about 1 s when entering Vẽ mode.
5. **Tools (v1):**
   - **Bút:** pressure-sensitive and smoothed, reusing InkNote's stroke engine.
   - **Bút highlight:** semi-transparent, overlapping strokes don't get darker, with the "straighten" option as in the editor.
   - **Đường thẳng:** hold ⇧ to snap to 15°.
   - **Mũi tên:** one-headed, two-headed, or curved (the curved kind uses the Đường cong interaction).
   - **Đường cong:** drag from A to B, then drag the middle point to bend it (quadratic). Hold ⇧ to snap the end points.
   - **Hình:**
     - shapes: chữ nhật, chữ nhật bo góc, elip/tròn, tam giác, thoi, ngôi sao, đa giác đều (choose 5–8 sides);
     - ⇧ keeps proportions (square, circle), ⌥ draws from the centre;
     - stroke-only or filled (fill is a semi-transparent tint of the stroke colour);
     - line style: solid or dashed.
   - **Chữ:** a text box reusing InkNote's rich text box (size, B/I/U, colour, highlight).
   - **Emoji / nhãn dán:**
     - a quick palette of study stickers (✅ ❌ ⭐ ❓ ❗ 💡 📌 👉 🔥 👍) plus the system emoji picker;
     - click to place, then drag to resize.
   - **Số thứ tự:** click to place auto-incrementing numbered circles ①②③ to mark steps. Delete all resets the count.
   - **Bút laser:** the stroke fades after about 1.5 s, for pointing out and explaining. It doesn't count as a drawing and can't be undone.
   - **Tẩy:** whole-object eraser (every stroke, shape, text and sticker counts as one object).
   - **Chọn:** click or drag a marquee to select objects; move, resize with the corner handle, change colour, delete, duplicate. ⌘A selects all.
   - **Common controls:**
     - colour: the editor's set plus ColorPicker;
     - thickness: 3–4 steps per tool;
     - undo/redo: ⌘Z / ⇧⌘Z in Vẽ mode, plus toolbar buttons;
     - **Xoá hết:** has an undo step, so a mis-click can be undone.
   - Keyboard shortcuts for picking tools in Vẽ mode: P, H, L, A, C, R, T, E, N, X, V. They are shown in the tooltips.
6. **Bảng tạm:**
   - A toolbar button covers the current screen with a white, black or grid background so you can work something out, then hides it again.
   - The board's drawings are a separate layer and are kept when it is hidden.
7. **Kept until deleted:**
   - Drawings survive turning the layer off and on, switching modes, and quitting and reopening InkNote.
   - They are saved to a separate file `overlay.json` in the app's support folder (next to the library, not inside any notebook).
   - Each display has its own drawings, identified by the display's UUID. If a display is unplugged, its drawings are kept until it comes back.
8. **"Chụp vào sổ tay":**
   - Captures the current screen (where the toolbar is) together with the drawings, at full Retina resolution.
   - Then offers:
     - **Thêm vào sổ tay…:** pick a notebook (recent first) or "Sổ ghi chú màn hình" (created on first use). The image is added as a **new page with an image background** (`PageBackground.image`), and you can write on it as on any page.
     - **Lưu ảnh…:** save as PNG.
     - **Chép:** copy to the clipboard.
   - The toolbar and the selection border don't appear in the image.
9. **Performance:**
   - Drawing feels like the notebook editor (no visible lag at 120 Hz).
   - In Dùng máy mode the layer uses almost no CPU when idle.
   - Hundreds of objects across 2 screens stay smooth.

## Non-goals (this time)

- Making strokes follow content in other apps (scrolling, moving windows): out of scope by the user's choice.
- Recording video of the screen, or live streaming.
- Shape recognition (draw and hold to snap to a shape).
- Rulers, protractors, compasses.
- Syncing with an iPad.
- Interaction with the iPad or Sidecar beyond what macOS provides already.
- Collaborative drawing.

## Anti-goals (things that would make it a failure even if it "works")

- Clicks getting swallowed in Dùng máy mode, or the user getting confused about which mode they're in.
- Lag or high CPU while working normally with the layer in Dùng máy mode.
- The layer drawing over macOS permission dialogs, which the user then can't click.
- Losing drawings without the user asking.

## Constraints

- macOS 14+, Swift, SwiftPM, no external dependencies. All strings in Vietnamese.
- Use the existing InkNoteCore engine: strokes, smoothing, CoreText text, RichTextView.
- **Do not create Accessibility (Trợ năng) permission.**
  - The global shortcut uses Carbon `RegisterEventHotKey`, which needs no permission.
  - Holding ⌥ in Dùng máy mode is detected by sampling `NSEvent.modifierFlags` on a light timer, only while the layer is on in Dùng máy mode. Avoid `addGlobalMonitorForEvents(.keyDown)`, which requires Accessibility.
- **Screen Recording permission** is needed **only for "Chụp vào sổ tay"**. Ask the first time it is used, with a Vietnamese explanation. If permission is denied, show guidance and don't crash.
  - Capture uses ScreenCaptureKit (`SCScreenshotManager`) and excludes InkNote's own windows. The drawings are then composited from vector data on top, for sharp results.
- When running snapshots or tests, **do not touch the real data**: `overlay.json` follows `INKNOTE_LIBRARY_ROOT` when set.

## Approaches considered

1. **Built into InkNote: one borderless NSPanel per screen (chosen).**
   - Level above normal windows; collectionBehavior `canJoinAllSpaces`, `fullScreenAuxiliary`, `stationary`, `ignoresCycle`.
   - Mode switching = `ignoresMouseEvents`. The toolbar is a separate NSPanel (non-activating).
   - Reuses the ink engine and text box, and pushing captures into a notebook is simple because they are in the same app.
2. **A separate menu-bar app:** the ink engine would have to be duplicated or split out, and sending a capture to a notebook needs communication between two apps. More cost, no benefit for the user.
3. **Freeze the screen into an image, then draw on it:** apps underneath don't work, which is against the request.

## Design (decided parts)

**Core model (InkNoteCore, pure, Sendable, Codable, with tests):**
- `OverlayDocument { displays: [DisplayID: OverlayLayer], scratch: [DisplayID: OverlayLayer] }`, where `OverlayLayer.items: [OverlayItem]`.
- `OverlayItem`:
  - `.stroke(Stroke, style)` covers pen and highlighter;
  - `.shape(ShapeItem)` with kind, rect or points, rotation 0 in v1, stroke and fill colour, width, dash;
  - `.line(LineItem)` with start, end, optional control point for a curve, and arrowheads (none, end, both);
  - `.text(TextContent, frame)`;
  - `.sticker(emoji, frame)`;
  - `.counter(n, center, size, colour)`.
  - Each item has an id.
- Pure functions: hit test, bounds, move, resize, recolour, geometry for shift/alt (snap 15°, keep proportions, from centre), regular polygon and star points, arrowhead geometry, curve control point from a drag.
- Undo/redo: an undo stack of diffs per layer (like PageDiff), including Xoá hết.
- Rendering: one CoreText/CoreGraphics function draws an `OverlayItem` into a CGContext. It is shared by the screen and by capture compositing, and it is safe off the main thread.

**App:**
- `ScreenOverlayController` (one per app): manages the panels per `NSScreen`, the mode, `ignoresMouseEvents`, the hotkey, the ⌥ timer, NSStatusItem, and screen-change notifications.
- `OverlayCanvasView` per screen:
  - Live strokes go on their own layer; committed objects are cached in a bitmap.
  - Only the changed area is redrawn.
  - The laser pointer uses a CAShapeLayer with a fade animation.
- `OverlayToolbarPanel`: SwiftUI inside a non-activating NSPanel. It is always clickable, even when the drawing layer is click-through.
- Saving: write `overlay.json` with a debounce, off the main thread, atomically.
- Window level: above normal windows and the menu bar (around `.statusBar`), but below system alerts and permission dialogs. Pick and verify the concrete level.

## Decisions made after the builder check (author's calls, user can change them)

1. **Holding ⌥ in Dùng máy mode:**
   - Sample `NSEvent.modifierFlags` at 60 Hz, only while the layer is on in Dùng máy mode. The timer stops when the layer is off.
   - Usage is "press ⌥ first, then press the mouse". People's natural delay of more than 100 ms is enough for the layer to flip in time.
   - If the mouse is already pressed when ⌥ goes down, that stroke is not captured; this is accepted.
   - A tablet pen goes through the same mouse/tablet event path, so there is no separate pen path.
2. **Window level:** **not covering permission and system dialogs takes priority** over covering the menu bar.
   - Start at `.statusBar`, then verify in practice on macOS 14 that the TCC and alert dialogs sit above it.
   - If they conflict, lower the level and accept that the layer doesn't cover the menu bar.
3. **Spaces and full-screen apps:**
   - InkNote stays a `.regular` app (it keeps its Dock icon).
   - The drawing panels and the toolbar are `NSPanel` with `.nonactivatingPanel` plus `canJoinAllSpaces`, `fullScreenAuxiliary`, `stationary`.
   - Verify in practice over a full-screen app, for example Safari full screen.
4. **Keyboard in Vẽ mode:**
   - The drawing panel on the screen with the mouse becomes key (non-activating, so InkNote does not come to the front and the window underneath doesn't change order). It receives the tool shortcuts, ⌘Z/⇧⌘Z, ⌘A, Esc and Delete.
   - Switching back to Dùng máy gives up key, so keyboard input returns to the app underneath.
   - While in Vẽ mode the user doesn't type into the app underneath. That is expected, because clicks don't go through either.
5. **Global shortcuts:**
   - Add a "Vẽ trên màn hình" tab to the app's Settings window (create the Settings scene if it doesn't exist yet), with a small control that records a shortcut, for ⌃⌥D and ⌃⌥H.
   - If `RegisterEventHotKey` fails because of a conflict, show a Vietnamese message and suggest choosing another combination.
6. **Capture:**
   - "Current screen" = the screen the mouse pointer is on when the button or menu is pressed.
   - If Screen Recording permission is denied, show guidance for opening System Settings, plus an option **"Chỉ lưu nét vẽ"**: drawings composited on a white background, which needs no permission.
   - Developer note: with ad-hoc signing (`build_app.sh`), macOS may ask for the permission again after each rebuild. This is normal in development.
7. **Saving:**
   - `overlay.json` stores the objects plus the background type of the Bảng tạm (white, black or grid).
   - The undo stack is **not** saved across app quits. Toolbar position and the selected tool/colour/thickness go in UserDefaults.
8. **Display identity:**
   - Key = the display's UUID (`CGDisplayCreateUUIDFromDisplayID`).
   - If two connected displays report the same UUID, add the order of the frame's position (left to right) to the key.

## Left to the builder

- Exact icons, toolbar layout and button order (stay consistent with the editor's toolbar).
- Thickness steps, the light fill colour, the exact sticker set.
- Whether panels render with layer or draw(), as long as the performance goals are met.
- The toolbar's position the first time (proposed: top centre of the main screen).
- Exactly how the "Vẽ trên màn hình" button looks in the library.
