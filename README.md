# InkNote

Ứng dụng ghi chép viết tay cho **macOS 14+**, viết thuần **Swift + SwiftUI + AppKit**, không dùng thư viện ngoài.
Có hai loại tài liệu: **sổ tay** (nhiều trang, cuộn dọc) và **bảng trắng** (vô hạn, phóng to/thu nhỏ tự do).
Hỗ trợ bảng vẽ không màn hình như XP-Pen Deco 640 (lực nhấn qua `NSEvent.pressure`). Dữ liệu nằm hoàn toàn trên máy, không gửi gì ra mạng.

## Tính năng

- **Sổ tay**: giấy trơn / kẻ ngang / ô vuông / chấm / Cornell, màu giấy, A4/A5/Letter; thêm, nhân bản, xoá, sắp xếp trang; thanh trang có thumbnail; phóng to 25–400%.
- **Bảng trắng vô hạn**: kéo/cuộn tự do, zoom 5%–800% quanh con trỏ (⌘ + cuộn hoặc chụm), nhớ vị trí nhìn lần cuối (`camera.json`). Xuất ra vùng chứa nội dung.
- **Nhập tài liệu**: PDF (giữ nền vector), Word (.docx/.doc), ODT, RTF, HTML, TXT/MD, ảnh. Word/RTF/văn bản được dàn trang A4 bằng TextKit rồi nhập như PDF để viết chú thích lên được. Trong bảng trắng, tài liệu thả vào thành các ảnh (tối đa 10 trang mỗi tài liệu). Kéo thả hoặc ⌘V đều được.
- **Xuất**: PDF cả sổ (vector, nét mực vẫn sắc nét), PNG từng trang. Xuất chạy nền có lớp phủ "đang bận"; PNG giới hạn 16384 px mỗi cạnh và ~200 megapixel, vượt thì tự thu nhỏ và báo.
- **Công cụ**: bút (lực nhấn, làm mượt Gaussian + Catmull-Rom), dạ quang (nằm dưới mực, tự nắn thẳng, giữ ⇧ để luôn thẳng), tẩy (cả nét hoặc từng phần), lasso (chọn, kéo, đổi màu, nhân bản, xoá, đổi cỡ ảnh/khung chữ), chữ, cuộn.
- **Khác**: undo/redo (300 bước, theo diff từng trang), tự lưu sau 1,2 giây và lưu lại khi đóng, thư viện có tìm kiếm/đổi tên/nhân bản/xoá (vào Thùng rác), giao diện sáng/tối. Chuỗi giao diện bằng tiếng Việt.

### Phím tắt

| Phím | Việc |
|---|---|
| `P` `H` `E` `L` `T` `G` | Bút · Dạ quang · Tẩy · Lasso · Chữ · Cuộn |
| giữ `Space` | Tạm chuyển sang cuộn |
| `⌘Z` / `⇧⌘Z` | Hoàn tác / làm lại |
| `⌘D` · `⌫` · `Esc` | Nhân bản · xoá · bỏ chọn vùng chọn |
| `⌘V` | Dán ảnh / file / chữ |
| `⌘=` `⌘-` `⌘0` `⌘1` | Phóng to · thu nhỏ · vừa chiều rộng (bảng: vừa nội dung) · 100% |
| `⇧⌘N` · `⇧⌘I` · `⇧⌘O` · `⌘E` | Trang mới · chèn ảnh · nhập PDF/Word · xuất PDF |
| `⌥⌘N` · `⌘N` · `⇧⌘L` | Bảng trắng mới · sổ mới · về thư viện |
| `⌘T` · `⌃⌘N` | Tab mới · cửa sổ mới |
| `⌘W` · `⇧⌘W` | Đóng tab · đóng cửa sổ |
| `⌃Tab` / `⌃⇧Tab` · `⇧⌘]` / `⇧⌘[` | Tab kế / tab trước |
| `⌃1`–`⌃8` · `⌃9` | Tab thứ 1–8 · tab cuối |

Nút `?` trên thanh trên mở bảng phím tắt đầy đủ.

