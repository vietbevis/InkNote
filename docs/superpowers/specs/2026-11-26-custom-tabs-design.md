# Nhiều tab tự vẽ và nhiều cửa sổ — thiết kế

Ngày: 2026-11-26 · Trạng thái: chờ duyệt · Thay cho `2026-11-25-multi-window-tabs-design.md` (hướng tab gốc macOS, đã bỏ).

## Mục đích

Hiện mỗi lúc app chỉ mở được một sổ: mở sổ khác thì sổ đang mở bị đóng. Người dùng (sinh viên, học trên Mac) cần
chuyển nhanh giữa nhiều sổ/bảng trong một cửa sổ, và tách sổ ra cửa sổ riêng để đặt hai sổ cạnh nhau. Việc này cần
làm **trước** các tính năng thư viện (thư mục, thùng rác, sao lưu).

Người dùng không muốn thanh tab mặc định của macOS: thanh tab phải **tự vẽ**, hợp với ngôn ngữ giao diện InkNote
(`Theme`), "hợp lý và đẹp". Người dùng chọn mức đầy đủ như Chrome: kéo tab ra thành cửa sổ, gộp vào cửa sổ khác,
kéo qua lại giữa các cửa sổ.

## Mục tiêu

1. Mỗi cửa sổ có **thanh tab riêng, tự vẽ, luôn hiện** (kể cả khi chỉ có 1 tab).
2. Mỗi tab hiện **thư viện** hoặc **một sổ/bảng**, có trạng thái riêng.
3. Kéo tab: đổi thứ tự trong thanh, **kéo ra thành cửa sổ mới**, **gộp vào thanh tab của cửa sổ khác**; sổ chuyển đi
   giữ nguyên trạng thái (lịch sử hoàn tác, vị trí cuộn, thu phóng), không đóng/mở lại.
4. Lệnh menu và phím tắt luôn tác động lên **tab đang chọn của cửa sổ đang ở trước**.
5. Một sổ (sổ tay hoặc bảng trắng) chỉ mở ở **một nơi**; mở lại → đưa tab đang chứa nó lên trước.
6. Không mất dữ liệu khi đóng tab, đóng cửa sổ, chuyển tab giữa cửa sổ hay thoát app với nhiều sổ đang mở.

## Không làm (lần này)

- Khôi phục tab/cửa sổ khi mở lại app; nhớ vị trí cửa sổ.
- Giới hạn số tab, giải phóng bộ nhớ cho tab không hiển thị.
- Một sổ mở ở hai nơi; chia đôi màn hình trong một cửa sổ.
- Ghim tab, nhóm tab, màu tab; kéo tab sang app khác/Finder.
- Thanh tab gốc macOS (cửa sổ đặt `tabbingMode = .disallowed`).

## Phản mục tiêu (chạy được vẫn coi là hỏng)

- Hai editor cùng ghi một sổ.
- Lệnh menu chạy nhầm tab/cửa sổ.
- Mất thay đổi khi đóng/thoát/kéo tab sang cửa sổ khác.
- Kéo tab giật, hoặc làm canvas khựng.
- Thanh tab trông như control mặc định của macOS; đèn giao thông nằm sai chỗ hoặc đè lên tab.
- Tạo sổ/bảng mới hoặc nhập tài liệu mà đóng mất sổ đang mở ở tab đó.

## Các hướng đã cân nhắc

- **1. Tự quản lý cửa sổ bằng AppKit, nội dung SwiftUI (đã chọn).** Mỗi cửa sổ là `NSWindow` do một bộ quản lý cửa
  sổ của app tạo (nội dung qua `NSHostingView`). Kéo tab do app tự theo dõi chuột: kéo ra là tạo ngay một cửa sổ thật
  chạy theo con trỏ; rê tới thanh tab cửa sổ khác thì gộp. Được: hiệu ứng mượt kiểu Chrome, đặt cửa sổ đúng chỗ thả
  (SwiftUI `openWindow` trên macOS 14 không đặt vị trí được), chuyển đối tượng sổ trực tiếp. Mất: bỏ `WindowGroup`
  cho cửa sổ chính, tự lo vòng đời cửa sổ và lệnh menu.
