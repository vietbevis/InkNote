# Hộp chữ nhiều kiểu (rich text box) — thiết kế

Ngày: 2026-11-25 · Trạng thái: đã duyệt (người dùng: "ổn, làm luôn đi")

## Mục đích
Hộp chữ hiện chỉ có một kiểu cho cả hộp (cỡ, màu, cờ `bold` chưa có nút), tay nắm góc chỉ đổi bề rộng, không có nền.
Người dùng (soạn nội dung kiểu đề trắc nghiệm) cần: đổi rộng **và** cao hộp như ảnh chèn vào, style **từng đoạn bôi đen**
(cỡ, đậm, nghiêng, gạch chân, màu), màu nền hộp, căn lề.

## Mục tiêu
1. Chọn hộp chữ → viền đứt + **một** tay nắm góc dưới-phải, giống ảnh chèn vào. Kéo đổi cả rộng lẫn cao.
   Cao không nhỏ hơn chiều cao nội dung ở bề rộng đó (chữ không bao giờ bị che); kéo cao hơn thì giữ khoảng trống.
2. Kiểu theo đoạn: cỡ chữ, đậm, nghiêng, gạch chân, màu chữ.
3. Kiểu theo hộp: màu nền (hoặc không nền), căn trái/giữa/phải.
4. Áp kiểu theo ngữ cảnh:
   - đang soạn + có bôi đen → áp cho đoạn bôi đen;
   - đang soạn, không bôi đen → áp cho chữ gõ tiếp (typing attributes);
   - hộp đang được chọn (không soạn) → áp cho toàn bộ hộp, có hoàn tác;
   - không có gì → đổi kiểu mặc định cho hộp chữ mới.
5. Thanh tuỳ chọn của công cụ Chữ thể hiện trạng thái hiện tại (B/I/U đang bật, cỡ, màu) theo vùng bôi đen/hộp chọn.
6. Sổ cũ mở bình thường; hoạt động như nhau ở sổ tay và bảng trắng; xuất PDF/PNG giữ kiểu.

## Không làm (lần này)
Đổi phông chữ, tô nền theo đoạn, danh sách đánh số/gạch đầu dòng, 8 tay nắm, xoay hộp.

## Ràng buộc
- Vẽ ô bảng trắng chạy ở thread nền → dữ liệu chữ là value type Sendable, vẽ bằng CoreText, không AppKit trong đường vẽ.
- Hoàn tác theo diff (PageDiff) như hiện tại; macOS 14; chuỗi tiếng Việt; không phụ thuộc ngoài.
- Không làm hỏng hiệu năng (không đo/vẽ trong `body`, không tạo framesetter lặp vô ích khi kéo).

## Các cách đã cân nhắc
1. **Chữ thuần + danh sách đoạn kiểu (chọn).** JSON đọc được, diff/hoàn tác dễ, Sendable, vẽ off-main an toàn; file cũ = một đoạn.
2. RTF nhị phân: ít code nhưng khó diff, giải mã cần AppKit (không hợp vẽ tile nền), file phình.
3. Đánh dấu kiểu Markdown trong chuỗi: phải tự viết parser, màu/cỡ không có cú pháp chuẩn, lồng kiểu rối.

## Thiết kế
**Mô hình (InkNoteCore):**
- `TextStyle: Codable, Hashable, Sendable { fontSize, bold, italic, underline, color: RGBA }`.
- `TextRun { length: Int /* UTF-16 */, style: TextStyle }`.
- `TextContent` giữ các trường cũ (`string, fontSize, color, bold` = kiểu cơ sở/mặc định, vẫn ghi ra để bản cũ đọc được) và thêm:
  - `runs: [TextRun]?` — nil = cả chuỗi một kiểu cơ sở (file cũ);
  - `fill: RGBA?` — nền hộp;
  - `align: TextAlign` (`left|center|right`, mặc định left);
  - tất cả `decodeIfPresent`.
- Bất biến (chuẩn hoá): tổng `length` các run == độ dài UTF-16 của chuỗi; không run rỗng; hai run liền nhau khác kiểu.
  `normalized()` gộp/sửa; chuỗi rỗng → runs rỗng, kiểu gõ lấy từ kiểu cơ sở.
- Hàm thuần có test: `styles(in: NSRange)` (kiểu chung/hỗn hợp để hiển thị trạng thái nút),
  `applying(_ change: TextStyleChange, to range: NSRange?)` (nil = cả hộp).
  `TextStyleChange`: `.fontSize(CGFloat)`, `.fontSizeStep(+1/-1 theo dãy cỡ có sẵn)`, `.bold/.italic/.underline` (bật nếu đoạn chưa toàn bật, ngược lại tắt),
  `.color(RGBA)`, `.fill(RGBA?)`, `.align(TextAlign)`.

**Đo/vẽ (TextMetrics, CoreText):**
- Dựng CFAttributedString từ runs: font hệ thống theo cỡ/đậm/nghiêng (CTFont + symbolic traits), gạch chân `kCTUnderlineStyleAttributeName`,
  màu, căn lề qua `CTParagraphStyle`.
- `contentHeight(width)`; vẽ: nền (nếu có) là hình chữ nhật bo góc 6 phủ khung hiển thị **nới ra 8×6 pt**, rồi chữ.
  Một helper duy nhất `visualBounds(of element)` (khung + phần nới nền) dùng cho hit-test, dirty rect, tile invalidation, chỉ mục không gian.
- Cầu nối AppKit cho NSTextView: `attributedString(for:)` / `TextContent(from: NSAttributedString, base:)` (đọc font traits, gạch chân, màu).
  Round-trip phải giữ nguyên kiểu.

