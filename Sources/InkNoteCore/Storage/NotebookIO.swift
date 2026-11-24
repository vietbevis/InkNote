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
}