- **2. Giữ `WindowGroup`, kéo bằng drag-and-drop hệ thống.** Ít code phần kéo, nhưng chỉ có ảnh tab đi theo con trỏ,
  cửa sổ mới phải dời chỗ sau khi mở, chuyển sổ đang mở giữa các cảnh SwiftUI dễ lỗi. Bỏ.
- **3. Tab gốc macOS** (spec cũ). Người dùng bỏ vì giao diện mặc định.
- Mức kéo thả: người dùng chọn **đầy đủ (B)** thay vì chỉ "Chuyển tab sang cửa sổ mới" bằng menu (A).
- Thanh tab: người dùng chọn **luôn hiện**, không ẩn khi chỉ có 1 tab.

## Hiện trạng code (bị ảnh hưởng)

- `Sources/InkNote/App/InkNoteApp.swift`: `AppState` dùng chung cả app, chỉ có một `editor`; `openAsync` đóng editor
  cũ trước khi mở; lưu khi **bất kỳ** cửa sổ nào đóng (`willCloseNotification`) và khi thoát; `InkNoteCommands` đọc
  `state.editor`; `WindowGroup` + `.windowStyle(.hiddenTitleBar)`.
- `Sources/InkNote/Views/LibraryView.swift` (`RootView`): chọn `EditorView`/`LibraryView` theo `state.editor`; tìm
  cửa sổ bằng `NSApp.windows.first`; sheet sổ mới và alert lỗi gắn ở đây.
- `Sources/InkNote/Theme/WindowChrome.swift`: `WindowDragArea`, `WindowConfigurator`, `TrafficLights` (đặt đèn giao
  thông giữa thanh trên cùng 48 pt), `WindowTitle`. Hai commit trên nhánh (`dfd00cf`, `45c530f`) thêm phần ép thanh
  tab hệ thống (`tabBarInset`, quan sát tab group, yêu cầu mở tab) — phần này bỏ; phần đọc bố cục đèn giao thông của
  hệ thống giữ lại nếu còn dùng.
- `EditorTopBar` (48 pt) chừa `Theme.Chrome.trafficLightInset` bên trái và dò toàn màn hình qua `NSApp.keyWindow`.
- `LibrarySidebar` chừa một khoảng `topBarHeight` trên cùng cho đèn giao thông.
- `LibraryStore` (`InkNoteCore`): `rename`/`duplicate`/`delete` không biết sổ nào đang mở.
- `NotebookEditor`: có `viewport.zoom`, `PageCursor`, `viewportCenter` (bảng); camera bảng trắng lưu riêng
  (`camera.json`). Vị trí cuộn của sổ tay **không** nằm trong editor — dựng lại canvas sẽ về đầu sổ.
- Công cụ DEBUG `SnapshotDriver`, `ScrollBench`, `BoardPanBench` nhận `AppState` và tìm cửa sổ đầu tiên.
- Nhánh đang chậm hơn `main` 1 commit (`11f3c4f`) → rebase lên `main` trước khi làm.

## Thiết kế

### Mô hình trạng thái

- **Chung cả app:** `LibraryStore`; bảng sổ đang mở (`OpenNotebookRegistry`, trong `InkNoteCore`); trạng thái bận
  của thư viện (chỉ khoá thao tác *thay đổi* thư viện: tạo, nhập, đổi tên, nhân bản, xoá — mở sổ vẫn được); bộ quản
  lý cửa sổ (danh sách cửa sổ, cửa sổ đang ở trước, tab đang chọn của nó — quan sát được để menu tự cập nhật).
- **Mỗi cửa sổ:** danh sách tab có thứ tự + tab đang chọn.
- **Mỗi tab:** id; nội dung = thư viện | đang mở sổ X | sổ đang mở (`NotebookEditor`); sheet "sổ mới", thông báo lỗi
  của tab; trạng thái thư viện của tab (mục đang chọn, ô tìm kiếm, sắp xếp) giữ khi chuyển tab.
