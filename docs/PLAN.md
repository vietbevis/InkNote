# InkNote — Rà soát & kế hoạch nâng cấp (2026-11-24)

## 1. Rà soát hiện trạng (3.450 dòng, 11 file, 0 test)

### 1.1 Nguyên nhân giật lag khi mở PDF/Word nặng
| # | Vấn đề | Vị trí | Hậu quả |
|---|---|---|---|
| P1 | Tạo **một `PageCanvasView` cho mọi trang** ngay khi mở sổ | `CanvasCoordinator.layoutPages` | PDF 500 trang = 500 NSView + tracking area; mở sổ chậm, tốn RAM |
| P2 | Render nền PDF **đồng bộ trên main thread trong `draw()`**, tới 24 MP/trang | `PageCanvasView.ensureBackgroundCache` | Mỗi lần cuộn tới trang mới / đổi zoom là khựng 50–500 ms |
| P3 | Nhập Word/RTF/HTML: `NSAttributedString` + TextKit dàn trang **trên main thread** | `DocumentImporter`, `LibraryView.importAsNotebook`, `NotebookEditor.insertDocuments` | Beachball khi nhập file lớn; không có tiến trình |
| P4 | Thumbnail thanh bên render **đồng bộ trong `body` SwiftUI** (render cả trang PDF) | `PageThumb` → `editor.thumbnail(for:)` | Cuộn danh sách trang bị giật |
| P5 | Ảnh chèn vào giữ **NSImage full-res**, vẽ lại mỗi frame, cache không giới hạn | `AssetStore.image`, `drawElement` | Ảnh 48 MP làm mọi lần vẽ chậm, RAM phình |
| P6 | `AssetStore` cache PDF/ảnh bằng `Dictionary` — không giới hạn, không thread-safe | `Storage.swift` | Không thể render nền ở background |
| P7 | Nét đang vẽ: mỗi sự kiện chuột dựng lại **toàn bộ** hình học nét (Catmull-Rom) | `PageCanvasView.draw` → `StrokeGeometry.make` | O(n²) theo độ dài nét — nét dài bị trễ |
| P8 | Mỗi lần vẽ duyệt **toàn bộ** nét của trang (lọc theo bounds) | `PageRenderer.drawStrokes` | Trang/bảng có hàng chục nghìn nét sẽ chậm |
| P9 | Undo lưu **bản sao cả `Page`** (300 bước) | `NotebookEditor.UndoEntry.page` | Với bảng trắng 50k nét: mỗi bước copy mảng 50k phần tử → O(n) mỗi nét + hàng trăm MB RAM |
| P10 | Lưu file: điểm nét ghi dạng JSON số thực, thumbnail render trên main mỗi lần lưu | `Stroke.encode`, `saveNow` | File to, encode/decode chậm; khựng nhẹ mỗi lần tự lưu |
| P11 | Xuất PDF đồng bộ trên main | `exportPDFWithPanel` | Treo UI khi xuất sổ lớn |

### 1.2 Thiếu tính năng
- **Không có bảng trắng vô hạn (infinite whiteboard).**
- Không có test (0 target test), logic dính chặt với AppKit view (`NotebookEditor` tham chiếu trực tiếp `PageCanvasView`, `NSOpenPanel`) → khó test.
- Không có tiến trình/huỷ khi nhập/xuất file lớn.

### 1.3 Giao diện
- Dùng nguyên control mặc định: thanh công cụ ngang dày đặc, thanh trạng thái liệt kê phím tắt, thư viện là lưới thẻ đơn giản, không phân loại, không hover, không dark-mode chăm chút.

### 1.4 Lỗi/điểm nhỏ khác
- Warning Swift 6 Sendable ở `saveNow`.
- `LibraryStore` cố định thư mục gốc → không test được.
- `PasteboardText` dán vào vị trí cố định (60,80) — trên bảng trắng phải dán tại tâm khung nhìn.

## 2. Hướng giải quyết (tham khảo Rnote, Xournal++, tldraw — xem `docs/OSS_NOTES.md`)

Nguyên tắc giống web: **chỉ render cái đang nhìn thấy (virtualization/culling), làm nặng ở background, hiển thị tạm bản mờ rồi thay bằng bản nét (progressive), cache có giới hạn bộ nhớ (LRU), dữ liệu nhị phân gọn.**

