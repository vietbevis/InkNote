# InkNote

App ghi chép viết tay kiểu GoodNotes cho **macOS**, viết thuần **Swift + SwiftUI + AppKit**, không có thư viện ngoài.
Thiết kế để dùng với bảng vẽ không màn hình như **XP-Pen Deco 640** (nhận lực nhấn của bút qua `NSEvent.pressure`).

## Tính năng

| Nhóm | Có gì |
|---|---|
| **Bút** | Lực nhấn từ bảng vẽ (bật/tắt), 6 màu + màu tuỳ chọn, 4 cỡ, làm mượt Gaussian + nội suy Catmull‑Rom |
| **Dạ quang** | Luôn nằm dưới mực, chỗ chồng nhau vẫn đều màu, tự nắn thẳng (giữ ⇧ để luôn thẳng) |
| **Tẩy** | Cả nét hoặc từng phần, chỉnh cỡ, có vòng tròn xem trước |
| **Lasso** | Khoanh để chọn nét/ảnh/chữ → kéo di chuyển, đổi màu, nhân bản (⌘D), xoá (Delete); kéo góc để đổi cỡ ảnh/khung chữ |
| **Chữ** | Bấm vào trang để gõ, chỉnh cỡ/màu; nháy đúp (công cụ Lasso) hoặc bấm (công cụ Chữ) để sửa |
| **Chèn** | Ảnh (PNG/JPG/HEIC…), **PDF**, **Word (.docx/.doc)**, ODT, RTF, HTML, TXT/MD. Kéo thả vào trang hoặc ⌘V |
| **Trang** | Giấy trơn/kẻ ngang/ô vuông/chấm/Cornell, màu giấy, A4/A5/Letter; thêm/nhân bản/xoá/sắp xếp; cuộn dọc liên tục |
| **Xuất** | PDF cả sổ (vector: nền PDF giữ nguyên, nét mực vẫn sắc nét), PNG từng trang |
| **Khác** | Undo/redo, tự lưu, thư viện có tìm kiếm/đổi tên/nhân bản/xoá (vào Thùng rác), phóng to 25–400% |

Cách nhập tài liệu: PDF giữ nguyên từng trang làm nền (vector). Word/RTF/HTML/TXT được dàn trang A4 bằng TextKit
thành PDF rồi nhập như PDF — nên bạn viết chú thích lên được như GoodNotes.

## Build

Yêu cầu: macOS 14+, Xcode 15+ (hoặc Command Line Tools có Swift 5.9+).

```bash
cd /Volumes/Data/Documents/InkNote
./build_app.sh            # → build/InkNote.app
./build_app.sh install    # build + copy vào ~/Applications
open build/InkNote.app
```

Mở bằng Xcode để sửa code: `open Package.swift` rồi bấm Run (▶︎).

Icon được vẽ bằng `scripts/make_icon.py` (Pillow) → `Resources/AppIcon.icns`.

## Phím tắt

| Phím | Việc |
|---|---|
| `P` `H` `E` `L` `T` `G` | Bút · Dạ quang · Tẩy · Lasso · Chữ · Cuộn (khi trang đang được chọn) |
| giữ `Space` | Tạm chuyển sang cuộn trang |
| `⌘Z` / `⇧⌘Z` | Hoàn tác / làm lại |
| `Delete` · `Esc` · `⌘D` | Xoá vùng chọn · bỏ chọn · nhân bản vùng chọn |
| `⌘V` | Dán ảnh / file / chữ |
| `⌘=` `⌘-` `⌘0` `⌘1` | Phóng to · thu nhỏ · vừa chiều rộng · 100% |
| `⇧⌘N` · `⇧⌘I` · `⇧⌘O` · `⌘E` | Trang mới · chèn ảnh · nhập tài liệu · xuất PDF |

## Mẹo cho XP-Pen Deco 640

- Cài driver XP-Pen cho macOS, cấp quyền **Accessibility** và **Input Monitoring** cho driver trong *System Settings → Privacy & Security*.
- Nếu dùng nhiều màn hình, trong driver hãy map bảng vẽ vào **một** màn hình (hoặc chỉ vùng cửa sổ InkNote) để nét không bị kéo dài.
- Gán 2 nút trên thân bút thành phím: ví dụ nút 1 = `E` (tẩy), nút 2 = `⌘Z` (hoàn tác) hoặc `Space` (giữ để cuộn).
- Nét quá mảnh/quá đậm khi nhấn nhẹ → chỉnh *Pressure curve* trong driver, hoặc tắt "Lực nhấn" trên thanh công cụ.

## Dữ liệu

Mỗi sổ tay là một thư mục trong `~/Library/Application Support/InkNote/Notebooks/<uuid>/`:
`notebook.json` (trang, nét, phần tử), `meta.json`, `thumb.png`, `assets/` (PDF, ảnh gốc). Không có gì gửi ra mạng.

## Cấu trúc code

```
Sources/InkNote/
  App/InkNoteApp.swift          App, menu, AppState
  Models/Models.swift           Notebook, Page, Stroke, PageElement…
  Models/Storage.swift          AssetStore, NotebookIO, LibraryStore
  Rendering/Rendering.swift     PageRenderer (màn hình, thumbnail, xuất PDF/PNG), StrokeGeometry, giấy kẻ
  Rendering/InkMath.swift       Làm mượt nét, đường cong lực nhấn, Catmull-Rom
  Import/DocumentImporter.swift PDF / Word / RTF / TXT / ảnh → trang
  Editor/NotebookEditor.swift   Trạng thái + mọi thao tác, undo/redo, tự lưu
  Canvas/PageCanvasView.swift   NSView nhận bút: vẽ, tẩy, lasso, chữ, kéo thả
  Canvas/NotebookCanvas.swift   NSScrollView (zoom, cuộn), xếp trang
  Views/                        Thư viện, thanh công cụ, danh sách trang
```

## Ghi công

Thuật toán làm mượt nét, đường cong lực nhấn, nội suy Catmull‑Rom và cách vẽ dạ quang trong transparency layer
được chuyển thể từ [Scarlability](https://github.com/scarletthejiaqi/scarlability) (MIT License).