- Tab là đối tượng di chuyển được giữa các cửa sổ (cả editor đi theo).
- **Phần thuần logic trong `InkNoteCore` (test được):**
  - mô hình thanh tab: thêm/xoá/chuyển chỗ/chọn; đóng tab đang chọn → chọn tab **bên phải**, không có thì bên trái;
  - hình học thanh tab: độ rộng tab theo chỗ trống (120–220 pt, chia đều), khi nào phải cuộn; vị trí chèn theo toạ
    độ x khi kéo; ngưỡng tách tab;
  - `OpenNotebookRegistry`: khoá = id sổ (UUID), giá trị = id tab; ghi **trước** khi đọc sổ (đọc là bất đồng bộ) để
    hai lần mở cùng lúc không lọt; mở lỗi → gỡ; đóng tab → gỡ; chuyển tab sang cửa sổ khác không đổi chủ (vẫn id tab).

### View của tab: giữ sống, giải phóng khi lâu không xem (sửa đổi 2026-11-27)

Thay cho quy tắc cũ "chỉ tab đang chọn có view" (người dùng thấy mỗi lần chuyển tab như tải lại; muốn giống Chrome).

- Mỗi tab có khung hiển thị riêng (`NSHostingView` riêng trong vùng nội dung của cửa sổ). Chuyển tab = ẩn khung cũ,
  hiện khung mới: **không dựng lại**, không vẽ lại trang, giữ nguyên chỗ cuộn/thu phóng/chữ đang chọn.
- Khung của tab nền bị **giải phóng** (gỡ view, giữ `NotebookEditor` và sổ trong bộ nhớ) khi một trong:
  (a) tab không được chọn liên tục **10 phút**; (b) số tab đang giữ khung trên toàn app vượt **6** → giải phóng tab
  lâu chưa xem nhất; (c) macOS báo thiếu bộ nhớ (memory pressure warning/critical) → giải phóng mọi tab nền.
  Tab đang chọn của bất kỳ cửa sổ nào (kể cả cửa sổ thu nhỏ) **không bao giờ** bị giải phóng.
- Tab đã giải phóng, khi được chọn lại → dựng lại view đúng vị trí cũ (cơ chế nhớ vị trí bên dưới vẫn dùng).
- Kéo tab sang cửa sổ khác / tách ra cửa sổ mới: khung đi theo tab (chuyển `NSHostingView` sang cửa sổ mới), không dựng lại.
- Tab nền không được tự bật sheet/thông báo: thông báo lỗi và sheet của một tab chỉ hiện khi tab đó đang được chọn
  (thông báo đến lúc tab ở nền thì chờ, hiện khi chọn lại).
- Tab nền không nhận bàn phím/chuột; menu và phím tắt vẫn chỉ nhắm tab đang chọn.
- Đổi cửa sổ phía trước / thu nhỏ một cửa sổ **không** được dựng lại view của bất kỳ tab nào ở cửa sổ khác.
- Hằng số 10 phút / 6 tab đặt ở một chỗ, dễ đổi.

### Vị trí xem khi dựng lại view

- Tab đã giải phóng giữ `NotebookEditor` trong bộ nhớ nhưng **không** giữ view canvas. Chọn lại → dựng lại view.
- Vì vậy editor phải nhớ vị trí xem của sổ tay (trang + độ lệch cuộn hoặc tương đương) và thu phóng, để dựng lại
  view đúng chỗ cũ. Bảng trắng đã có camera.
- Trước khi gỡ view (chuyển tab, kéo tab đi): chốt chữ đang nhập, ghi camera — như khi về thư viện hiện nay.
- Mục tiêu: chuyển sang tab sổ PDF 300 trang mẫu thấy nội dung trong khoảng 100 ms (nền PDF có thể hiện bản xem
  trước trước).

### Thanh tab — giao diện

```
 ● ● ●  ╭─────────────────╮ ┊ ▤ Sơ đồ ôn thi •  ┊ ▦ Thư viện      ┊   ＋     ⌄
        │ 📓 Giải tích 1 ✕ │
────────╯                  ╰──────────────────────────────────────────────────
  ‹ Thư viện   ▤   Giải tích 1                   ✓ Đã lưu   ↶  ↷ │ ＋  ⇪  ?
```

- Thanh tab cao **36 pt**, trải hết chiều ngang cửa sổ (trên cả thanh bên thư viện), **luôn hiện**. Đèn giao thông
  căn giữa theo chiều dọc trong hàng này; tab bắt đầu sau đèn giao thông.
