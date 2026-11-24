import AppKit
import Foundation

/// Tệp đính kèm của một sổ tay (PDF, ảnh…) nằm trong thư mục `assets/`.
final class AssetStore {
    let folder: URL
    private var pdfCache: [String: CGPDFDocument] = [:]
    private var imageCache: [String: NSImage] = [:]

    init(notebookFolder: URL) {
        folder = notebookFolder.appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    @discardableResult
    func importFile(_ src: URL) throws -> String {
        let ext = src.pathExtension.lowercased()
        let name = UUID().uuidString + (ext.isEmpty ? "" : "." + ext)
        try FileManager.default.copyItem(at: src, to: url(for: name))
        return name
    }

    func add(data: Data, ext: String) throws -> String {
        let name = UUID().uuidString + "." + ext
        try data.write(to: url(for: name), options: .atomic)
        return name
    }

    func pdf(_ name: String) -> CGPDFDocument? {
        if let d = pdfCache[name] { return d }
        guard let d = CGPDFDocument(url(for: name) as CFURL) else { return nil }
        if d.isEncrypted && !d.isUnlocked { _ = d.unlockWithPassword("") }
        pdfCache[name] = d
        return d
    }

    func image(_ name: String) -> NSImage? {
        if let i = imageCache[name] { return i }
        guard let i = NSImage(contentsOf: url(for: name)) else { return nil }
        imageCache[name] = i
        return i
    }
}

enum NotebookIO {
    static func write(_ nb: Notebook, to folder: URL, thumbnail: Data?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        try enc.encode(nb).write(to: folder.appendingPathComponent("notebook.json"), options: .atomic)
        let meta = NotebookMeta(id: nb.id, title: nb.title, modified: nb.modified, pageCount: nb.pages.count)
        try enc.encode(meta).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        if let thumbnail {
            try thumbnail.write(to: folder.appendingPathComponent("thumb.png"), options: .atomic)
        }
    }

    static func read(from folder: URL) throws -> Notebook {
        let data = try Data(contentsOf: folder.appendingPathComponent("notebook.json"))
        return try JSONDecoder().decode(Notebook.self, from: data)
    }

    static func readMeta(from folder: URL) throws -> NotebookMeta {
        let data = try Data(contentsOf: folder.appendingPathComponent("meta.json"))
        return try JSONDecoder().decode(NotebookMeta.self, from: data)
    }
}

/// Thư viện sổ tay: ~/Library/Application Support/InkNote/Notebooks/<uuid>/
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var notebooks: [NotebookMeta] = []
    @Published private(set) var thumbnailVersion = 0
    let root: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("InkNote/Notebooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func thumbnailURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("thumb.png") }

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var list: [NotebookMeta] = []
        for d in dirs where UUID(uuidString: d.lastPathComponent) != nil {
            if let m = try? NotebookIO.readMeta(from: d) {
                list.append(m)
            } else if let nb = try? NotebookIO.read(from: d) {
                list.append(NotebookMeta(id: nb.id, title: nb.title, modified: nb.modified, pageCount: nb.pages.count))
            }
        }
        notebooks = list.sorted { $0.modified > $1.modified }
        thumbnailVersion += 1
    }

    func load(_ id: UUID) throws -> Notebook { try NotebookIO.read(from: folder(for: id)) }

    @discardableResult
    func createNotebook(title: String, style: PaperStyle, size: PageSizePreset, paperColor: RGBA) throws -> UUID {
        let id = UUID()
        let dir = folder(for: id)
        let page = Page(size: size.size, background: .paper(style), paperColor: paperColor)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nb = Notebook(id: id, title: trimmed.isEmpty ? "Sổ tay mới" : trimmed,
                          created: Date(), modified: Date(), pages: [page])
        let assets = AssetStore(notebookFolder: dir)
        try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.pngData(page: page, assets: assets, width: 320))
        reload()
        return id
    }

    /// Tạo sổ tay mới từ một file PDF / Word / ảnh / văn bản.
    func createNotebook(fromDocument url: URL) throws -> UUID {
        let id = UUID()
        let dir = folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let assets = AssetStore(notebookFolder: dir)
            let pages = try DocumentImporter.makePages(from: url, assets: assets)
            let nb = Notebook(id: id, title: url.deletingPathExtension().lastPathComponent,
                              created: Date(), modified: Date(), pages: pages)
            try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.pngData(page: pages.first, assets: assets, width: 320))
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        reload()
        return id
    }

    func rename(_ id: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var nb = try? load(id) else { return }
        nb.title = t
        try? NotebookIO.write(nb, to: folder(for: id), thumbnail: nil)
        reload()
    }

    func duplicate(_ id: UUID) {
        let newID = UUID()
        do {
            try FileManager.default.copyItem(at: folder(for: id), to: folder(for: newID))
            var nb = try NotebookIO.read(from: folder(for: newID))
            nb.id = newID
            nb.title += " (bản sao)"
            nb.created = Date()
            nb.modified = Date()
            try NotebookIO.write(nb, to: folder(for: newID), thumbnail: nil)
        } catch {
            NSLog("InkNote: duplicate failed: \(error)")
        }
        reload()
    }

    /// Chuyển vào Thùng rác (có thể khôi phục).
    func delete(_ id: UUID) {
        try? FileManager.default.trashItem(at: folder(for: id), resultingItemURL: nil)
        reload()
    }
}
