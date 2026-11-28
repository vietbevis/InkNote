import Foundation

public enum ScreenOverlayStore {
    public static let folderName = ".screen-overlay"
    public static let mapFileName = "displays.json"
    public static let title = "Vẽ trên màn hình"

    public static func folder(libraryRoot: URL) -> URL {
        libraryRoot.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Thiếu hoặc hỏng → rỗng (trang của màn hình lạ không bao giờ bị xoá, chỉ không được dùng).
    public static func readMap(folder: URL) -> [String: UUID] {
        let url = folder.appendingPathComponent(mapFileName)
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: UUID].self, from: data) else { return [:] }
        return map
    }

    public static func writeMap(_ map: [String: UUID], folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        try enc.encode(map).write(to: folder.appendingPathComponent(mapFileName), options: .atomic)
    }
}

public enum ScreenOverlayError: LocalizedError {
    case unreadable(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let url):
            return "Không đọc được nét vẽ màn hình đã lưu. Tệp được giữ nguyên tại \(url.path)."
        }
    }
}

extension NotebookEditor {
    /// Mở (hoặc tạo) sổ ẩn của lớp vẽ màn hình. Sổ có sẵn mà không giải mã được thì báo lỗi và không ghi gì.
    public static func openScreenOverlay(
        libraryRoot: URL, displays: [ScreenDisplay], penSettings: PenSettingsStore = .shared,
        appSettings: AppSettingsStore = .shared
    ) async throws -> (editor: NotebookEditor, pages: [String: UUID]) {
        let folder = ScreenOverlayStore.folder(libraryRoot: libraryRoot)
        let file = folder.appendingPathComponent("notebook.json")
        if FileManager.default.fileExists(atPath: file.path) {
            guard (try? NotebookIO.read(from: folder)) != nil else { throw ScreenOverlayError.unreadable(file) }
        } else {
            let now = Date()
            let nb = Notebook(
                id: UUID(), title: ScreenOverlayStore.title, created: now, modified: now,
                pages: displays.map { ScreenOverlayLayout.transparentPage(size: $0.frame.size) }, kind: .notebook)
            try NotebookIO.write(nb, to: folder, thumbnail: nil)
            let keys = ScreenOverlayLayout.keys(for: displays)
            try ScreenOverlayStore.writeMap(Dictionary(zip(keys, nb.pages.map(\.id)), uniquingKeysWith: { first, _ in first }), folder: folder)
        }
        let loaded = try await Task.detached(priority: .userInitiated) { try loadFromDisk(folder: folder) }.value
        let editor = NotebookEditor(id: loaded.notebook.id, folder: folder, loaded: loaded, penSettings: penSettings, appSettings: appSettings)
        editor.documentsAsImages = true
        let connected = editor.applyScreenLayout(displays)
        return (editor, connected)
    }

    /// Thêm trang cho màn hình mới và chỉnh cỡ trang theo màn hình; không tạo bước undo. Không bao giờ xoá trang.
    @discardableResult
    public func applyScreenLayout(_ displays: [ScreenDisplay]) -> [String: UUID] {
        let oldMap = ScreenOverlayStore.readMap(folder: folder)
        let plan = ScreenOverlayLayout.plan(displays: displays, map: oldMap, pages: notebook.pages)
        if !plan.newPages.isEmpty { appendPagesWithoutUndo(plan.newPages) }
        for (id, size) in plan.resizes { resizePageWithoutUndo(id, to: size) }
        if plan.map != oldMap {
            do { try ScreenOverlayStore.writeMap(plan.map, folder: folder) } catch {
                NSLog("InkNote: không ghi được bản đồ màn hình: \(error)")
            }
        }
        return plan.connected
    }
}