- Thanh trên cùng của editor (48 pt) và đầu thư viện nằm **dưới** thanh tab, **bỏ** khoảng chừa cho đèn giao thông.
  Thanh bên thư viện bỏ khoảng trống trên cùng dành cho đèn giao thông.
- Nền thanh tab chìm hơn `Theme.chrome` một bậc; có vạch mảnh (`Theme.hairline`) dưới đáy, **trừ** dưới tab đang
  chọn.
- **Tab đang chọn:** bo hai góc trên (khoảng 8 pt), cùng màu với dải nội dung ngay bên dưới để trông như mọc ra từ
  đó, chữ `textPrimary` đậm vừa, luôn có nút ✕.
- **Tab khác:** không nền, chữ `textSecondary`, ngăn nhau bằng vạch dọc mảnh (ẩn vạch cạnh tab đang chọn/đang rê);
  rê chuột → nền sáng nhẹ + hiện ✕.
- **Trong tab:** biểu tượng loại (sổ tay `book.closed`, bảng trắng `scribble.variable`, thư viện
  `square.grid.2x2`), tên (cắt "…", tooltip tên đầy đủ), chấm • khi có thay đổi chưa lưu (chấm đỏ khi lưu lỗi), vòng
  xoay nhỏ khi đang mở sổ hoặc tab đang nhập/xuất. Chấm • nhường chỗ cho ✕ khi rê chuột.
- **Độ rộng:** chia đều, 120–220 pt; không đủ chỗ ở 120 pt → cuộn ngang, tự cuộn tới tab đang chọn; nút **⌄** ở cuối
  thanh (chỉ hiện khi tràn) mở menu liệt kê mọi tab. Nút **＋** ngay sau tab cuối = tab mới (thư viện).
- Vùng trống của thanh tab kéo được cửa sổ; bấm đúp = hành vi bấm đúp thanh tiêu đề của hệ thống.
- Sáng/tối đều chăm chút; tôn trọng "giảm chuyển động" (tắt hoạt ảnh trượt, chỉ đổi chỗ).
- Toàn màn hình: thanh tab vẫn ở trên cùng, không có đèn giao thông, tab bắt đầu sát lề trái (12 pt).
- Tiêu đề cửa sổ (Mission Control, menu Window) = tên tab đang chọn; tab thư viện = "InkNote".

### Tương tác với tab

- Bấm tab = chọn. Bấm chuột giữa hoặc ✕ = đóng.
- Menu chuột phải trên tab: "Đóng tab", "Đóng các tab khác", "Đóng các tab bên phải", "Chuyển sang cửa sổ mới".
- Menu chuột phải trên thẻ thư viện: "Mở trong tab mới", "Mở trong cửa sổ mới". ⌘-bấm thẻ = mở trong tab mới.
- Bấm thẻ (thường) = mở sổ **ngay trong tab đó**, thay thư viện. Thẻ của sổ đang mở ở đâu đó có dấu "Đang mở"; bấm
  vào → chọn tab chứa nó và đưa cửa sổ đó lên trước (kể cả khi đang thu nhỏ).
- "Về thư viện" (⇧⌘L): lưu và đóng sổ, tab còn nguyên và hiện thư viện.
- Sổ tay mới (⌘N), bảng trắng mới (⌥⌘N), nhập tài liệu: tab đang ở thư viện → làm trong tab đó; tab đang mở sổ →
  sổ mới mở ở **tab mới** ngay bên phải.

### Phím tắt

