# InkNote

Ứng dụng ghi chép viết tay mã nguồn mở cho **macOS 14+**, viết thuần **Swift + SwiftUI + AppKit**, không dùng thư viện ngoài.

InkNote có hai loại tài liệu: **sổ tay** (nhiều trang, cuộn dọc, viết được lên PDF) và **bảng trắng** (vô hạn, kéo và phóng tự do).
App được làm cho bảng vẽ không màn hình như XP-Pen hay Wacom (đọc lực nhấn qua `NSEvent.pressure`), nhưng chuột và trackpad cũng dùng tốt.
Dữ liệu nằm hoàn toàn trên máy của bạn, app không gửi gì ra mạng.

> Giao diện hiện chỉ có tiếng Việt.

![Thư viện](docs/images/library.png)

| Sổ tay | Bảng trắng |
|---|---|
| ![Sổ tay](docs/images/notebook.png) | ![Bảng trắng](docs/images/whiteboard.png) |

## Mục lục

- [Tính năng](#tính-năng)
- [Vẽ trên màn hình](#vẽ-trên-màn-hình)
- [Cài đặt](#cài-đặt)
- [Phím tắt](#phím-tắt)
- [Dữ liệu được lưu ở đâu](#dữ-liệu-được-lưu-ở-đâu)
- [Phát triển](#phát-triển)
- [Kiến trúc](#kiến-trúc)
- [Đóng góp](#đóng-góp)
- [Giới hạn đã biết](#giới-hạn-đã-biết)
- [Giấy phép và ghi công](#giấy-phép-và-ghi-công)

## Tính năng

### Viết và vẽ

- **5 loại bút** trên thanh công cụ dọc: bút máy, bút chì, bút dạ quang, nét đứt, bút bi.
  - Mỗi bút nhớ riêng màu và độ dày của nó; độ dày chỉnh tự do ("Độ dày tuỳ chọn…") và mỗi bút có 3 độ dày yêu thích do bạn tự đặt.
  - Bảng chọn màu có sẵn trong app, kèm các màu dùng gần đây.
  - Có thể bật hoặc tắt lực nhấn.
  - Nét được làm mượt (Gaussian + Catmull-Rom). Thanh "Chống run tay" (Tắt → Mạnh) trên thanh tuỳ chọn của bút và bút dạ quang lọc rung tay khi viết; mức đã chọn được ghi nhớ.
- **Bút dạ quang** tô dưới lớp mực và tự nắn thẳng; giữ `⇧` để nét luôn thẳng.
- **Hình**: đường thẳng, mũi tên, chữ nhật, elip, tam giác. Vẽ tay một hình rồi giữ bút đứng yên một lúc, app sẽ nắn thành hình chuẩn.
- **Tẩy** cả nét hoặc chỉ một phần nét.
- **Lasso**: khoanh để chọn, rồi kéo, đổi màu, nhân bản, xoá, cắt/chép/dán (giữa các sổ và với app khác dưới dạng PNG). Phóng cả vùng chọn theo tỉ lệ bằng tay nắm ở góc.
- **Ô chữ định dạng**: đậm, nghiêng, gạch chân, màu, tô nền, căn lề. Đổi được kích thước ô, và kéo lề ô để di chuyển.
- **Hoàn tác / làm lại** 300 bước.

### Sổ tay

- Các kiểu giấy: trơn, kẻ ngang, ô vuông, chấm, Cornell. Đổi được màu giấy. Khổ A4, A5, Letter.
- Thêm, nhân bản, xoá và sắp xếp trang. Thanh bên có ảnh thu nhỏ của các trang.
- Gõ số trang để nhảy tới trang đó.
- Phóng 25–400%.
- **Nhớ vị trí đang xem** (trang, chỗ cuộn, mức phóng) qua cả lần đóng tab và thoát app.

### Bảng trắng

- Kéo tự do. Phóng 5–800% quanh con trỏ (`⌘` + cuộn, hoặc chụm hai ngón).
- Bảng dựng theo ô lát chạy nền, nên vẫn mượt với bảng hàng chục nghìn nét.
- Nhớ vị trí và mức phóng lần cuối.

### Nhập và xuất

- **Nhập** PDF (giữ nền vector), Word (`.docx`/`.doc`), ODT, RTF/RTFD, HTML, TXT/Markdown và ảnh.
  - Word, RTF và văn bản được dàn trang A4 rồi nhập như PDF, nên bạn viết chú thích lên được.
  - Trong bảng trắng, tài liệu được chèn thành ảnh.
- **Kéo thả file** vào thư viện hoặc lên icon InkNote trên Dock để tạo mục mới:
  - mỗi tài liệu thành một sổ tay,
  - mọi ảnh trong một lần thả gộp thành một bảng trắng.

  InkNote cũng có trong menu "Mở bằng" của Finder.
- **Xuất** cả sổ ra PDF (vector, nét mực vẫn sắc nét), hoặc xuất từng trang ra PNG.

### Thư viện, tab và cửa sổ

- Thư viện có tìm theo tên, sắp xếp, đổi tên và nhân bản.
- **Đã xoá gần đây**: sổ bị xoá được giữ 30 ngày, trong thời gian đó khôi phục được.
- **Tab** như trình duyệt:
  - kéo tab để đổi thứ tự,
  - kéo tab ra thành cửa sổ mới, hoặc gộp vào cửa sổ khác,
  - tìm trong các tab đang mở và các tab vừa đóng.
- **Nhiều cửa sổ**. Chuột phải icon Dock để mở cửa sổ mới.
- Tự lưu sau 1,2 giây không thao tác. Khi đóng tab, đóng cửa sổ hoặc thoát app, mọi thay đổi được lưu trước; nếu lưu lỗi thì app báo, không im lặng bỏ qua.
- Giao diện sáng và tối.

### Cài đặt (⌘,)

Cài đặt là một trang cuộn trong **Thư viện**, hiện cạnh thanh bên. Mở bằng `⌘,`, bằng dòng "Lưu trên máy này · Cài đặt" ở cuối thanh bên, hoặc bằng "Cài đặt…" trong menu của biểu tượng trên thanh menu. Các nút bật tắt là công tắc.

- **Đóng cửa sổ cuối cùng không thoát InkNote**: InkNote vẫn chạy trên thanh menu. Biểu tượng Dock biến mất; "Mở InkNote", "Cài đặt…" và "Thoát InkNote" nằm trong menu của biểu tượng.
- **Mở InkNote khi đăng nhập máy**: mở cửa sổ bình thường sau khi đăng nhập.
- **Bút mặc định** và **Chữ mặc định**: áp dụng ở mỗi lần mở app. Đổi bút hay định dạng chữ trong một sổ chỉ có tác dụng đến khi thoát app, lần mở sau lại về mặc định.
- **Thư mục lưu sổ**: "Đổi…" chuyển cả thư viện sang thư mục khác, "Mặc định" chuyển về Application Support, "Hiện trong Finder" nằm ngay trong dòng này.
  - Thư viện cũ chỉ bị xoá sau khi mọi mục đã được chép và kiểm tra khớp bản gốc. Nếu có lỗi, bản chép bị gỡ và thư viện cũ vẫn được dùng.
  - Nếu thư mục đích đã có thư viện InkNote, app hỏi rồi dùng luôn thư viện đó thay vì chuyển (thư viện hiện tại vẫn ở chỗ cũ).
  - Nếu ổ chứa thư mục đang không cắm khi mở app, app báo và cho chọn thư mục khác hoặc dùng thư mục mặc định, không tạo gì ở đường dẫn cũ.
  - Khi đặt `INKNOTE_LIBRARY_ROOT`, biến này luôn thắng; trang hiện đường dẫn của nó và khoá "Đổi…" và "Mặc định".
- Nhóm **Vẽ trên màn hình** nằm cuối trang, có **Sẵn sàng khi đăng nhập máy**: InkNote chạy nền, chỉ có biểu tượng trên thanh menu, không cửa sổ, không Dock. Bấm `⌃⌥D` để vẽ mà không cần mở InkNote. Nếu macOS cần duyệt, trang hiện nút "Mở Cài đặt hệ thống".

## Vẽ trên màn hình

Vẽ lên mọi màn hình bằng chính bộ công cụ của sổ tay (bút, dạ quang, hình, tẩy, lasso, chữ), kể cả khi đang dùng app khác.

- Bật bằng `⌃⌥D` ở bất kỳ đâu, nút "Vẽ trên màn hình" ở thư viện, mục trong menu Cửa sổ hoặc biểu tượng trên thanh menu. Tắt bằng nút ⏻ trên thanh công cụ nổi hoặc biểu tượng trên thanh menu. `⌃⌥D` không cần quyền Trợ năng.
- Hai chế độ: **Vẽ** (nét vẽ ngay trên màn hình) và **Dùng máy** (chuột, bàn phím đi xuyên xuống app bên dưới, nét đã vẽ vẫn hiện). `⌃⌥D` đổi qua lại giữa hai chế độ.
- Chọn **Cuộn** (hoặc phím `G`) cũng là Dùng máy, vì trên màn hình không có gì để cuộn. Bấm lại một công cụ vẽ để trở về Vẽ.
- Nét vẽ được lưu theo từng màn hình và còn nguyên sau khi tắt lớp vẽ hoặc mở lại app.

## Cài đặt

### Tải bản dựng sẵn

Bản dựng sẵn chạy trên máy Mac dùng chip Apple (M1 trở lên), macOS 14 trở lên.

1. Tải file `InkNote-<phiên bản>-arm64.zip` ở trang [Releases](https://github.com/vietbevis/InkNote/releases/latest).
2. Giải nén, rồi kéo `InkNote.app` vào thư mục **Applications**.
3. Mở app. App chưa được Apple công chứng (notarize), nên lần đầu macOS sẽ chặn:
   - **macOS 15 trở lên**: mở **Cài đặt hệ thống → Quyền riêng tư & Bảo mật**, kéo xuống, bấm **Vẫn mở** cạnh dòng về InkNote, rồi xác nhận.
   - **macOS 14**: chuột phải vào `InkNote.app`, chọn **Mở**, rồi bấm **Mở** lần nữa.

   Cách khác là gỡ cờ cách ly bằng Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/InkNote.app
   ```

Chỉ lần mở đầu cần làm vậy. Máy Mac chip Intel chưa có bản dựng sẵn; bạn build từ mã nguồn.

### Build từ mã nguồn

Cần:
- macOS 14 Sonoma trở lên,
- Xcode 15+ hoặc Command Line Tools có Swift 5.9+.

```bash
git clone https://github.com/vietbevis/InkNote.git
cd InkNote
./build_app.sh install        # build bản release rồi chép vào ~/Applications/InkNote.app
```

Bỏ chữ `install` nếu bạn chỉ muốn build: app nằm ở `build/InkNote.app`. Script build cho Apple Silicon (`arm64`) và ký ad-hoc. Trên máy Intel, sửa `--arch arm64` trong `build_app.sh` thành `--arch x86_64`.

## Phím tắt

Nút `?` ở góc trên bên phải trong sổ hoặc bảng mở bảng phím tắt đầy đủ.

| Phím | Việc |
|---|---|
| `P` `H` `S` `E` `L` `T` `G` | Bút · Dạ quang · Hình · Tẩy · Lasso · Chữ · Cuộn |
| `B` `C` `M` `N` | Bút bi · bút chì · bút máy · nét đứt |
| `⌃⌥D` | Bật vẽ trên màn hình, rồi đổi Vẽ / Dùng máy (toàn hệ thống) |
| giữ `Space` | Tạm chuyển sang cuộn |
| `⌘Z` / `⇧⌘Z` | Hoàn tác / làm lại |
| `⌘X` `⌘C` `⌘V` | Cắt · chép · dán (vùng chọn, ảnh, file, chữ) |
| `⌘D` · `⌫` · `Esc` | Nhân bản · xoá · bỏ chọn |
| `⌘B` `⌘I` `⌘U` | Đậm · nghiêng · gạch chân (khi đang gõ chữ) |
| `⌘=` `⌘-` | Phóng to · thu nhỏ |
| `⌘0` · `⌘1` | Vừa chiều rộng (bảng trắng: vừa nội dung) · 100% |
| `⌘N` · `⌥⌘N` | Sổ tay mới · bảng trắng mới |
| `⇧⌘N` · `⇧⌘I` · `⇧⌘O` · `⌘E` | Trang mới · chèn ảnh · nhập PDF/Word · xuất PDF |
| `⇧⌘L` | Về thư viện |
| `⌘,` | Cài đặt (trang trong Thư viện) |
| `⌘T` · `⌃⌘N` | Tab mới · cửa sổ mới |
| `⌘W` · `⇧⌘W` | Đóng tab · đóng cửa sổ |
| `⌃Tab` / `⌃⇧Tab` (hoặc `⇧⌘]` / `⇧⌘[`) | Tab kế / tab trước |
| `⌃1`…`⌃8` · `⌃9` | Tab thứ 1…8 · tab cuối |
| `⇧⌘A` | Tìm tab |

## Dữ liệu được lưu ở đâu

Thư viện mặc định nằm ở `~/Library/Application Support/InkNote/`. Đổi thư mục này trong Cài đặt (⌘,); biến `INKNOTE_LIBRARY_ROOT` luôn thắng thư mục đã chọn. Nút **Lưu trên máy này** ở cuối thanh bên mở Cài đặt; mở thư mục này trong Finder bằng Cài đặt › Thư mục lưu sổ › **Hiện trong Finder**.

Mỗi sổ là một thư mục `<uuid>/` chứa các file (trong thư mục mặc định, các thư mục này nằm dưới `Notebooks/`; thư mục bạn chọn chứa chúng trực tiếp):

| File | Nội dung |
|---|---|
| `notebook.json` | Bản chụp đầy đủ của sổ: tiêu đề, ngày, loại (`notebook`/`whiteboard`), các trang, nét, ô chữ và ảnh. |
| `journal.bin` | Nhật ký các thay đổi kể từ bản chụp gần nhất. Khi mở, app đọc `notebook.json` rồi áp lần lượt nhật ký. |
| `meta.json` | Bản tóm tắt để thư viện liệt kê nhanh. |
| `view.json` | Vị trí đang xem của sổ tay: trang, độ lệch trong trang, mức phóng. |
| `camera.json` | Vị trí nhìn và mức phóng của bảng trắng. |
| `thumb.png` | Ảnh bìa. |
| `assets/` | Bản gốc các PDF và ảnh mà trang tham chiếu tới. |

- **Lưu theo nhật ký**: mỗi lần tự lưu chỉ nối thêm phần thay đổi vào `journal.bin` (thêm một nét ≈ vài trăm byte), không ghi lại cả `notebook.json`. Khi nhật ký vượt khoảng ¼ dung lượng `notebook.json` (tối thiểu 256 KB), app gộp tất cả thành một `notebook.json` mới rồi xoá nhật ký.
- Mỗi bản ghi nhật ký có độ dài và mã CRC32. Nếu mất điện giữa lúc ghi, bản ghi cuối bị cụt sẽ bị bỏ qua và các lần lưu trước vẫn còn. Nếu gặp bản ghi hỏng ở giữa file, app giữ nguyên bản gốc thành `journal.bin.recovered-<thời điểm>` trước khi ghi tiếp.
- `notebook.json` được ghi nguyên tử (file tạm, `F_FULLFSYNC`, đổi tên). Thao tác lưu của mỗi sổ chạy tuần tự trên một hàng đợi I/O riêng.
- `view.json` và `camera.json` ghi tách khỏi `notebook.json`, nên cuộn hay phóng không bị tính là sửa sổ.
- Điểm của mỗi nét lưu dạng nhị phân: các bộ ba Float32 little-endian (x, y, lực nhấn), mã hoá base64 trong JSON.
- Sổ bị xoá chuyển vào `Notebooks/.trash/` và bị xoá hẳn sau 30 ngày.
- Đọc được dữ liệu của các bản cũ: khoá `pts`, sổ chưa có `kind`, trường `boardCamera` cũ, sổ thiếu `meta.json`.

Muốn sao lưu, bạn chỉ cần chép cả thư mục thư viện.

## Phát triển

```bash
swift build                   # bản debug
swift test                    # toàn bộ test (InkNoteCoreTests)
./build_app.sh                # đóng gói build/InkNote.app (release, arm64, ký ad-hoc)
open Package.swift            # mở bằng Xcode
```

Tạo thư viện mẫu rồi mở app trên đó, để không đụng tới thư viện thật. Thư viện mẫu gồm sổ PDF khoảng 300 trang, sổ viết tay và bảng trắng 50.000 nét.

```bash
.build/debug/InkNote --generate-samples /tmp/samplelib
INKNOTE_LIBRARY_ROOT=/tmp/samplelib .build/debug/InkNote
```

### Biến môi trường

| Biến | Tác dụng |
|---|---|
| `INKNOTE_LIBRARY_ROOT` | Dùng thư mục này làm thư viện thay cho Application Support (có tác dụng cả với bản release). Nếu thư mục không dùng được, app cảnh báo rồi dùng thư viện mặc định. |
| `INKNOTE_SNAPSHOT_DIR` | Chỉ bản debug. App tự chạy các kịch bản giao diện, chụp cửa sổ của chính nó vào thư mục này rồi thoát. Bắt buộc phải đặt cùng `INKNOTE_LIBRARY_ROOT`; app từ chối chạy kịch bản trên thư viện thật. |
| `INKNOTE_SNAPSHOT_ONLY` | Chỉ chạy một kịch bản: `main`, `tabs`, `switch`, `windows`, `drag`, `keep`, `tabanim`, `tabsearch`, `trash`, `clipboard`, `scale`, `shapes`, `pens`, `widthpicker`, `textmove`, `gotopage`, `viewpos`, `journal`, `lifecycle`. |
| `INKNOTE_SETTINGS_PROBE` | Chỉ bản debug. Đường dẫn file JSON: app mở Cài đặt, tự kiểm tra rồi ghi kết quả (`true`/`false`) vào đó. Cần `INKNOTE_LIBRARY_ROOT` trỏ vào thư mục tạm; không thì từ chối (`{"refused":true}`). |
| `INKNOTE_SETTINGS_PROBE_PHASE` | Pha của probe Cài đặt: `main` (mặc định), `login` (mô phỏng khởi động lúc đăng nhập, chế độ nền), `login-window` (đăng nhập có cửa sổ). |
| `INKNOTE_FAKE_LOGIN_LAUNCH` | Chỉ bản debug. Đặt `1` để app coi như vừa được mở lúc đăng nhập. |
| `INKNOTE_SNAPSHOT_APPEARANCE` | `light` hoặc `dark`: ép giao diện sáng hoặc tối khi chụp. |

Ví dụ chạy kịch bản kiểm tra tính năng nhớ vị trí xem. Mỗi kịch bản in ra các dòng `SNAP …` và lưu ảnh chụp vào thư mục chỉ định:

```bash
INKNOTE_LIBRARY_ROOT=/tmp/snaplib INKNOTE_SNAPSHOT_DIR=/tmp/snap INKNOTE_SNAPSHOT_ONLY=viewpos .build/debug/InkNote
```

Kịch bản giao diện là cách kiểm tra phần app (target `InkNote`), vì phần này không có unit test.

## Kiến trúc

`Package.swift` có hai target chính:

- **`InkNoteCore`**: phần không có UI. Gồm mô hình dữ liệu, lưu trữ, dựng hình, nhập tài liệu, logic tab, và `NotebookEditor` (trạng thái, mọi thao tác, hoàn tác, tự lưu). Phần lớn logic nằm ở đây và có test trong `Tests/InkNoteCoreTests`.
- **`InkNote`**: app. SwiftUI cho thư viện, thanh công cụ và thanh trang. AppKit cho canvas nhận bút (`PageCanvasView`, `NotebookCanvas`, `WhiteboardView`) và cho cửa sổ/tab (`WindowManager`, `InkWindowController`, thanh tab tự vẽ).

```
Sources/InkNoteCore/{Models,Geometry,Rendering,Storage,Import,Editor,Tabs}
Sources/InkNote/{App,Canvas,Whiteboard,Editor,Library,Tabs,Theme,Views,Windows}
Tests/InkNoteCoreTests
```

Một số lựa chọn về hiệu năng:

- **Ảo hoá trang**: sổ hàng trăm trang chỉ giữ tối đa 16 view trang. View được tái sử dụng, và trang đang vẽ hoặc đang gõ chữ không bị thu hồi.
- **`PDFRenderService`**: dựng ảnh PDF bất đồng bộ theo các mức độ phân giải luỹ thừa 2, có cache giới hạn theo dung lượng và gộp các yêu cầu trùng nhau. Luồng chính không bao giờ dựng PDF.
- **Bảng trắng theo ô lát**: `BoardTileStore` dựng các ô 512 px ở nhiều mức phóng, ngoài luồng chính. Khi nội dung đổi, các ô đang dựng dở bị huỷ.
- **`SpatialGrid`**: chỉ mục không gian giúp tẩy, chọn và vẽ lại trên 50.000 nét mà không phải quét hết.
- **Tab nền**: tab không hiển thị không vẽ và không nhận phím. View của tab nền bị bỏ khi tab rảnh 10 phút, khi có hơn 6 view, hoặc khi máy thiếu bộ nhớ.
- **Ngoài luồng chính**: ảnh thu nhỏ, giải mã ảnh, nhập/xuất, mở sổ và ghi đĩa.

## Đóng góp

Rất hoan nghênh báo lỗi, đề xuất và pull request.

- **Báo lỗi**: mở một [issue](https://github.com/vietbevis/InkNote/issues), ghi:
  - phiên bản macOS,
  - bạn dùng bảng vẽ, chuột hay trackpad,
  - các bước để tái hiện lỗi.

  Nếu được, đính kèm một sổ mẫu nhỏ, nhớ bỏ nội dung riêng tư trước.
- **Pull request**:
  - Giữ đúng nguyên tắc không dùng thư viện ngoài.
  - Logic mới nên đặt trong `InkNoteCore`, kèm test.
  - Thay đổi giao diện nên kèm ảnh chụp, hoặc một kịch bản SNAP nếu đó là tương tác phức tạp.
  - Chạy `swift test` và để toàn bộ test qua trước khi gửi.
- **Quy ước**:
  - Chuỗi giao diện bằng tiếng Việt.
  - Commit theo dạng `feat(phạm-vi): …` / `fix(phạm-vi): …`.
- Các bản thiết kế và kế hoạch của từng tính năng nằm trong `docs/superpowers/`.

## Giới hạn đã biết

- Chỉ chạy trên macOS 14 trở lên. Bản dựng sẵn chỉ có cho Apple Silicon, ký ad-hoc và chưa notarize, nên lần đầu mở phải cho phép thủ công (xem [Cài đặt](#cài-đặt)).
- Giao diện chỉ có tiếng Việt.
- Không có đồng bộ iCloud. Mỗi sổ chỉ mở được ở một tab tại một thời điểm.
- Chưa có nhận dạng chữ viết tay, và chưa tìm được nội dung bên trong sổ (thư viện chỉ tìm theo tên).
- Lịch sử hoàn tác chỉ giữ trong lúc sổ đang mở, đóng sổ là mất.
- Mở bảng trắng rất lớn (50.000 nét, khoảng 15 MB JSON) phải đọc và giải mã hết một lần, mất khoảng ⅓ giây; app chưa tải theo từng phần. Việc lưu thì không còn ghi lại cả file (xem [Dữ liệu được lưu ở đâu](#dữ-liệu-được-lưu-ở-đâu)).
- Sổ đã được bản mới sửa (có `journal.bin`) mà mở bằng bản cũ hơn 1.1 sẽ không thấy các thay đổi trong nhật ký.
- Tài liệu thả vào bảng trắng bị cắt ở 10 trang đầu và trở thành ảnh. PNG xuất ra tối đa 16384 px mỗi cạnh và khoảng 200 megapixel; vượt mức đó, app tự thu nhỏ ảnh và báo.
- PDF có mật khẩu chưa nhập được.

## Giấy phép và ghi công

InkNote phát hành theo [giấy phép MIT](LICENSE).

Thuật toán làm mượt nét, đường cong lực nhấn, nội suy Catmull-Rom và cách vẽ bút dạ quang được chuyển thể từ
[Scarlability](https://github.com/scarletthejiaqi/scarlability) của Scarlett He (giấy phép MIT). Thông báo bản quyền gốc nằm trong file [`LICENSE`](LICENSE).
