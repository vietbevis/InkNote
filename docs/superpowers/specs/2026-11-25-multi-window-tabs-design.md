# Nhiều cửa sổ và nhiều tab — thiết kế

Ngày: 2026-11-25 · Trạng thái: chờ duyệt

## Mục đích

Hiện tại mỗi lúc app chỉ mở được một sổ: mở sổ khác thì sổ đang mở bị đóng. Người dùng cần **cả hai**:
- **cửa sổ riêng** để đặt hai sổ/bảng cạnh nhau;
- **tab** để chuyển nhanh giữa nhiều sổ trong cùng một cửa sổ.

## Mục tiêu

1. Mỗi cửa sổ (mỗi tab) là một không gian độc lập: hiện thư viện hoặc một sổ/bảng, có trạng thái riêng.
2. Tab dùng **tab gốc của macOS** (như Finder/Pages): ⌘T, kéo tab ra thành cửa sổ, gộp cửa sổ, Ctrl+Tab, menu Window.
3. Lệnh menu (Xuất, Trang, Thu phóng, Hoàn tác, Về thư viện…) luôn tác động lên cửa sổ/tab đang được chọn.
4. Một sổ chỉ được mở **ở một nơi**. Mở lại sổ đang mở → đưa tab/cửa sổ chứa nó lên trước.
5. Không mất dữ liệu khi đóng một tab, một cửa sổ hay thoát app với nhiều sổ đang mở.

## Không làm (lần này)

- Khôi phục các tab/cửa sổ đang mở khi khởi động lại app.
- Giới hạn số sổ mở cùng lúc hay giải phóng bộ nhớ cho tab không hiển thị.
- Thanh tab tự vẽ (hướng B, xem dưới).
- Một sổ mở ở hai nơi cùng lúc (chia đôi màn hình cùng một sổ).

## Phản mục tiêu (dù chạy được vẫn coi là hỏng)

- Hai bộ soạn thảo cùng ghi một sổ → mất thay đổi.
- Lệnh menu chạy nhầm sang cửa sổ khác cửa sổ đang chọn.
- Thanh tab hệ thống đè lên thanh công cụ trên cùng, hoặc ba nút đèn giao thông nằm sai chỗ.
- Tạo sổ mới / bảng mới / nhập tài liệu mà lại đóng mất sổ đang mở ở cửa sổ đó.

## Các hướng đã cân nhắc

- **A. Tab gốc của macOS (đã chọn).** Mỗi tab là một cửa sổ `WindowGroup`, hệ thống gộp thành tab. Được miễn phí ⌘T,
  kéo tách/gộp, Ctrl+Tab, menu Window. Phần việc chính là tách trạng thái theo cửa sổ — việc mà hướng nào cũng phải làm.
  Rủi ro: thanh tab do hệ thống vẽ, phải khớp với cửa sổ đang ẩn thanh tiêu đề + thanh trên cùng tự vẽ + vị trí đèn giao
  thông tự đặt.
- **B. Thanh tab tự vẽ trong app.** Toàn quyền giao diện, nhưng phải tự làm kéo tab giữa cửa sổ, tách tab, sắp xếp, phím
  tắt — code gấp vài lần, dễ lỗi. Chỉ xét lại nếu bước kiểm tra giao diện của A cho kết quả không chấp nhận được.
- Người dùng chọn **A**.

## Hiện trạng code (những chỗ bị ảnh hưởng)

- `Sources/InkNote/App/InkNoteApp.swift`: `AppState` là `@StateObject` ở cấp `App`, dùng chung cho mọi cửa sổ; chỉ có
  một `editor`. `openAsync` đóng editor cũ trước khi mở sổ mới. `CommandGroup(replacing: .newItem)` đã thay mất lệnh
  "Cửa sổ mới". `InkNoteCommands` đọc `state.editor` trực tiếp.
- `AppState.init` lưu sổ khi **bất kỳ** cửa sổ nào đóng (`willCloseNotification`) và khi thoát (`willTerminate`) — chỉ
  cho một editor.
- `Sources/InkNote/Views/LibraryView.swift` (`RootView`): chọn hiện `EditorView` hay `LibraryView` theo `state.editor`;
  `.ignoresSafeArea(.container, edges: .top)`; tìm cửa sổ bằng `NSApp.windows.first(...)` để đặt lại đèn giao thông.
- `Sources/InkNote/Theme/WindowChrome.swift`: `WindowConfigurator` / `TrafficLights` đặt lại khung vùng chứa nút và vị
  trí ba nút theo thanh trên cùng 48 pt.
- `LibraryStore` (`Sources/InkNoteCore/Storage/LibraryStore.swift`): `rename`, `duplicate`, `delete` thao tác thẳng
  trên thư mục sổ, không biết sổ nào đang mở.
