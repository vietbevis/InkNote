import Foundation

/// Quy tắc chọn thư mục thư viện: biến môi trường > thư mục đã lưu > Application Support, và việc đổi thư mục.
/// Chỉ đọc đĩa, không tạo gì.
public enum LibraryLocation {
    public enum Resolution: Equatable {
        case environment(URL), stored(URL), storedMissing(URL), applicationSupport(URL)

        public var url: URL {
            switch self {
            case .environment(let u), .stored(let u), .storedMissing(let u), .applicationSupport(let u): return u
            }
        }
    }

    public static func resolve(environment: [String: String], storedPath: String?, currentDirectory: String,
                               applicationSupport: URL) -> Resolution {
        if let env = LibraryStore.environmentRoot(environment: environment, currentDirectory: currentDirectory) {
            return .environment(env)
        }
        if let raw = storedPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { return .stored(url) }
            return .storedMissing(url)
        }
        return .applicationSupport(applicationSupport)
    }

    public enum FolderKind: Equatable { case current, insideCurrent, library, empty, other }

    private static func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    public static func classify(_ folder: URL, currentRoot: URL?) -> FolderKind {
        let f = canonical(folder)
        if let currentRoot {
            let c = canonical(currentRoot)
            if f.path == c.path { return .current }
            if f.path.hasPrefix(c.path.hasSuffix("/") ? c.path : c.path + "/") { return .insideCurrent }
        }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: f.path, isDirectory: &isDir) else { return .empty }
        guard isDir.boolValue, let names = try? fm.contentsOfDirectory(atPath: f.path) else { return .other }
        for name in names {
            if name == LibraryTrash.folderName || name == ScreenOverlayStore.folderName { return .library }
            if UUID(uuidString: name) != nil,
               fm.fileExists(atPath: f.appendingPathComponent(name).appendingPathComponent("notebook.json").path) {
                return .library
            }
        }
        return names.allSatisfy { $0 == ".DS_Store" } ? .empty : .other
    }

    public enum Change: Equatable { case none, switchTo(URL), moveTo(URL), refuse(String) }

    static let insideItselfMessage = "Không thể chuyển thư viện vào bên trong chính nó."

    private static func plan(_ kind: FolderKind, _ target: URL, currentRoot: URL?, otherMessage: String) -> Change {
        switch kind {
        case .current: return .none
        case .insideCurrent: return .refuse(insideItselfMessage)
        case .library: return .switchTo(target)
        case .empty: return currentRoot == nil ? .switchTo(target) : .moveTo(target)
        case .other: return .refuse(otherMessage)
        }
    }

    public static func change(choosing folder: URL, currentRoot: URL?) -> Change {
        let kind = classify(folder, currentRoot: currentRoot)
        if kind != .other { return plan(kind, folder, currentRoot: currentRoot, otherMessage: "") }
        let sub = folder.appendingPathComponent("InkNote", isDirectory: true)
        return plan(classify(sub, currentRoot: currentRoot), sub, currentRoot: currentRoot,
                    otherMessage: "Thư mục “InkNote” trong “\(folder.lastPathComponent)” đã có dữ liệu khác, không phải thư viện InkNote.")
    }

    public static func change(toDefault defaultRoot: URL, currentRoot: URL) -> Change {
        plan(classify(defaultRoot, currentRoot: currentRoot), defaultRoot, currentRoot: currentRoot,
             otherMessage: "Thư mục mặc định đã có dữ liệu khác, không phải thư viện InkNote.")
    }
}
