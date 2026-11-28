import Foundation

public struct LibraryMoveResult: Equatable, Sendable {
    /// Tên các mục không xoá được ở thư mục cũ (đã chép và kiểm tra xong ở thư mục mới).
    public var leftovers: [String]
}

public enum LibraryMoveError: LocalizedError, Equatable {
    case destinationNotEmpty(String)
    case unreadableSource(String)
    case copyFailed(name: String, reason: String)
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .destinationNotEmpty(let path): return "Thư mục đích “\(path)” không trống."
        case .unreadableSource(let reason): return "Không đọc được thư viện hiện tại: \(reason)"
        case .copyFailed(let name, let reason): return "Không chép được “\(name)”: \(reason)"
        case .verificationFailed(let name): return "Bản chép của “\(name)” không khớp bản gốc."
        }
    }
}

/// Chuyển thư viện: chép hết, kiểm tra từng mục, chỉ sau đó mới gọi `commit` (lưu vị trí mới) rồi xoá bản gốc. Lỗi ở bước chép/kiểm tra thì xoá các bản
/// đã chép và để nguyên thư mục cũ. Chạy đồng bộ; gọi ngoài luồng chính.
public struct LibraryMover: Sendable {
    public typealias Copy = @Sendable (URL, URL) throws -> Void
    private let copy: Copy

    public init(copy: Copy? = nil) {
        self.copy = copy ?? { try FileManager.default.copyItem(at: $0, to: $1) }
    }

    public func move(from source: URL, to destination: URL,
                     progress: @Sendable (Double) -> Void = { _ in },
                     commit: @Sendable () throws -> Void = {}) throws -> LibraryMoveResult {
        let fm = FileManager.default
        var destExists: ObjCBool = false
        let existed = fm.fileExists(atPath: destination.path, isDirectory: &destExists)
        if existed {
            guard destExists.boolValue,
                  let names = try? fm.contentsOfDirectory(atPath: destination.path),
                  names.allSatisfy({ $0 == ".DS_Store" }) else {
                throw LibraryMoveError.destinationNotEmpty(destination.path)
            }
        }

        let items: [URL]
        do {
            items = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil, options: [])
                .filter { $0.lastPathComponent != ".DS_Store" }
        } catch {
            throw LibraryMoveError.unreadableSource(error.localizedDescription)
        }

        var created: [URL] = []
        func rollback() {
            if !existed { try? fm.removeItem(at: destination) } else { for u in created { try? fm.removeItem(at: u) } }
        }
        do {
            if !existed { try fm.createDirectory(at: destination, withIntermediateDirectories: true) }
            for (i, item) in items.enumerated() {
                progress(Double(i) / Double(items.count))
                let target = destination.appendingPathComponent(item.lastPathComponent)
                created.append(target)
                do { try copy(item, target) } catch {
                    throw LibraryMoveError.copyFailed(name: item.lastPathComponent, reason: error.localizedDescription)
                }
                guard let a = Self.fingerprint(item), a == Self.fingerprint(target) else {
                    throw LibraryMoveError.verificationFailed(item.lastPathComponent)
                }
            }
        } catch {
            rollback()
            throw error
        }

        // Mọi mục đã chép và kiểm tra xong: lưu đường dẫn mới trước khi xoá bản gốc. Lỗi ở đây thì xoá bản chép, giữ thư mục cũ.
        do { try commit() } catch {
            rollback()
            throw error
        }

        var leftovers: [String] = []
        for item in items {
            do { try fm.removeItem(at: item) } catch { leftovers.append(item.lastPathComponent) }
        }
        progress(1)
        return LibraryMoveResult(leftovers: leftovers)
    }

    /// Số file thường và tổng dung lượng của một mục (file hoặc cả cây thư mục); nil khi không đọc được.
    private static func fingerprint(_ url: URL) -> [Int]? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        var count = 0, size = 0
        func add(_ u: URL) -> Bool {
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return false }
            if v.isRegularFile == true { count += 1; size += v.fileSize ?? 0 }
            return true
        }
        guard add(url) else { return nil }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                     errorHandler: { _, _ in false }) else { return nil }
        for case let u as URL in e { if !add(u) { return nil } }
        return [count, size]
    }
}