- Công cụ DEBUG (`SnapshotDriver`, `ScrollBench`, `BoardPanBench`) nhận `state` và tìm cửa sổ đầu tiên.

## Thiết kế

### Trạng thái theo cửa sổ

- Tách `AppState` thành:
  - **trạng thái cửa sổ** (`WindowState` hoặc tên tương đương): `editor`, sheet sổ mới, `errorMessage`, `editorBusy`.
    Mỗi cửa sổ tạo một bản riêng (`@StateObject` trong view gốc của cửa sổ).
  - **trạng thái chung của app**: `LibraryStore` (đã chung), bảng **sổ đang mở** (id sổ → cửa sổ đang giữ nó), trạng
    thái bận của thư viện.
- Lệnh menu lấy trạng thái của cửa sổ đang chọn qua `focusedSceneObject` / `FocusedValue`. Khi không có cửa sổ nào
  được chọn, các lệnh cần sổ bị vô hiệu.
- **Lựa chọn của mình:** trạng thái bận của thư viện (`libraryBusyMessage`) để **chung cả app**, để hai cửa sổ không
  chạy song song các tác vụ thư viện (đổi tên, nhân bản, nhập) trên cùng `LibraryStore`.

### Mở sổ

- Bấm thẻ trong thư viện: mở sổ **ngay trong tab đó** (thay thư viện), như hiện nay.
- Menu chuột phải trên thẻ: thêm "Mở trong tab mới" và "Mở trong cửa sổ mới". **Lựa chọn của mình:** ⌘-bấm thẻ = mở trong tab mới.
- Sổ đang mở ở tab/cửa sổ khác → không mở bản thứ hai, chỉ đưa tab/cửa sổ đó lên trước (kể cả khi nó đang thu nhỏ).
  Thẻ của sổ đang mở có dấu nhỏ "Đang mở".
- Bảng "sổ đang mở" được ghi **trước** khi bắt đầu đọc sổ (đọc là bất đồng bộ), để hai lần mở cùng lúc không lọt qua.
  Mở thất bại → xoá khỏi bảng.

### Tạo mới / nhập (lựa chọn của mình)

- "Sổ tay mới…" (⌘N), "Bảng trắng mới" (⌥⌘N), "Nhập PDF / Word / tài liệu…" khi đang **không** ở trong một sổ: hoạt
  động như hiện nay trong tab đó. Khi tab đang mở một sổ: sổ mới mở ở **tab mới**, không đóng sổ đang mở.
- Phím tắt mới: **⌘T** = tab mới (hiện thư viện); **⌃⌘N** = cửa sổ mới (hiện thư viện). (⌘N, ⌥⌘N, ⇧⌘N đã dùng.)

### Đóng và lưu

- "Về thư viện" (⇧⌘L): lưu và đóng sổ, tab giữ nguyên và hiện thư viện.
- Đóng tab/cửa sổ (⌘W, nút đỏ): lưu đồng bộ sổ của **chính cửa sổ đó** rồi gỡ khỏi bảng sổ đang mở. Lưu thất bại →
  báo lỗi như hiện nay (`close()` trả `false`).
- Thoát app: kết thúc nhập chữ dở và lưu đồng bộ **mọi** sổ đang mở.
- Đóng cửa sổ cuối cùng vẫn thoát app (giữ hành vi hiện tại).

### Thư viện khi sổ đang mở ở nơi khác (lựa chọn của mình)

Trước đây không xảy ra (thư viện bị ẩn khi có sổ mở); giờ thì có. Để tránh ghi đè:
- **Xoá** và **đổi tên** một sổ đang mở: vô hiệu trên thẻ, kèm gợi ý "Đang mở — đóng sổ trước" (đổi tên trong sổ vẫn
  dùng được nếu editor có lối đổi tên riêng).
- **Nhân bản** sổ đang mở: lưu sổ đó (flush) trước rồi mới sao chép, để bản sao có thay đổi mới nhất.
- Thumbnail/danh sách thư viện ở mọi cửa sổ cập nhật khi một sổ được lưu/đóng (đã có qua `library.reload()`, cần đảm
  bảo mọi cửa sổ thấy).

### Thanh tab và khung cửa sổ

- Cửa sổ cho phép gộp tab (`tabbingMode` mặc định/`.preferred` theo cài đặt hệ thống, `tabbingIdentifier` chung).
- Khi thanh tab hiện (≥ 2 tab hoặc người dùng bật "Show Tab Bar"): thanh tab nằm ngay dưới vùng tiêu đề, **thanh trên
  cùng của app phải dời xuống bên dưới thanh tab** chứ không bị che; đèn giao thông phải nằm đúng hàng tiêu đề. Khi
  thanh tab ẩn: giữ nguyên giao diện hiện tại (đèn giao thông căn giữa thanh trên cùng 48 pt).
