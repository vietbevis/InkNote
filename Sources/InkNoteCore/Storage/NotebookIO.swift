import Foundation

public enum NotebookIO {
    public static func write(_ nb: Notebook, to folder: URL, thumbnail: Data?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        try enc.encode(nb).write(to: folder.appendingPathComponent("notebook.json"), options: .atomic)
        let meta = NotebookMeta(id: nb.id, title: nb.title, modified: nb.modified,
                                pageCount: nb.pages.count, kind: nb.kind)
        try enc.encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        if let thumbnail {
            try thumbnail.write(to: folder.appendingPathComponent("thumb.png"), options: .atomic)
        }
    }

    public static func read(from folder: URL) throws -> Notebook {
        let data = try Data(contentsOf: folder.appendingPathComponent("notebook.json"))
        return try JSONDecoder().decode(Notebook.self, from: data)
    }

    public static func readMeta(from folder: URL) throws -> NotebookMeta {
        let data = try Data(contentsOf: folder.appendingPathComponent("meta.json"))
        return try JSONDecoder().decode(NotebookMeta.self, from: data)
    }

    /// Đổi tên: tiêu đề nằm ở cả notebook.json (nguồn chính khi mở) lẫn meta.json (danh sách), nên ghi lại cả hai.
    /// Sổ cũ chưa có meta.json cũng được ghi meta. Nặng với sổ lớn → gọi ngoài main thread. `title` đã được cắt khoảng trắng.
    public static func rename(folder: URL, to title: String) throws {
        var nb = try read(from: folder)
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