| Phím | Việc |
|---|---|
| ⌘T | Tab mới (thư viện), ngay bên phải tab đang chọn |
| ⌃⌘N | Cửa sổ mới (một tab thư viện) |
| ⌘W | Đóng tab; tab cuối → đóng cửa sổ |
| ⇧⌘W | Đóng cửa sổ (mọi tab) |
| ⌃Tab / ⌃⇧Tab, ⇧⌘] / ⇧⌘[ | Tab kế / tab trước (vòng quanh) |
| ⌃1 … ⌃8, ⌃9 | Tab thứ 1…8, tab cuối |

Giữ nguyên ⌘N, ⌥⌘N, ⇧⌘N, ⇧⌘O, ⇧⌘L, ⌘E, ⌘= ⌘- ⌘0 ⌘1 (⌘1–9 không dùng cho tab vì ⌘0/⌘1 là thu phóng). Bảng phím tắt
(`ShortcutHelp`) và README thêm các phím mới.

### Kéo tab

- **Bắt đầu:** nhấn giữ tab và di quá ~4 pt.
- **Trong thanh:** tab đi theo con trỏ theo chiều ngang (kẹp trong thanh), các tab khác trượt chỗ theo thời gian thực
  (hoạt ảnh lò xo ngắn). Thả → chốt thứ tự.
- **Tách ra:** con trỏ rời thanh tab theo chiều dọc quá ngưỡng (~24 pt):
  - cửa sổ có ≥ 2 tab → tab rời khỏi cửa sổ cũ (cửa sổ cũ chọn tab bên cạnh), một **cửa sổ thật** mới cùng kích
    thước cửa sổ cũ xuất hiện, đặt sao cho tab của nó nằm dưới con trỏ đúng độ lệch lúc bấm, và chạy theo con trỏ;
  - cửa sổ chỉ có 1 tab → kéo tab là **kéo cả cửa sổ** đó (không tạo cửa sổ mới), và vẫn gộp được vào cửa sổ khác.
- **Trong lúc kéo, cửa sổ chạy theo hiển thị nội dung thật của tab** (view của tab chuyển sang, không chụp ảnh): dời
  cửa sổ là việc của WindowServer, không vẽ lại nội dung, nên vẫn kéo mượt với sổ nặng, và cửa sổ hiện dưới con trỏ
  ngay khi tách (chụp ảnh nội dung có lớp mờ tốn 0,2–1 s trên luồng chính).
- **Gộp:** con trỏ vào thanh tab của một cửa sổ InkNote khác (cửa sổ trên cùng tại điểm đó) → cửa sổ chạy theo ẩn
  đi, thanh đích mở khoảng trống đúng vị trí chèn; rời ra → cửa sổ chạy theo hiện lại. Thả trên thanh đích → tab chèn
  vào đó, được chọn, cửa sổ đích lên trước; cửa sổ tạm biến mất.
- **Thả ngoài mọi thanh tab** → cửa sổ mới ở lại chỗ thả, thành cửa sổ bình thường.
- **Esc khi đang kéo** → huỷ, tab về chỗ cũ (cửa sổ cũ, vị trí cũ).
- Cửa sổ nguồn hết tab sau khi gộp đi → đóng.
- Tab đang nhập/xuất (editor bận): được đổi thứ tự trong thanh, **không** được tách/gộp sang cửa sổ khác.
- Tách tab từ cửa sổ toàn màn hình → cửa sổ mới là cửa sổ thường. Gộp vào cửa sổ toàn màn hình bằng kéo: không hỗ
  trợ (khác Space).
- Nhiều màn hình: theo toạ độ màn hình, kéo sang màn hình khác bình thường.

### Đóng và lưu

- **Đóng tab:** chốt chữ đang nhập, lưu đồng bộ sổ của tab (`close()`), gỡ khỏi bảng sổ đang mở. Lưu lỗi → **không
  đóng** tab, báo lỗi kèm nút "Đóng không lưu".
- **Đóng cửa sổ** (⇧⌘W, nút đỏ, ⌘W ở tab cuối): lưu từng tab; tab nào lỗi → giữ cửa sổ, chọn tab đó, báo lỗi (có
  "Đóng không lưu"); các tab lưu được thì đóng.
- **Thoát app:** lưu mọi sổ ở mọi cửa sổ; có sổ lỗi → huỷ thoát, đưa tab đó lên trước, báo lỗi (có "Đóng không
  lưu"). Các sổ lưu được vẫn lưu.
- Đóng cửa sổ cuối cùng → thoát app (giữ hành vi hiện tại; cửa sổ thu nhỏ/ở Space khác vẫn tính là còn).
- Bỏ cơ chế "lưu khi bất kỳ cửa sổ nào đóng" (`willCloseNotification`) — thay bằng xử lý đóng theo từng cửa sổ/tab.

### Thư viện khi sổ đang mở ở nơi khác

- **Xoá**, **đổi tên** sổ đang mở: vô hiệu trên thẻ, gợi ý "Đang mở — đóng sổ trước". (Đổi tên trong editor vẫn
  dùng được.)
- **Nhân bản** sổ đang mở: lưu sổ đó trước rồi mới chép, để bản sao có thay đổi mới nhất.
- Mọi cửa sổ/tab thư viện thấy cùng danh sách và thumbnail cập nhật khi một sổ được lưu/đóng.

### Lệnh menu

- Lệnh nhắm vào tab đang chọn của cửa sổ đang ở trước (qua bộ quản lý cửa sổ). Lệnh cần sổ (Trang, Xuất, Thu phóng,
  Chèn ảnh, Về thư viện, Hoàn tác/Làm lại của sổ) chỉ bật khi tab đó đang mở sổ và không bận.
- ⌘T, ⌃⌘N, ⌘N, ⌥⌘N, nhập tài liệu luôn bật; không có cửa sổ nào → mở cửa sổ mới rồi chạy lệnh trong đó.
- Sheet/alert/panel mở trên đúng cửa sổ của tab.

### Cửa sổ

- `NSWindow` có tiêu đề ẩn, nội dung tràn dưới thanh tiêu đề (như hiện nay), `tabbingMode = .disallowed`, kích
  thước tối thiểu 980×640. Cửa sổ mới (⌃⌘N, "Mở trong cửa sổ mới", "Chuyển sang cửa sổ mới") đặt so le so với cửa
  sổ hiện tại. Khởi động: một cửa sổ, một tab thư viện.
- Mọi chỗ trong luồng thường dò cửa sổ bằng `NSApp.windows.first` / `NSApp.keyWindow` (đèn giao thông, toàn màn hình
  trong `EditorTopBar`) đổi sang cửa sổ của chính view đó.

### Công cụ DEBUG

- `SnapshotDriver`, `ScrollBench`, `BoardPanBench` chạy trên tab đang chọn của cửa sổ đầu tiên.
- `SnapshotDriver` thêm cảnh: cửa sổ có 3 tab (thư viện, sổ tay có chấm chưa lưu, bảng trắng) ở 1280 và 1024 pt,
  sáng/tối, và trạng thái tràn tab — dùng để duyệt giao diện thanh tab.

### Các điểm đã chốt sau bước đọc thử (lựa chọn của mình)

- **Bố cục dưới thanh tab:** nền của nội dung bên dưới (thanh trên cùng 48 pt của editor; thanh bên + nền thư viện)
  **kéo dài lên phía sau thanh tab** tới đỉnh cửa sổ. Thanh tab là một lớp nền chìm phủ lên, **khoét đúng hình tab
  đang chọn** để lộ nền bên dưới — nên tab đang chọn luôn "mọc" liền mạch từ nội dung, kể cả khi là thư viện và tab
  nằm vắt qua ranh giới thanh bên/nội dung. Thanh bên thư viện cao hết cửa sổ (phần trên nằm sau thanh tab).
- **Chuyển tab:** dựng lại view từ `NotebookEditor` là được. 100 ms là mục tiêu mềm: đo một lần bằng sổ PDF 300 trang
  mẫu và ghi lại; không phải điều kiện nghiệm thu, không làm cache riêng cho việc chuyển tab.
- **Kéo tab sang cửa sổ khác:** view canvas/`NSHostingView` **không** cần sống sót qua việc đổi cửa sổ; dựng lại từ
  editor (lịch sử hoàn tác, vị trí xem nằm trong editor).
- **Menu:** `InkNoteCommands` hiện đọc thẳng `state.editor`, không dùng `FocusedValue` — đổi sang đọc tab đang chọn từ
  bộ quản lý cửa sổ. Làm thử cách giữ menu (cảnh `Settings` mang `.commands` hay menu AppKit) ngay đầu giai đoạn 3.
- **Bận:** bận của editor là **theo tab** (đang nhập/xuất trong sổ đó): khoá lệnh cần sổ của tab đó và việc
  tách/gộp tab đó sang cửa sổ khác. Bận của thư viện là **chung**: khoá thao tác thay đổi thư viện ở mọi tab. Tab A
  nhập tài liệu thành sổ mới trong lúc tab B xuất PDF: được.
- **Vòng đời:** đóng cửa sổ cuối thì app thoát nên không cần xử lý bấm Dock để mở lại; cửa sổ thu nhỏ thì hành vi
  mặc định của AppKit (bấm Dock bỏ thu nhỏ) là đủ.
- **Rebase** nhánh lên `main` là bước 0. Không có test nào của `AppState`/`RootView` phải giữ; logic thuần chuyển vào
  `InkNoteCore` để test, phần giao diện kiểm tra tay + ảnh chụp.
- **Kiểu quan sát:** giữ `ObservableObject`/`@Published` như phần còn lại của code (macOS 14), không trộn `@Observable`.
- **Thứ tự giao theo giai đoạn**, mỗi giai đoạn build + test cụm xanh và app chạy được:
  0. rebase, gỡ phần tab gốc macOS;
  1. mô hình thanh tab, hình học, `OpenNotebookRegistry`, vị trí xem trong editor (Core + test);
  2. bộ quản lý cửa sổ + thanh tab tự vẽ trong một cửa sổ (chọn/đóng/＋/⌄/phím tắt), lệnh menu theo tab;
  3. nhiều cửa sổ, mở trong tab/cửa sổ mới, "Đang mở", quy tắc thư viện, đóng/thoát/lưu;
  4. kéo đổi thứ tự trong thanh;
  5. tách tab ra cửa sổ, gộp vào cửa sổ khác, Esc huỷ;
  6. ảnh chụp DEBUG, bảng phím tắt, README.

## Kiểm thử

- **Test đơn vị (`InkNoteCore`), chạy theo cụm bằng `swift test --filter <Cụm>`** (không chạy cả bộ sau mỗi bước;
  chạy cả bộ một lần ở cuối):
  - mô hình thanh tab: thêm/xoá/chuyển chỗ, chọn sau khi đóng, đóng tab cuối, chuyển tab giữa hai mô hình;
  - hình học: độ rộng tab theo chỗ trống, ngưỡng cuộn, vị trí chèn theo x (đầu/giữa/cuối, khi có cuộn), ngưỡng tách;
  - `OpenNotebookRegistry`: ghi trước khi đọc, mở trùng trả về chủ cũ, mở lỗi thì gỡ, đóng thì gỡ;
  - nhân bản sổ đang mở chứa thay đổi chưa lưu;
  - editor nhớ vị trí xem sổ tay qua lần gỡ/dựng lại view.
- **Build/test ghi log ra file trong scratchpad**, chỉ đọc dòng kết quả và lỗi.
- **Kiểm tra trong app thật:** 3 tab + 2 cửa sổ; đổi thứ tự; tách tab; gộp vào cửa sổ khác; Esc huỷ kéo; kéo cửa sổ
  1 tab gộp vào cửa sổ khác; lệnh menu đúng tab; ⌘W một tab không ảnh hưởng tab khác; thoát với 3 sổ có thay đổi rồi
  mở lại thấy đủ; sổ chuyển cửa sổ vẫn hoàn tác được; ảnh chụp thanh tab sáng/tối/toàn màn hình/tràn tab.

## Để người làm tự quyết

- Tên kiểu, cách chia file, cách tổ chức bộ quản lý cửa sổ.
- Cách giữ menu SwiftUI khi không còn `WindowGroup` cho cửa sổ chính (ví dụ cảnh `Settings` rỗng mang `.commands`, hoặc
  menu AppKit), miễn lệnh nhắm đúng tab.
- Cách theo dõi chuột khi kéo (vòng theo dõi sự kiện, event monitor…), cách chụp ảnh nội dung tab.
- Cách lưu vị trí xem của sổ tay trong editor.
- Chi tiết màu/khoảng cách thanh tab trong khuôn khổ `Theme` hiện có, miễn đạt mô tả trên ở cả sáng/tối, kể cả khi tab
  đang chọn là thư viện (phần dưới thanh tab là thanh bên + nền thư viện chứ không phải thanh trên cùng 48 pt).
- Giữ hay bỏ phần nào của hai commit tab gốc macOS trong `WindowChrome.swift`.