## Kiến trúc

Hai target trong `Package.swift`:

- **`InkNoteCore`** (không có UI chính): mô hình dữ liệu, lưu trữ, dựng hình, nhập tài liệu, `NotebookEditor` (trạng thái + mọi thao tác + undo/redo + tự lưu), hình học camera/ô lát. Phần lớn logic kiểm thử được ở đây.
- **`InkNote`** (app): SwiftUI cho thư viện, thanh công cụ, thanh trang; AppKit cho canvas nhận bút (`PageCanvasView`, `NotebookCanvas`, `WhiteboardView`).

Hiệu năng:

- **Ảo hoá trang lười**: sổ nhiều trăm trang chỉ giữ tối đa 16 view sống; view được tái sử dụng (pool) theo `ViewRecyclingPolicy`, trang đang vẽ/nhập chữ không bị thu hồi.
- **`PDFRenderService`**: rasterise PDF bất đồng bộ, gom mật độ điểm ảnh vào các bucket luỹ thừa 2 (0,25 · 0,5 · 1 · 2 · 4 · 8), cache theo dung lượng, gộp yêu cầu trùng, có ảnh xem trước nhỏ làm placeholder. Luồng chính không bao giờ gọi `AssetStore.withPDF`.
- **Bảng trắng theo ô lát**: `BoardTileStore` dựng ô 512 px ở nhiều mức zoom (−6…3) ngoài main thread, huỷ theo epoch khi nội dung đổi; vùng chưa có ô vẽ vector tạm.
- **Chỉ mục không gian**: `SpatialGrid` (lưới 256 pt) giúp tẩy, chọn, dựng vùng bẩn trên 50.000 nét mà không quét hết.
- **Ngoài main thread**: dựng thumbnail (`ThumbnailService`), giải mã ảnh, nhập/xuất tài liệu, mở sổ, đổi tên/nhân bản và ghi đĩa (hàng đợi I/O theo từng sổ, ghi nguyên tử). Khi đóng cửa sổ hoặc về thư viện, chữ đang nhập, `camera.json` và sổ được chốt trước khi huỷ view.

Cấu trúc thư mục: `Sources/InkNoteCore/{Models,Geometry,Rendering,Storage,Import,Editor,Tabs}`, `Sources/InkNote/{App,Canvas,Whiteboard,Editor,Library,Tabs,Theme,Views,Windows}`, `Tests/InkNoteCoreTests`. `Windows/` giữ `WindowManager` (cửa sổ, tab đang chọn, bảng sổ đang mở, kéo tab), `InkWindowController` (một cửa sổ + dải tab: nội dung cửa sổ là một `NSView` thường, lớp tab `tabLayer` ở dưới, `WindowChromeHostingView` — thanh tab và ảnh chụp khi kéo — ở trên), `TabViewHost` (mỗi tab một `NSHostingView` riêng, chỉ ẩn/hiện khi đổi tab, đi theo tab sang cửa sổ khác) và `TabViewKeeper` (bỏ view của tab nền rảnh 10 phút, vượt 6 view hoặc khi áp lực bộ nhớ); `Tabs/` là thanh tab tự vẽ; `InkNoteCore/Tabs` là phần thuần logic (dải tab, hình học, máy trạng thái kéo, bảng sổ đang mở, chính sách giữ view của tab `TabViewRetention`).

## Build, test, chạy

Yêu cầu: macOS 14+, Swift 5.9+ (Xcode 15+ hoặc Command Line Tools).

```bash
swift build                   # debug
swift build -c release        # release
swift test                    # toàn bộ test (InkNoteCoreTests)
./build_app.sh                # đóng gói build/InkNote.app (release, arm64, ký ad-hoc)
./build_app.sh install        # build rồi chép vào ~/Applications
open Package.swift            # mở bằng Xcode
```

Sinh thư viện mẫu (sổ PDF ~300 trang, sổ kẻ ngang, bảng trắng ~50.000 nét) rồi thoát:

