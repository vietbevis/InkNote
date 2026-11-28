import Foundation

public enum NotebookIO {
    /// Ghi đầy đủ: `notebook.json` (base mới, `journalBase` mới) + xoá `journal.bin`, rồi `meta.json` và `thumb.png`.
    /// Dùng cho tạo/nhập sổ, đổi tên, nhân bản, mẫu và khi editor nén journal.
    public static func write(_ nb: Notebook, to folder: URL, thumbnail: Data?) throws {
        _ = try writeBase(nb, to: folder)
        try writeMeta(nb, to: folder)
        if let thumbnail {
            try thumbnail.write(to: folder.appendingPathComponent("thumb.png"), options: .atomic)
        }
    }

    /// Ghi base nguyên tử với `journalBase` mới rồi xoá journal (crash giữa hai bước: journal cũ lệch id → bị bỏ qua).
    /// Trả về trạng thái đã lưu tương ứng (sổ trong bộ nhớ, không có journal).
    static func writeBase(_ nb: Notebook, to folder: URL) throws -> PersistedNotebook {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var stamped = nb
        let base = UUID()
        stamped.journalBase = base
        let data = try JSONEncoder().encode(stamped)
        let url = folder.appendingPathComponent("notebook.json")
        // Base mới là bản duy nhất sau khi xoá journal → ghi file tạm, F_FULLFSYNC, rồi rename nguyên tử.
        let tmp = folder.appendingPathComponent(".notebook.json.\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmp)
            let h = try FileHandle(forWritingTo: tmp)
            defer { try? h.close() }
            try NotebookJournal.fullSync(h)
            guard Darwin.rename(tmp.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        try? fm.removeItem(at: NotebookJournal.url(in: folder))
        var mirror = nb
        mirror.journalBase = nil
        let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return PersistedNotebook(notebook: mirror, baseID: base, baseSize: data.count, baseModified: modified, journalLength: 0)
    }

    static func writeMeta(_ nb: Notebook, to folder: URL) throws {
        let meta = NotebookMeta(id: nb.id, title: nb.title, modified: nb.modified,
                                pageCount: nb.pages.count, kind: nb.kind)
        try JSONEncoder().encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
    }

    /// Đường đọc duy nhất của sổ: base + replay `journal.bin`.
    public static func read(from folder: URL) throws -> Notebook {
        try readPersisted(from: folder).notebook
    }

    /// Đọc base + replay journal, kèm trạng thái cần cho writer (id base, cỡ, ngày sửa, độ dài journal hợp lệ).
    static func readPersisted(from folder: URL) throws -> PersistedNotebook {
        let url = folder.appendingPathComponent("notebook.json")
        let data = try Data(contentsOf: url)
        var nb = try JSONDecoder().decode(Notebook.self, from: data)
        let base = nb.journalBase
        nb.journalBase = nil
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        var length = 0, recovery = false
        if let base {
            // Chỉ "không có file" mới là không có journal; lỗi đọc khác ném ra → mở sổ thất bại, không ghi đè gì.
            let journal: Data?
            do {
                journal = try Data(contentsOf: NotebookJournal.url(in: folder))
            } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
                journal = nil
            }
            if let journal {
                (nb, length, recovery) = NotebookJournal.replay(journal, base: base, onto: nb)
            }
        }
        return PersistedNotebook(notebook: nb, baseID: base, baseSize: data.count, baseModified: modified,
                                 journalLength: length, journalNeedsRecovery: recovery)
    }

    public static func readMeta(from folder: URL) throws -> NotebookMeta {
        let data = try Data(contentsOf: folder.appendingPathComponent("meta.json"))
        return try JSONDecoder().decode(NotebookMeta.self, from: data)
    }

    /// Đổi tên: tiêu đề nằm ở cả notebook.json (nguồn chính khi mở) lẫn meta.json (danh sách), nên ghi lại cả hai.
    /// Sổ cũ chưa có meta.json cũng được ghi meta. Nặng với sổ lớn → gọi ngoài main thread. `title` đã được cắt khoảng trắng.
    public static func rename(folder: URL, to title: String) throws {
        let p = try readPersisted(from: folder)
        if p.journalNeedsRecovery { try NotebookJournal.preserve(in: folder) }
        var nb = p.notebook
        nb.title = title
        try write(nb, to: folder, thumbnail: nil)
    }

    /// Nhân bản: chép thư mục (kèm assets, thumb) rồi đặt id/tiêu đề/ngày mới. Lỗi thì xoá bản chép dở.
    public static func duplicate(from src: URL, to dst: URL, newID: UUID) throws {
        do {
            try FileManager.default.copyItem(at: src, to: dst)
            var nb = try read(from: dst)
            nb.id = newID
            nb.title += " (bản sao)"
            nb.created = Date()
            nb.modified = Date()
            try write(nb, to: dst, thumbnail: nil)
        } catch {
            try? FileManager.default.removeItem(at: dst)
            throw error
        }
    }
}
