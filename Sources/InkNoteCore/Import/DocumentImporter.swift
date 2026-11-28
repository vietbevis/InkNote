import AppKit
import UniformTypeIdentifiers

public enum ImportError: LocalizedError {
    case unreadable
    case locked
    case empty
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable: return "Không đọc được file."
        case .locked: return "PDF đang bị khoá bằng mật khẩu."
        case .empty: return "File không có nội dung."
        case .unsupported(let name): return "Định dạng chưa hỗ trợ: \(name)"
        }
    }
}

/// Kết quả phân loại các file được thả vào app.
public struct DropClassification: Equatable, Sendable {
    public var documents: [URL]    // → mỗi file một sổ tay, giữ thứ tự đầu vào
    public var images: [URL]       // → gộp thành một whiteboard, giữ thứ tự đầu vào
    public var unsupported: [URL]
}

/// Chuyển file ngoài (PDF, Word, RTF, HTML, TXT/MD, ảnh) thành các trang của sổ tay.
/// - PDF: mỗi trang PDF là nền của một trang (vector, có thể viết đè lên).
/// - Word/RTF/HTML/TXT: dàn trang bằng TextKit thành PDF khổ A4 rồi nhập như PDF.
/// - Ảnh: mỗi ảnh thành một trang có nền là ảnh.
public enum DocumentImporter {
    public static var allowedTypes: [UTType] {
        var t: [UTType] = [.pdf, .image, .rtf, .rtfd, .plainText, .html]
        for ext in ["docx", "doc", "odt", "md", "markdown"] {
            if let u = UTType(filenameExtension: ext) { t.append(u) }
        }
        return t
    }

