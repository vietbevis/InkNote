import AppKit
import Combine
import Foundation

/// Kết quả tạo bảng trắng từ ảnh: id bảng mới và các ảnh không đọc được (đã bị bỏ qua).
public struct ImageBoardImport: Sendable {
    public let id: UUID
    public let unreadable: [URL]
}

/// Thư viện sổ tay: ~/Library/Application Support/InkNote/Notebooks/<uuid>/
@MainActor
public final class LibraryStore: ObservableObject {
    @Published public private(set) var notebooks: [NotebookMeta] = []
    /// Sổ đã xoá còn trong `.trash`, xoá gần nhất đứng đầu (bằng nhau thì theo id).
    @Published public private(set) var trashed: [TrashedNotebook] = []
    @Published public private(set) var thumbnailVersion = 0
    @Published public private(set) var root: URL
    private let moveToTrash: Bool

    /// - Parameters:
    ///   - root: thư mục chứa các sổ (nil = `defaultRoot()`: biến môi trường INKNOTE_LIBRARY_ROOT hoặc Application Support).
    ///   - moveToTrash: chỉ áp dụng khi xoá vĩnh viễn (purge, dọn sạch, tự xoá sau 30 ngày): `true` (mặc định) chuyển vào
    ///     Thùng rác của macOS, `false` (test) xoá hẳn. `delete` luôn chuyển sổ vào `.trash` trong thư viện.
    public init(root: URL? = nil, moveToTrash: Bool = true) {
        self.root = root ?? Self.defaultRoot()
        self.moveToTrash = moveToTrash
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        reload()
    }

    /// Biến môi trường chỉ định thư mục thư viện (dùng khi test/thử app mà không đụng thư viện thật).
    /// `root` là thư viện thật của người dùng (Application Support/InkNote).
    public nonisolated static func isUserLibrary(_ root: URL) -> Bool {
        root.standardizedFileURL.path.contains("/Library/Application Support/InkNote")
    }

    /// Bộ chụp ảnh (SNAP) chỉ được chạy khi có `INKNOTE_SNAPSHOT_DIR`, `INKNOTE_LIBRARY_ROOT` không trống và thư viện
    /// đang dùng không phải thư viện thật. Dùng chung cho SnapshotDriver và cờ `moveToTrash` của WindowManager.
    public nonisolated static func snapshotMayRun(snapshotDirSet: Bool, libraryRootEnv: String?, root: URL) -> Bool {
        snapshotDirSet
            && !(libraryRootEnv ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isUserLibrary(root)
    }

    public nonisolated static let libraryRootVariable = "INKNOTE_LIBRARY_ROOT"

    /// Thư mục thư viện mặc định: `$INKNOTE_LIBRARY_ROOT` nếu dùng được, ngược lại Application Support/InkNote/Notebooks.
    /// Đường dẫn tương đối tính từ `currentDirectory`; đường dẫn không ghi được → cảnh báo (NSLog) và dùng mặc định.
    public nonisolated static func defaultRoot(environment: [String: String] = ProcessInfo.processInfo.environment,
                                               currentDirectory: String = FileManager.default.currentDirectoryPath) -> URL {
        environmentRoot(environment: environment, currentDirectory: currentDirectory) ?? applicationSupportRoot()
    }

    /// `…/Application Support/InkNote/Notebooks`, thư viện mặc định của người dùng.
    public nonisolated static func applicationSupportRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("InkNote/Notebooks", isDirectory: true)
    }

    /// Thư mục từ `$INKNOTE_LIBRARY_ROOT` nếu biến có giá trị dùng được; không dùng được thì cảnh báo (NSLog) và trả nil.
    nonisolated static func environmentRoot(environment: [String: String], currentDirectory: String) -> URL? {
        guard let raw = environment[libraryRootVariable]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let expanded = (raw as NSString).expandingTildeInPath
        let path = expanded.hasPrefix("/") ? expanded : (currentDirectory as NSString).appendingPathComponent(expanded)
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        if canUseAsRoot(url) { return url }
        NSLog("InkNote: \(libraryRootVariable)=\(raw) không dùng được (không ghi được hoặc không phải thư mục); dùng thư viện mặc định.")
        return nil
    }