**Khung hộp:**
- `frame.height` = chiều cao hiển thị; luôn ≥ `contentHeight(frame.width)`.
- Gõ làm chữ dài hơn → hộp tự cao lên. Xoá bớt chữ thì hộp giữ chiều cao, người dùng kéo nhỏ lại được tới mức vừa chữ.
- Resize text (CanvasInteraction): `w = max(24, …)`, `h = max(contentHeight(w), original.height + dy)`. Ảnh giữ tỉ lệ như cũ.
- Vẽ chọn: viền đứt + một tay nắm góc giống ảnh (dùng chung code với ảnh).

**Soạn (PageCanvasView & WhiteboardView):**
- NSTextView `isRichText = true`, nạp attributed string từ content, viền accent hiện có, nền hộp nếu có.
- Commit → `TextContent(from:)` + giữ fill/align + frame theo quy tắc trên.
- Theo dõi đổi vùng chọn/typing attributes → cập nhật trạng thái hiển thị của thanh tuỳ chọn.

**Định tuyến lệnh kiểu (NotebookEditor):**
- `applyTextStyle(_:)`:
  - có host đang soạn → host áp vào NSTextView (vùng chọn hoặc typing attributes);
  - có chọn hộp chữ → cập nhật content qua đường diff/hoàn tác hiện có, áp cho mọi hộp chữ trong vùng chọn;
  - nếu không → cập nhật `textDefaults`.
- Trạng thái hiển thị: một observable nhỏ `TextStyleState` (như ViewportState), chỉ thanh tuỳ chọn chữ quan sát.

**UI (ToolOptionsBar, công cụ Chữ và khi chọn hộp chữ bằng lasso):**
- cỡ chữ: − [cỡ ▾] +, menu cỡ 12/14/16/18/24/32/48/64;
- B / I / U (bật = accent);
- màu chữ (swatch + ColorPicker);
- nền hộp (swatch "không nền" + vài màu nhạt + ColorPicker);
- căn lề 3 nút.
- `ToolOptionsModel` thêm section tương ứng (có test).

## Để người làm tự quyết
Bảng màu nền nhạt cụ thể, icon, thứ tự nút, cách hiển thị "hỗn hợp" (vd. cỡ "—"), số bước dãy cỡ chữ.

## Bản sửa 2 (2026-11-25)
Sau khi dùng thử, năm điểm được sửa:

- **Tô nền theo đoạn thay cho nền cả hộp.** `TextStyle.highlight: RGBA?` (decodeIfPresent) và `TextStyleChange.highlight(RGBA?)`:
  bấm đúng màu đang phủ cả vùng chọn thì bỏ tô, `nil` thì xoá. `MixedTextStyle.highlight` là `.off` / `.uniform(màu)` / `.mixed`.
  Cầu nối NSTextView dùng `.backgroundColor` để vẽ khi soạn, kèm khoá riêng `.inkNoteHighlight` để mô hình vẫn là nguồn đúng.
  CoreText tự tô các dải nền trước khi vẽ chữ: mỗi dòng phủ ascent + descent, ranh giới giữa hai dòng đặt ở giữa
  khoảng hở, cùng màu thì gộp một path → không hở, không chồng, an toàn ngoài main thread.
  `TextContent.fill` vẫn đọc và vẽ cho sổ cũ, nhưng không còn nút nào tạo ra nó.
- **Lề trong.** `TextMetrics.boxPadding = 10×8` pt (bảng trắng nhân zoom) chỉ là phần trang trí:
  `frame` lưu trong sổ không đổi. Ô soạn nới ra đúng lề đó (`textContainerInset`). Viền/tay nắm lasso, `visualBounds`,
  hit-test và dirty rect đều tính cả lề → chốt không nhảy (có test so gốc dòng NSTextView với CoreText).
- **Tay nắm khi đang soạn.** Ô vuông ở góc dưới-phải (giống lasso, cỡ 10 pt màn hình bất kể zoom) được hit-test trước khi chốt.
  Kéo thì đổi rộng/cao ngay, cao kẹp theo nội dung (`TextContent.resizedFrame`, dùng chung với lasso). Chỉ bố cục lại
  text view và vẽ lại vùng cũ ∪ mới.
  Bảng trắng soạn trong `TextEditingHostView` có bounds = vùng thế giới đang thấy: NSTextView bố cục ở cỡ thật,
  không nhân cỡ chữ theo zoom (SF đổi optical size làm ngắt dòng khác).
- **Thanh công cụ hai tầng.** Viên công cụ cố định ở giữa, viên tuỳ chọn cách 8 pt bên dưới.
  Đổi nội dung bằng lò xo 0,22 s (rộng co giãn, nội dung mờ chéo); công cụ không có tuỳ chọn thì trượt/mờ ra.
  Reduce Motion thì đổi tức thì. Cửa sổ hẹp thì cuộn ngang. `Theme.paletteInset = 114` dùng cho lề trên sổ,
  `goToPage` và khung vừa bảng trắng.
- **Hiệu năng.**
  - `TextLayoutCache`: NSCache an toàn đa luồng, khoá = nội dung + bề rộng. Lưu chiều cao, CTFrame và path tô nền,
    đều bất biến; framesetter dựng xong là bỏ, không chia sẻ.
  - Khi gõ, khung hộp đo bằng `usedRect` của layout manager (`RichTextEditing.typingFrame`); `fittedFrame` chỉ chạy lúc chốt.
  - `EditingStyleSync` tính kiểu trộn ngay khi chỉ đổi vùng chọn, gom lại 0,15 s khi đang gõ, và đẩy ngay khi áp kiểu.
