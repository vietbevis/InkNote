import AppKit
import Combine
import Foundation

/// Thư viện sổ tay: ~/Library/Application Support/InkNote/Notebooks/<uuid>/
@MainActor
public final class LibraryStore: ObservableObject {
    @Published public private(set) var notebooks: [NotebookMeta] = []
    @Published public private(set) var thumbnailVersion = 0
    public let root: URL
    private let moveToTrash: Bool

    /// - Parameters:
    ///   - root: thư mục chứa các sổ (nil = `defaultRoot()`: biến môi trường INKNOTE_LIBRARY_ROOT hoặc Application Support).
    ///   - moveToTrash: xoá vào Thùng rác (mặc định); test truyền `false` để xoá hẳn.
    public init(root: URL? = nil, moveToTrash: Bool = true) {
        self.root = root ?? Self.defaultRoot()
        self.moveToTrash = moveToTrash
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        reload()
    }

    /// Biến môi trường chỉ định thư mục thư viện (dùng khi test/thử app mà không đụng thư viện thật).
    public nonisolated static let libraryRootVariable = "INKNOTE_LIBRARY_ROOT"

    /// Thư mục thư viện mặc định: `$INKNOTE_LIBRARY_ROOT` nếu dùng được, ngược lại Application Support/InkNote/Notebooks.
    /// Đường dẫn tương đối tính từ `currentDirectory`; đường dẫn không ghi được → cảnh báo (NSLog) và dùng mặc định.
    public nonisolated static func defaultRoot(environment: [String: String] = ProcessInfo.processInfo.environment,
                                               currentDirectory: String = FileManager.default.currentDirectoryPath) -> URL {
        if let raw = environment[libraryRootVariable]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            let path = expanded.hasPrefix("/") ? expanded : (currentDirectory as NSString).appendingPathComponent(expanded)
            let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            if canUseAsRoot(url) { return url }
            NSLog("InkNote: \(libraryRootVariable)=\(raw) không dùng được (không ghi được hoặc không phải thư mục); dùng thư viện mặc định.")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("InkNote/Notebooks", isDirectory: true)
    }

    /// Thư mục đã có và ghi được, hoặc có thể tạo được (tổ tiên gần nhất đang tồn tại là thư mục ghi được). Không tạo gì.
    private nonisolated static func canUseAsRoot(_ url: URL) -> Bool {
        let fm = FileManager.default
        var cur = url
        while true {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: cur.path, isDirectory: &isDir) { return isDir.boolValue && fm.isWritableFile(atPath: cur.path) }
            let parent = cur.deletingLastPathComponent()
            if parent.path == cur.path { return false }
            cur = parent
        }
    }

    public func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    public func thumbnailURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("thumb.png") }

    public func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var list: [NotebookMeta] = []
        for d in dirs where UUID(uuidString: d.lastPathComponent) != nil {
            if let m = try? NotebookIO.readMeta(from: d) {
                list.append(m)
            } else if let nb = try? NotebookIO.read(from: d) {
                list.append(NotebookMeta(id: nb.id, title: nb.title, modified: nb.modified,
                                         pageCount: nb.pages.count, kind: nb.kind))
            }
        }
        notebooks = list.sorted { $0.modified > $1.modified }
        thumbnailVersion += 1
    }

    public func load(_ id: UUID) throws -> Notebook { try NotebookIO.read(from: folder(for: id)) }

    @discardableResult
    public func createNotebook(title: String, style: PaperStyle, size: PageSizePreset, paperColor: RGBA) throws -> UUID {
        let id = UUID()
        let dir = folder(for: id)
        let page = Page(size: size.size, background: .paper(style), paperColor: paperColor)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nb = Notebook(id: id, title: trimmed.isEmpty ? "Sổ tay mới" : trimmed,
                          created: Date(), modified: Date(), pages: [page])
        let assets = AssetStore(notebookFolder: dir)
        try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
        reload()
        return id
    }

    /// Tạo bảng trắng: một "trang" duy nhất, kích thước danh nghĩa chỉ dùng cho thumbnail dự phòng.
    @discardableResult
    public func createWhiteboard(title: String, style: PaperStyle = .dotted, paperColor: RGBA = .white) throws -> UUID {
        let id = UUID()
        let dir = folder(for: id)
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(style), paperColor: paperColor)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nb = Notebook(id: id, title: trimmed.isEmpty ? "Bảng trắng mới" : trimmed,
                          created: Date(), modified: Date(), pages: [page], kind: .whiteboard)
        let assets = AssetStore(notebookFolder: dir)
        try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
        reload()
        return id
    }

    /// Tạo sổ tay mới từ một file PDF / Word / ảnh / văn bản. Nhập, dựng thumbnail và ghi đĩa chạy nền.
    public func createNotebook(fromDocument url: URL) async throws -> UUID {
        let id = UUID()
        let dir = folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let assets = AssetStore(notebookFolder: dir)
            let pages = try await DocumentImporter.makePages(from: url, assets: assets)
            let nb = Notebook(id: id, title: url.deletingPathExtension().lastPathComponent,
                              created: Date(), modified: Date(), pages: pages)
            try await Task.detached(priority: .userInitiated) {
                try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
            }.value
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        reload()
        return id
    }

    /// Đổi tên (giải mã/ghi lại JSON chạy nền, rồi nạp lại danh sách). Tên rỗng bị bỏ qua.
    public func rename(_ id: UUID, to title: String) async {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let dir = folder(for: id)
        do {
            try await Task.detached(priority: .userInitiated) { try NotebookIO.rename(folder: dir, to: t) }.value
        } catch {
            NSLog("InkNote: rename failed: \(error)")
        }
        reload()
    }

    /// Nhân bản sổ (chép thư mục + ghi lại JSON chạy nền). Khi có `editor` (cùng id), `flushAll()` nó trước;
    /// lưu lỗi thì trả `false` và không chép gì.
    @discardableResult
    public func duplicate(_ id: UUID, flushing editor: NotebookEditor? = nil) async -> Bool {
        if let editor {
            guard editor.id == id, editor.flushAll() else { return false }
        }
        let newID = UUID()
        let src = folder(for: id), dst = folder(for: newID)
        do {
            let copy: @Sendable () throws -> Void = { try NotebookIO.duplicate(from: src, to: dst, newID: newID) }
            if let editor {
                // Chép trên hàng đợi I/O của sổ: không chạy chen vào một lần ghi đang dở.
                try await editor.runOnIOQueue(copy)
            } else {
                try await Task.detached(priority: .userInitiated) { try copy() }.value
            }
        } catch {
            NSLog("InkNote: duplicate failed: \(error)")
            reload()
            return false
        }
        reload()
        return true
    }

    /// Chuyển vào Thùng rác (có thể khôi phục).
    public func delete(_ id: UUID) {
        if moveToTrash {
            try? FileManager.default.trashItem(at: folder(for: id), resultingItemURL: nil)
        } else {
            try? FileManager.default.removeItem(at: folder(for: id))
        }
        reload()
    }
}
