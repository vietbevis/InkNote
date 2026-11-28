# Checklist kiểm tra thủ công: Cài đặt InkNote

Cần phiên đăng nhập thật và ổ đĩa thật. Bản app đã build ở `/Volumes/Data/Documents/InkNote/build/InkNote.app` (chưa cài, chưa mở). Để cài: `./build_app.sh install`, rồi mở `~/Applications/InkNote.app` khi KHÔNG đặt `INKNOTE_LIBRARY_ROOT`.

Cài đặt là một trang cuộn trong Thư viện. Thứ tự trên trang: công tắc "Đóng cửa sổ cuối cùng không thoát InkNote", "Mở InkNote khi đăng nhập máy", Bút mặc định, Chữ mặc định, Thư mục lưu sổ, rồi nhóm VẼ TRÊN MÀN HÌNH với "Sẵn sàng khi đăng nhập máy".

## 0. Ba cách mở Cài đặt
- [ ] Bấm dòng "Lưu trên máy này · Cài đặt" ở cuối thanh bên: trang Cài đặt hiện trong Thư viện, thanh bên vẫn còn.
- [ ] Bấm `⌘,` (từ Thư viện, rồi cả từ một sổ đang mở): Thư viện hiện ra với trang Cài đặt.
- [ ] Bấm biểu tượng InkNote trên thanh menu, chọn "Cài đặt…": cùng kết quả (khi app đang ở chế độ nền, cửa sổ Thư viện mở lên).

## 1. BẮT BUỘC (chặn): phát hiện đăng nhập 'lgit'
- [ ] Mở Cài đặt, bật chỉ "Sẵn sàng khi đăng nhập máy" (công tắc ở nhóm VẼ TRÊN MÀN HÌNH). Công tắc phải giữ trạng thái bật.
- [ ] Nếu hiện dòng "Cần cho phép trong Cài đặt hệ thống › Chung › Mục đăng nhập": bấm "Mở Cài đặt hệ thống", bật InkNote trong Mục đăng nhập, quay lại InkNote. Dòng cảnh báo phải biến mất.
- [ ] Chạy `log show --last 5m --predicate 'process == "InkNote"' 2>/dev/null | grep "InkNote: khởi động"`. Với lần mở tay này phải thấy `login=0`.
- [ ] Đăng xuất rồi đăng nhập lại (chỉ "Sẵn sàng khi đăng nhập máy" bật). Phải có: không có cửa sổ InkNote, biểu tượng Dock có thể thoáng hiện rồi biến mất, sau đó không còn, có biểu tượng trên thanh menu, `⌃⌥D` vẽ được.
- [ ] Chạy `log show --last 10m --predicate 'process == "InkNote"' | grep "InkNote: khởi động"`. Phải thấy `event=oapp prop=lgit login=1`.
- [ ] Nếu thấy `login=0`: DỪNG, báo lại. Cần áp dụng phương án dự phòng (`fix(app): login launch via a launch agent`). Chưa nên coi tính năng là xong.
- Ghi chú: chưa chắc `enumCodeValue` đọc đúng prop khi descriptor có kiểu `typeType` thay vì `typeEnumerated`. Dòng log ghi giá trị đã đọc, hãy gửi lại dòng đó nếu lệch.

## 2. Đăng nhập có cửa sổ
- [ ] Bật thêm "Mở InkNote khi đăng nhập máy" (công tắc ở đầu trang). Đăng xuất rồi đăng nhập: một cửa sổ InkNote bình thường mở ra.

## 3. Luồng duyệt của macOS
- [ ] Khi macOS yêu cầu duyệt: thấy dòng "Cần cho phép…" và nút "Mở Cài đặt hệ thống". Bấm nút: Cài đặt hệ thống mở ở Mục đăng nhập. Cho phép InkNote rồi bấm lại cửa sổ InkNote, dòng cảnh báo biến mất.
- [ ] Gỡ InkNote khỏi Mục đăng nhập trong Cài đặt hệ thống, quay lại InkNote: cả hai công tắc đăng nhập tắt.
- [ ] Bật rồi tắt cả hai công tắc: InkNote không còn trong Mục đăng nhập.

## 4. Đổi thư mục sang ổ khác
- [ ] Cắm USB hoặc ổ ngoài. Ở "Thư mục lưu sổ" bấm "Đổi…", chọn một thư mục trống trên ổ đó. Hộp tiến trình "Đang chuyển thư viện…" hiện ra, các sổ mở được từ chỗ mới, thư mục cũ trống.
- [ ] Bấm "Mặc định": mọi thứ chuyển về `~/Library/Application Support/InkNote/Notebooks`.
- [ ] Bấm "Hiện trong Finder" (nằm trong dòng thư mục): Finder mở đúng thư mục đang dùng.

## 5. Rút ổ đĩa
- [ ] Với thư viện đang ở ổ ngoài: thoát InkNote, rút (eject) ổ, mở lại InkNote. Hộp thoại "Không tìm thấy thư mục lưu sổ …" hiện ra, và KHÔNG có thư mục nào được tạo ở đường dẫn cũ.
- [ ] Bấm "Dùng thư mục mặc định": thư viện mặc định mở.

## 6. Mặc định (lựa chọn A)
- [ ] Đặt Bút mặc định và Chữ mặc định. Trong một sổ, đổi bút, rồi thoát và mở lại: bút về mặc định. Ô chữ mới dùng định dạng chữ mặc định.

## 7. Chế độ nền
- [ ] Chỉ bật "Sẵn sàng khi đăng nhập máy" ("Đóng cửa sổ cuối cùng không thoát InkNote" tắt), đóng cửa sổ cuối bằng ✕: InkNote cũng vào chế độ nền, không thoát.
- [ ] Bật "Đóng cửa sổ cuối cùng không thoát InkNote", đóng cửa sổ cuối: biểu tượng Dock biến mất.
- [ ] Menu trên thanh menu: "Mở InkNote", "Cài đặt…", "Thoát InkNote" đều chạy đúng. Bấm InkNote trong Finder cũng mở lại cửa sổ.

## 8. Bước tay còn lại từ Task 6
- [ ] Công tắc "Sẵn sàng khi đăng nhập máy" giữ trạng thái bật sau khi bật (trạng thái `.enabled` hoặc `.requiresApproval`).
- [ ] Gỡ InkNote khỏi Mục đăng nhập rồi quay lại Cài đặt: cả hai công tắc tắt.