| Kỹ thuật | Áp dụng cho |
|---|---|
| Ảo hoá view trang (chỉ tạo view cho trang trong vùng nhìn ±1 màn hình, tái sử dụng view) | P1 |
| `PDFRenderService`: render nền PDF trên hàng đợi nền theo "bậc scale" (lũy thừa 2), cache `NSCache` giới hạn theo byte, luôn có bản preview độ phân giải thấp, debounce khi zoom | P2 |
| Nhập/xuất trong `Task` nền + overlay tiến trình (HTML bắt buộc ở main vì WebKit) | P3, P11 |
| `ThumbnailStore` bất đồng bộ, cache theo (pageID, revision) | P4 |
| ImageIO downsampling (`CGImageSourceCreateThumbnailAtIndex`) theo kích thước hiển thị | P5 |
| `AssetStore` thread-safe (lock + `NSCache`) | P6 |
| `LiveStrokeBuilder`: thêm đoạn tăng dần O(1)/điểm, chỉ làm mượt khi nhấc bút | P7 |
| `SpatialGrid` (lưới băm ô 256 pt) để cull khi vẽ, tẩy, lasso | P8 |
| Undo dạng **diff** (`PageDiff`: nét/phần tử bị xoá + thêm, kèm chỉ số) | P9 |
| Điểm nét lưu nhị phân Float32 (base64 trong JSON, vẫn đọc được định dạng cũ), thumbnail render nền | P10 |
| **Bảng trắng vô hạn**: `Camera` (offset+zoom), **tile cache** 512 px theo mức zoom (LOD), render tile ở background, tile thiếu thì phóng tạm tile mức thô hơn; nét mới/đang vẽ vẽ ở lớp overlay | Tính năng mới |

## 3. Kiến trúc đích

```
Package.swift
Sources/InkNoteCore/        (library, không phụ thuộc SwiftUI view)
  Models/      Models.swift (+ NotebookKind), PageDiff.swift
  Storage/     AssetStore.swift (thread-safe, ImageIO), NotebookIO.swift, LibraryStore.swift (root inject được)
  Geometry/    InkMath.swift, StrokeOps.swift, SpatialGrid.swift, LiveStrokeBuilder.swift, Camera.swift, TileMath.swift
  Rendering/   PageRenderer.swift, StrokeGeometry.swift, PDFRenderService.swift, ThumbnailService.swift
  Import/      DocumentImporter.swift, TextPaginator.swift
  Editor/      NotebookEditor.swift (+ protocol PageCanvasHost thay cho tham chiếu PageCanvasView)
Sources/InkNote/            (executable: App + UI)
  App/  Theme/  Library/  Editor/  Canvas/ (NotebookCanvas ảo hoá, PageCanvasView)  Whiteboard/ (WhiteboardView, TileCache)
Tests/InkNoteCoreTests/     XCTest
```

## 4. Các bước triển khai (tuần tự, mỗi bước build + test xanh)

- **A. Tái cấu trúc + nền móng test** — tách `InkNoteCore`, thêm test target, test cho logic hiện có.
- **B. Lớp dữ liệu** — `NotebookKind`, mã hoá nhị phân, `PageDiff` undo, `SpatialGrid`, `AssetStore` thread-safe + ImageIO, `NotebookEditor` vào Core qua protocol, API nhập/xuất async. Test.
- **C. Hiệu năng sổ tay** — `PDFRenderService`, ảo hoá trang, `LiveStrokeBuilder`, cull bằng grid, thumbnail async, lưu nền, overlay tiến trình. Test service.
- **D. Bảng trắng vô hạn** — `Camera`, `TileMath`, `TileCache`, `WhiteboardView` (pan/zoom trackpad, pinch, ⌘+cuộn, Space), mọi công cụ dùng lại `NotebookEditor`, tạo/mở từ thư viện. Test camera/tile.
- **E. Thiết kế lại giao diện** — `Theme` (màu, bo góc, bóng, typography, dark mode), thư viện có sidebar phân loại + thẻ bìa sổ + hover + nút "Mới" dạng menu, editor dạng canvas tràn viền với thanh công cụ nổi dạng capsule, tuỳ chọn công cụ theo ngữ cảnh, pill zoom/số trang nổi, popover phím tắt thay cho status bar.
- **F. Review + sửa + kiểm chứng cuối** — code review, test hiệu năng (XCTest `measure`) với 50k nét / PDF 300 trang, cập nhật README.

## 5. Định hướng giao diện (bước E)
- Cửa sổ `hiddenTitleBar`, nội dung tràn viền; thanh trên cùng tự vẽ bằng material, chừa chỗ cho nút đèn giao thông.
- Bảng màu: nền "giấy ấm" (light `#EEECE7`, dark `#1B1B1F`), accent chàm `#4F46E5` (khớp icon), bề mặt nổi = `.regularMaterial` + viền hairline + bóng mềm.
- Bo góc 10–14, khoảng cách theo thang 4/8/12/16/24, SF Pro + SF Rounded cho số.
- Công cụ: nút tròn 32 pt, chọn = nền accent + glyph trắng; swatch màu 20 pt có vòng chọn; độ dày hiển thị bằng chấm thật.