    /// Đổi sang thư mục thư viện khác: tạo thư mục nếu chưa có rồi đọc lại danh sách.
    public func relocate(to newRoot: URL) {
        root = newRoot
        try? FileManager.default.createDirectory(at: newRoot, withIntermediateDirectories: true)
        reload()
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

    public var trashRoot: URL { root.appendingPathComponent(LibraryTrash.folderName, isDirectory: true) }
    public func trashFolder(for id: UUID) -> URL { trashRoot.appendingPathComponent(id.uuidString, isDirectory: true) }
    public func trashThumbnailURL(for id: UUID) -> URL { trashFolder(for: id).appendingPathComponent("thumb.png") }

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
        trashed = Self.scanTrash(trashRoot)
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

    /// Tạo bảng trắng từ các ảnh thả vào: một cột x = 0, y từ 0, cách nhau 24 pt, mỗi ảnh thu về tối đa 800 pt.
    /// Ảnh không đọc được bị bỏ qua và trả về trong `unreadable`; không ảnh nào đọc được thì ném `ImportError.unreadable`.
    public func createWhiteboard(fromImages urls: [URL]) async throws -> ImageBoardImport {
        guard !urls.isEmpty else { throw ImportError.empty }
        let id = UUID()
        let dir = folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var unreadable: [URL] = []
        do {
            let assets = AssetStore(notebookFolder: dir)
            let (_, bad) = try await Task.detached(priority: .userInitiated) { () throws -> (Notebook, [URL]) in
                var elements: [PageElement] = []
                var bad: [URL] = []
                var title: String?
                var y: CGFloat = 0
                for url in urls {
                    // Cùng đường đọc với bộ vẽ và imagePage (CGImageSource, tính EXIF, đơn vị pixel — không phụ thuộc DPI).
                    guard let size = AssetStore.pixelSize(of: url), size.width > 0, size.height > 0 else {
                        bad.append(url); continue
                    }
                    let name = try assets.importFile(url)
                    let k = min(1, 800 / size.width, 800 / size.height)
                    let frame = CGRect(x: 0, y: y, width: size.width * k, height: size.height * k)
                    elements.append(PageElement(frame: frame, content: .image(asset: name)))
                    y = frame.maxY + 24
                    if title == nil { title = url.deletingPathExtension().lastPathComponent }
                }
                guard let title else { throw ImportError.unreadable }
                let page = Page(size: Page.whiteboardNominalSize, background: .paper(.dotted),
                                paperColor: .white, elements: elements)
                let nb = Notebook(id: id, title: title, created: Date(), modified: Date(), pages: [page], kind: .whiteboard)
                try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
                return (nb, bad)
            }.value
            unreadable = bad
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        reload()
        return ImageBoardImport(id: id, unreadable: unreadable)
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

    /// Đọc `.trash`: chỉ thư mục tên UUID đọc được meta; ngày xoá lấy từ `deleted.json`, hỏng/thiếu thì dùng ngày sửa thư mục.
    private static func scanTrash(_ trashRoot: URL) -> [TrashedNotebook] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: trashRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var list: [TrashedNotebook] = []
        for d in dirs where UUID(uuidString: d.lastPathComponent) != nil {
            let meta: NotebookMeta
            if let m = try? NotebookIO.readMeta(from: d) {
                meta = m
            } else if let nb = try? NotebookIO.read(from: d) {
                meta = NotebookMeta(id: nb.id, title: nb.title, modified: nb.modified, pageCount: nb.pages.count, kind: nb.kind)
            } else {
                continue
            }
            let deletedAt: Date
            if let data = try? Data(contentsOf: d.appendingPathComponent(LibraryTrash.deletedFile)),
               let rec = try? JSONDecoder().decode(TrashDeletedRecord.self, from: data) {
                deletedAt = rec.deletedAt
            } else {
                let values = try? d.resourceValues(forKeys: [.contentModificationDateKey])
                deletedAt = values?.contentModificationDate ?? Date()
            }
            list.append(TrashedNotebook(meta: meta, deletedAt: deletedAt))
        }
        return list.sorted { $0.deletedAt != $1.deletedAt ? $0.deletedAt > $1.deletedAt : $0.id.uuidString < $1.id.uuidString }
    }

    /// Chuyển sổ vào `.trash` (khôi phục được 30 ngày). Không có thư mục sổ hoặc chuyển lỗi thì trả `false`, không đổi gì.
    @discardableResult
    public func delete(_ id: UUID, now: Date = Date()) -> Bool {
        let fm = FileManager.default
        let src = folder(for: id), dst = trashFolder(for: id)
        guard fm.fileExists(atPath: src.path) else { return false }
        do {
            try fm.createDirectory(at: trashRoot, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dst.path) { _ = removeFolder(dst) }
            // Đặt ngày trước khi chuyển: nếu app chết giữa chừng, mục không hết hạn sớm.
            try? fm.setAttributes([.modificationDate: now], ofItemAtPath: src.path)
            try fm.moveItem(at: src, to: dst)
        } catch {
            NSLog("InkNote: delete failed: \(error)")
            return false
        }
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: dst.path)
        if let data = try? JSONEncoder().encode(TrashDeletedRecord(deletedAt: now)) {
            try? data.write(to: dst.appendingPathComponent(LibraryTrash.deletedFile), options: .atomic)
        }
        reload()
        return true
    }

    /// Đưa sổ từ `.trash` về thư viện. `meta.json` giữ nguyên nên `modified` không đổi.
    @discardableResult
    public func restore(_ id: UUID) -> TrashRestoreResult {
        let fm = FileManager.default
        let src = trashFolder(for: id), dst = folder(for: id)
        if fm.fileExists(atPath: dst.path) { return .alreadyInLibrary }
        guard fm.fileExists(atPath: src.path) else { return .failed }
        do { try fm.moveItem(at: src, to: dst) } catch {
            NSLog("InkNote: restore failed: \(error)")
            return .failed
        }
        try? fm.removeItem(at: dst.appendingPathComponent(LibraryTrash.deletedFile))
        reload()
        return .restored
    }

    /// Xoá vĩnh viễn một sổ trong `.trash`; đã mất sẵn thì coi như thành công.
    @discardableResult
    public func purge(_ id: UUID) -> Bool {
        let ok = removeFolder(trashFolder(for: id))
        reload()
        return ok
    }

    /// Xoá vĩnh viễn mọi sổ trong `.trash`; trả số sổ đã xoá.
    @discardableResult
    public func emptyTrash() -> Int {
        let n = trashed.filter { removeFolder(trashFolder(for: $0.id)) }.count
        reload()
        return n
    }

    /// Xoá vĩnh viễn các sổ đã quá 30 ngày; trả id đã xoá.
    @discardableResult
    public func purgeExpired(now: Date = Date()) -> [UUID] {
        let ids = trashed.filter { $0.isExpired(now: now) }.map(\.id).filter { removeFolder(trashFolder(for: $0)) }
        if !ids.isEmpty { reload() }
        return ids
    }

    /// `trashItem` (vào Thùng rác macOS) khi `moveToTrash`, ngược lại xoá hẳn. Thư mục không còn thì trả `true`.
    private func removeFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return true }
        do {
            if moveToTrash { try fm.trashItem(at: url, resultingItemURL: nil) } else { try fm.removeItem(at: url) }
            return true
        } catch {
            NSLog("InkNote: purge failed: \(error)")
            return false
        }
    }
}