    /// Phân loại file thả vào: ảnh → images, loại còn lại trong `allowedTypes` → documents, còn lại (kể cả thư mục) → unsupported.
    public static func classifyDrop(_ urls: [URL]) -> DropClassification {
        var result = DropClassification(documents: [], images: [], unsupported: [])
        for url in urls {
            // URL web (http/https…) không phải file cục bộ: không được tải về (tránh treo UI do NSAttributedString(url:)).
            guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension.lowercased()) else {
                result.unsupported.append(url)
                continue
            }
            let isDir = url.hasDirectoryPath
                || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            // Thư mục thường → không hỗ trợ; riêng gói .rtfd (thực chất là thư mục) vẫn là tài liệu.
            // (Tra theo đuôi thuần cho "rtfd" chỉ ra kiểu động, nên với thư mục phải tra kèm conformingTo: .package.)
            if isDir {
                let pkg = UTType(filenameExtension: url.pathExtension.lowercased(), conformingTo: .package)
                if pkg?.conforms(to: .rtfd) == true {
                    result.documents.append(url)
                } else {
                    result.unsupported.append(url)
                }
                continue
            }
            if type.conforms(to: .image) {
                result.images.append(url)
            } else if allowedTypes.contains(where: { type.conforms(to: $0) }) {
                result.documents.append(url)
            } else {
                result.unsupported.append(url)
            }
        }
        return result
    }

    /// Nhập file thành các trang. Chạy nền (Task.detached) với loại an toàn; loại khác (HTML, webarchive, đuôi lạ…) chạy trên MainActor vì có thể dùng WebKit.
    public static func makePages(from url: URL, assets: AssetStore) async throws -> [Page] {
        if requiresMainThread(url) {
            return try await MainActor.run { try makePagesSync(from: url, assets: assets) }
        }
        return try await Task.detached(priority: .userInitiated) {
            try makePagesSync(from: url, assets: assets)
        }.value
    }

    private static let plainExts: Set<String> = ["txt", "text", "md", "markdown", "csv", "json", "log",
                                                  "swift", "ts", "js", "py", "java", "c", "cpp", "h", "sql"]
    private static let officeExts: Set<String> = ["docx", "doc", "odt", "rtf", "rtfd"]

    /// Chỉ các loại đã biết là an toàn mới chạy nền: pdf, ảnh, docx/doc/odt/rtf/rtfd và văn bản thuần.
    /// Mọi thứ khác (html, htm, shtml, webarchive, đuôi lạ → NSAttributedString tự nhận dạng, có thể dùng WebKit) chạy trên main.
    public static func requiresMainThread(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" || plainExts.contains(ext) || officeExts.contains(ext) { return false }
        if let t = UTType(filenameExtension: ext), t.conforms(to: .pdf) || t.conforms(to: .image) { return false }
        return true
    }

    /// Bản đồng bộ (dùng trong test và bên trong các tác vụ nền).
    public static func makePagesSync(from url: URL, assets: AssetStore) throws -> [Page] {
        // Thất bại ở bước nào cũng không để lại tệp mồ côi trong assets/.
        var added: [String] = []
        do {
            return try makePagesTracking(from: url, assets: assets, added: &added)
        } catch {
            for name in added { assets.remove(name) }
            throw error
        }
    }

    private static func makePagesTracking(from url: URL, assets: AssetStore, added: inout [String]) throws -> [Page] {
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)

        if ext == "pdf" || (type?.conforms(to: .pdf) ?? false) {
            let name = try assets.importFile(url)
            added.append(name)
            return try pdfPages(asset: name, assets: assets)
        }
        if let type, type.conforms(to: .image) {
            let page = try imagePage(url: url, assets: assets)
            if case .image(let asset) = page.background { added.append(asset) }
            return [page]
        }

        let text = try attributedString(from: url)
        guard text.length > 0 else { throw ImportError.empty }
        let data = TextPaginator.pdfData(from: text, pageSize: PageSizePreset.a4Portrait.size)
        let name = try assets.add(data: data, ext: "pdf")
        added.append(name)
        return try pdfPages(asset: name, assets: assets)
    }

    public static func pdfPages(asset: String, assets: AssetStore) throws -> [Page] {
        enum Result { case unreadable, locked, empty, pages([Page]) }
        let r: Result = assets.withPDF(asset) { doc in
            guard doc.isUnlocked else { return .locked }
            let n = doc.numberOfPages
            guard n > 0 else { return .empty }
            var pages: [Page] = []
            pages.reserveCapacity(n)
            for i in 0..<n {
                if let p = doc.page(at: i + 1) {
                    pages.append(Page(size: PDFUtil.displaySize(p), background: .pdf(asset: asset, index: i)))
                }
            }
            return .pages(pages)
        } ?? .unreadable
        switch r {
        case .unreadable: throw ImportError.unreadable
        case .locked: throw ImportError.locked
        case .empty: throw ImportError.empty
        case .pages(let p): return p
        }
    }

    public static func imagePage(url: URL, assets: AssetStore) throws -> Page {
        guard let px = AssetStore.pixelSize(of: url), px.width > 0, px.height > 0 else {
            throw ImportError.unreadable
        }
        let name = try assets.importFile(url)
        let width: CGFloat = px.width > px.height ? 842 : 595
        let height = (width * px.height / px.width).rounded()
        return Page(size: CGSize(width: width, height: height), background: .image(asset: name))
    }

    public static func attributedString(from url: URL) throws -> NSAttributedString {
        let ext = url.pathExtension.lowercased()
        if plainExts.contains(ext) {
            let s = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1))
            guard let s else { throw ImportError.unreadable }
            let proseExts: Set<String> = ["txt", "text", "md", "markdown"]
            let font = proseExts.contains(ext)
                ? NSFont.systemFont(ofSize: 12)
                : NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            return NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.black])
        }

        var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        switch ext {
        case "docx": opts[.documentType] = NSAttributedString.DocumentType.officeOpenXML
        case "doc": opts[.documentType] = NSAttributedString.DocumentType.docFormat
        case "odt": opts[.documentType] = NSAttributedString.DocumentType.openDocument
        case "rtf": opts[.documentType] = NSAttributedString.DocumentType.rtf
        case "rtfd": opts[.documentType] = NSAttributedString.DocumentType.rtfd
        case "html", "htm":
            opts[.documentType] = NSAttributedString.DocumentType.html
            opts[.characterEncoding] = String.Encoding.utf8.rawValue
        default: break
        }
        do {
            return try NSAttributedString(url: url, options: opts, documentAttributes: nil)
        } catch {
            throw ImportError.unsupported(url.lastPathComponent)
        }
    }
}