```bash
.build/debug/InkNote --generate-samples /tmp/samplelib
INKNOTE_LIBRARY_ROOT=/tmp/samplelib .build/debug/InkNote
```

### Biến môi trường (gỡ lỗi)

| Biến | Tác dụng |
|---|---|
| `INKNOTE_LIBRARY_ROOT` | Dùng thư mục này làm thư viện thay cho Application Support (có hiệu lực cả ở bản release). Thư mục không dùng được thì cảnh báo và lùi về mặc định. |
| `INKNOTE_SNAPSHOT_DIR` | Chỉ bản debug: app tự chụp cửa sổ (thư viện, sổ, các công cụ, bảng trắng) vào thư mục này rồi thoát. Bắt buộc kèm `INKNOTE_LIBRARY_ROOT`; từ chối chạy trên thư viện thật. |
| `INKNOTE_SNAPSHOT_APPEARANCE` | `light` hoặc `dark`: ép giao diện khi chụp. |
| `INKNOTE_SNAPSHOT_ONLY` | Chỉ bản debug: chỉ chụp một cảnh (`tabs`, `switch`, `windows`, `lifecycle`, `drag`, `keep`). |

## Định dạng lưu trữ

Mỗi sổ là một thư mục `~/Library/Application Support/InkNote/Notebooks/<uuid>/` (hoặc dưới `INKNOTE_LIBRARY_ROOT`):

| Tệp | Nội dung |
|---|---|
| `notebook.json` | Toàn bộ sổ: tiêu đề, ngày, `kind` (`notebook`/`whiteboard`), danh sách trang, nét, phần tử (chữ, ảnh). Nguồn chính khi mở. |
| `meta.json` | Bản tóm tắt (id, tiêu đề, ngày sửa, số trang, loại) để liệt kê thư viện nhanh. |
| `camera.json` | Camera của bảng trắng (offset, zoom); ghi riêng, gộp sau 0,8 s, không đánh dấu sổ đã sửa. |
| `thumb.png` | Ảnh bìa 320 px. |
| `assets/` | PDF và ảnh gốc được tham chiếu bởi trang/phần tử. |

- Mọi tệp ghi **nguyên tử**; lưu chạy trên hàng đợi I/O nối tiếp theo từng sổ.
- **Điểm nét nhị phân**: mỗi nét có khoá `p` = các bộ ba Float32 little-endian (x, y, lực nhấn), JSON ghi base64 (nhỏ hơn nhiều so với mảng số).
- **Tương thích cũ**: vẫn đọc khoá `pts` (mảng Float phẳng); sổ chưa có `kind` coi là sổ tay; trường `boardCamera` cũ trong `notebook.json` được chuyển sang `camera.json`; thiếu `meta.json` thì đọc từ `notebook.json`.

## Giới hạn đã biết

- Chỉ macOS 14 trở lên; build mặc định cho Apple Silicon (arm64) và chỉ ký ad-hoc.
- Bảng trắng có ảnh PNG xuất tối đa 16384 px/cạnh và ~200 MP; tài liệu thả vào bảng trắng bị cắt ở 10 trang và thành ảnh (không còn là PDF vector).
- PDF có mật khẩu không nhập được (báo lỗi). HTML/webarchive nhập trên main thread vì có thể dùng WebKit.
- Hoàn tác giữ 300 bước và chỉ trong phiên đang mở; đóng sổ là mất lịch sử.
- Mở một sổ rất lớn (bảng 50.000 nét ~15 MB JSON) cần đọc và giải mã toàn bộ file; có lớp phủ "đang mở" nhưng chưa tải theo phần.
- Một sổ chỉ mở được trong một editor tại một thời điểm; không có đồng bộ iCloud.
- Chưa có nhận dạng chữ viết tay, tìm kiếm trong nét viết, hay xuất PNG hàng loạt.

## Ghi công

Thuật toán làm mượt nét, đường cong lực nhấn, nội suy Catmull-Rom và cách vẽ dạ quang trong transparency layer
được chuyển thể từ [Scarlability](https://github.com/scarletthejiaqi/scarlability) (MIT License).
