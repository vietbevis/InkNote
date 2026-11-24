import AppKit
import UniformTypeIdentifiers

enum ImportError: LocalizedError {
    case unreadable
    case locked
    case empty
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Không đọc được file."
        case .locked: return "PDF đang bị khoá bằng mật khẩu."
        case .empty: return "File không có nội dung."
        case .unsupported(let name): return "Định dạng chưa hỗ trợ: \(name)"
        }
    }
}

/// Chuyển file ngoài (PDF, Word, RTF, HTML, TXT/MD, ảnh) thành các trang của sổ tay.
/// - PDF: mỗi trang PDF là nền của một trang (vector, có thể viết đè lên).
/// - Word/RTF/HTML/TXT: dàn trang bằng TextKit thành PDF khổ A4 rồi nhập như PDF.
/// - Ảnh: mỗi ảnh thành một trang có nền là ảnh.
enum DocumentImporter {
    static var allowedTypes: [UTType] {
        var t: [UTType] = [.pdf, .image, .rtf, .rtfd, .plainText, .html]
        for ext in ["docx", "doc", "odt", "md", "markdown"] {
            if let u = UTType(filenameExtension: ext) { t.append(u) }
        }
        return t
    }

    static func makePages(from url: URL, assets: AssetStore) throws -> [Page] {
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)

        if ext == "pdf" || (type?.conforms(to: .pdf) ?? false) {
            let name = try assets.importFile(url)
            return try pdfPages(asset: name, assets: assets)
        }
        if let type, type.conforms(to: .image) {
            return [try imagePage(url: url, assets: assets)]
        }

        let text = try attributedString(from: url)
        guard text.length > 0 else { throw ImportError.empty }
        let data = TextPaginator.pdfData(from: text, pageSize: PageSizePreset.a4Portrait.size)
        let name = try assets.add(data: data, ext: "pdf")
        return try pdfPages(asset: name, assets: assets)
    }

    static func pdfPages(asset: String, assets: AssetStore) throws -> [Page] {
        guard let doc = assets.pdf(asset) else { throw ImportError.unreadable }
        guard doc.isUnlocked else { throw ImportError.locked }
        let n = doc.numberOfPages
        guard n > 0 else { throw ImportError.empty }
        var pages: [Page] = []
        pages.reserveCapacity(n)
        for i in 0..<n {
            if let p = doc.page(at: i + 1) {
                pages.append(Page(size: PDFUtil.displaySize(p), background: .pdf(asset: asset, index: i)))
            }
        }
        return pages
    }

    static func imagePage(url: URL, assets: AssetStore) throws -> Page {
        guard let img = NSImage(contentsOf: url), img.size.width > 0, img.size.height > 0 else {
            throw ImportError.unreadable
        }
        let name = try assets.importFile(url)
        let width: CGFloat = img.size.width > img.size.height ? 842 : 595
        let height = (width * img.size.height / img.size.width).rounded()
        return Page(size: CGSize(width: width, height: height), background: .image(asset: name))
    }

    static func attributedString(from url: URL) throws -> NSAttributedString {
        let ext = url.pathExtension.lowercased()
        let plainExts: Set<String> = ["txt", "text", "md", "markdown", "csv", "json", "log",
                                      "swift", "ts", "js", "py", "java", "c", "cpp", "h", "sql"]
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

/// Dàn trang một NSAttributedString thành PDF nhiều trang bằng TextKit.
enum TextPaginator {
    static func pdfData(from text: NSAttributedString, pageSize: CGSize, margin: CGFloat = 56) -> Data {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let containerSize = CGSize(width: pageSize.width - margin * 2, height: pageSize.height - margin * 2)

        var containers: [NSTextContainer] = []
        while containers.count < 3000 {
            let tc = NSTextContainer(size: containerSize)
            tc.lineFragmentPadding = 0
            layout.addTextContainer(tc)
            containers.append(tc)
            let range = layout.glyphRange(for: tc)
            if NSMaxRange(range) >= layout.numberOfGlyphs || range.length == 0 { break }
        }

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return Data() }

        for tc in containers {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: pageSize.height)
            ctx.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            let range = layout.glyphRange(for: tc)
            let origin = CGPoint(x: margin, y: margin)
            layout.drawBackground(forGlyphRange: range, at: origin)
            layout.drawGlyphs(forGlyphRange: range, at: origin)
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}