- `TrafficLights` / `WindowConfigurator` phải xét trạng thái thanh tab; mọi chỗ tìm cửa sổ bằng `NSApp.windows.first`
  trong luồng thường (không phải DEBUG) đổi sang cửa sổ của chính view đó.
- Tiêu đề tab = tên sổ; tab thư viện = "InkNote" (đã có qua `WindowTitle`).
- Toàn màn hình: tab vẫn hoạt động như tab hệ thống.

### Thứ tự làm

1. **Kiểm tra giao diện trước tiên** (dựng thử nhanh): bật tab cho cửa sổ hiện tại, mở 2 tab, chụp màn hình cả chế độ
   sáng/tối và toàn màn hình. Nếu không thể làm thanh trên cùng + đèn giao thông hiển thị đúng → dừng, báo lại để cân
   nhắc hướng B.
2. Tách trạng thái theo cửa sổ + lệnh menu theo cửa sổ đang chọn.
3. Bảng sổ đang mở, mở trong tab/cửa sổ mới, các quy tắc thư viện.
4. Lưu khi đóng cửa sổ / thoát với nhiều sổ.

### Các điểm đã chốt thêm (lựa chọn của mình, sau bước đọc thử)

- **Phạm vi "một sổ một nơi":** áp dụng cho cả sổ tay lẫn bảng trắng. Bảng sổ đang mở dùng khoá là **id sổ (UUID)**,
  đúng id mà `LibraryStore` / `NotebookEditor.open(id:)` dùng.
- **Lệnh menu khi chưa có cửa sổ nào được chọn** (mọi cửa sổ đóng/thu nhỏ): ⌘T, ⌃⌘N luôn bật. ⌘N, ⌥⌘N, nhập tài liệu
  luôn bật: nếu không có cửa sổ đang chọn thì mở một cửa sổ mới rồi chạy lệnh trong đó. Các lệnh cần sổ (Trang, Xuất,
  Thu phóng, Về thư viện, Chèn ảnh) chỉ bật khi cửa sổ đang chọn có sổ mở.
- **Cơ chế mở tab/cửa sổ mới:** được dùng AppKit khi SwiftUI không đủ (ví dụ `addTabbedWindow` để gắn cửa sổ mới vào
  nhóm tab hiện tại); app đã dùng AppKit nhiều cho khung cửa sổ. Bước 1 (kiểm tra giao diện) là **cổng chặn**: bước
  2–4 chỉ làm khi bước 1 đạt.
- **Lưu thất bại khi đóng tab/cửa sổ:** **không đóng** tab đó, giữ sổ mở và báo lỗi, kèm lựa chọn "Đóng không lưu".
  Khi thoát app: nếu có sổ lưu thất bại thì huỷ việc thoát, đưa tab đó lên trước và báo lỗi (cũng có "Đóng không lưu").
  Các sổ lưu được thì vẫn lưu bình thường.
- **Sổ bị xoá/đổi chỗ ngoài app trong lúc đang mở:** không xử lý thêm (giữ hành vi hiện tại).
- **"Đóng cửa sổ cuối cùng thì thoát":** cửa sổ đang thu nhỏ hoặc ở Space khác vẫn tính là còn cửa sổ (đúng hành vi
  AppKit hiện tại).
- **Trạng thái bận của thư viện:** chỉ khoá các thao tác thay đổi thư viện (tạo, nhập, đổi tên, nhân bản, xoá) ở mọi
  cửa sổ. Mở một sổ đã có (trong tab này, tab mới hay cửa sổ mới) vẫn được phép.

## Kiểm thử

- Test đơn vị (InkNoteCore): bảng sổ đang mở (đăng ký trước khi đọc, mở trùng trả về chỗ cũ, mở lỗi thì gỡ); nhân bản
  sổ đang mở chứa thay đổi chưa lưu.
- Kiểm tra trong app thật: 2 tab + 2 cửa sổ; lệnh menu đúng cửa sổ; ⌘W một tab không ảnh hưởng tab khác; thoát app với
  3 sổ có thay đổi rồi mở lại thấy đủ; giao diện thanh tab sáng/tối/toàn màn hình.
- Công cụ DEBUG (`SnapshotDriver`, bench) vẫn chạy trên cửa sổ đầu tiên.

## Để người làm tự quyết

- Tên kiểu và cách tổ chức file của trạng thái cửa sổ / bảng sổ đang mở.
- Cách cụ thể để đẩy thanh trên cùng xuống dưới thanh tab (safe area, đo chiều cao thanh tab…), miễn đạt yêu cầu ở trên.
- Cách đưa tab/cửa sổ chứa sổ lên trước (`makeKeyAndOrderFront`, chọn tab trong `tabGroup`…).
