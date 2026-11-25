import AppKit
import ImageIO
import Foundation

/// Bọc CGImage để đưa vào NSCache.
final class CGImageBox {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// Tệp đính kèm của một sổ tay (PDF, ảnh…) nằm trong thư mục `assets/`.
/// An toàn khi dùng từ nhiều luồng: dictionary được bảo vệ bằng `NSLock`; mỗi tệp PDF có một nhóm nhỏ
/// `CGPDFDocument` (CGPDFDocument không an toàn khi vẽ đồng thời trên CÙNG một bản, nên mỗi lời gọi `withPDF`
/// mượn riêng một bản — các trang của cùng tài liệu render song song được); ảnh được cache trong NSCache có giới hạn.
public final class AssetStore: @unchecked Sendable {
    public let folder: URL
    /// Số bản `CGPDFDocument` tối đa mở cùng lúc cho một tệp (≥ số luồng render của `PDFRenderService`).
    public static let pdfInstancesPerFile = 4

    /// Các bản mở của một tệp PDF: lấy bản rảnh, chưa đủ `limit` thì mở thêm, đủ rồi thì chờ bản được trả.
    /// Chỉ mở thêm khi thật sự có tranh chấp, nên dùng tuần tự vẫn chỉ tốn một bản.
    private final class PDFPool {
        let url: URL
        let limit: Int
        private let cond = NSCondition()
        private var idle: [CGPDFDocument]
        private var opened = 1

        init(url: URL, first: CGPDFDocument, limit: Int) {
            self.url = url; self.limit = max(1, limit); idle = [first]
        }

        func checkout() -> CGPDFDocument? {
            cond.lock()
            while idle.isEmpty && opened >= limit { cond.wait() }
            if let d = idle.popLast() { cond.unlock(); return d }
            opened += 1
            cond.unlock()
            if let d = AssetStore.openPDF(url) { return d }
            cond.lock(); opened -= 1; cond.signal(); cond.unlock()
            return nil
        }

        func checkin(_ d: CGPDFDocument) {
            cond.lock(); idle.append(d); cond.signal(); cond.unlock()
        }
    }

    private let lock = NSLock()
    private var pdfs: [String: PDFPool] = [:]
    private let imageCache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.totalCostLimit = 256 * 1024 * 1024
        return c
    }()

    public init(notebookFolder: URL) {
        folder = notebookFolder.appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    @discardableResult
    public func importFile(_ src: URL) throws -> String {
        let ext = src.pathExtension.lowercased()
        let name = UUID().uuidString + (ext.isEmpty ? "" : "." + ext)
        try FileManager.default.copyItem(at: src, to: url(for: name))
        return name
    }

    public func add(data: Data, ext: String) throws -> String {
        let name = UUID().uuidString + "." + ext
        try data.write(to: url(for: name), options: .atomic)
        return name
    }

    // MARK: PDF

    static func openPDF(_ url: URL) -> CGPDFDocument? {
        guard let d = CGPDFDocument(url as CFURL) else { return nil }
        if d.isEncrypted && !d.isUnlocked { _ = d.unlockWithPassword("") }
        return d
    }

    private func pdfPool(_ name: String) -> PDFPool? {
        lock.lock(); defer { lock.unlock() }
        if let p = pdfs[name] { return p }
        let u = url(for: name)
        guard let d = Self.openPDF(u) else { return nil }
        let p = PDFPool(url: u, first: d, limit: Self.pdfInstancesPerFile)
        pdfs[name] = p
        return p
    }

    /// Chạy `body` với một bản `CGPDFDocument` của riêng lời gọi này (không ai khác dùng bản đó cùng lúc).
    /// nil nếu không mở được file. Không được gọi lồng nhau cho cùng một tệp trên cùng luồng.
    public func withPDF<T>(_ name: String, _ body: (CGPDFDocument) -> T) -> T? {
        guard let pool = pdfPool(name), let doc = pool.checkout() else { return nil }
        defer { pool.checkin(doc) }
        return body(doc)
    }

    // MARK: Images

    /// Kích thước điểm ảnh (đã tính hướng EXIF) đọc từ metadata, không giải mã ảnh.
    public func imagePixelSize(_ name: String) -> CGSize? {
        Self.pixelSize(of: url(for: name))
    }

    public static func pixelSize(of url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue
        else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation) ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    private func fullImage(_ name: String) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url(for: name) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let size = Self.pixelSize(of: url(for: name)) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(max(size.width, size.height).rounded(.up))),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Xoá một tệp đính kèm (dùng để dọn khi nhập thất bại).
    public func remove(_ name: String) {
        lock.lock(); pdfs[name] = nil; lock.unlock()
        try? FileManager.default.removeItem(at: url(for: name))
    }

    static func bucket(for maxPixel: CGFloat) -> Int {
        var b = 64
        let target = Int(min(max(maxPixel, 1), 16384).rounded(.up))
        while b < target { b <<= 1 }
        return b
    }

    /// Ảnh đã thu nhỏ (cạnh dài ≤ luỹ thừa 2 gần nhất không nhỏ hơn `maxPixel`, và không bao giờ phóng to
    /// quá ảnh gốc), có áp dụng hướng EXIF. Cache theo (tên, bucket).
    /// `maxPixel == nil`: giải mã nguyên độ phân giải gốc (dùng khi xuất), không đưa vào cache.
    public func image(_ name: String, maxPixel: CGFloat?) -> CGImage? {
        guard let maxPixel else { return fullImage(name) }
        let bucket = Self.bucket(for: maxPixel)
        let key = "\(name)#\(bucket)" as NSString
        if let hit = imageCache.object(forKey: key) { return hit.image }
        guard let src = CGImageSourceCreateWithURL(url(for: name) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        var target = bucket
        if let size = Self.pixelSize(of: url(for: name)) {
            target = min(bucket, max(1, Int(max(size.width, size.height).rounded(.up))))
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: target,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        imageCache.setObject(CGImageBox(img), forKey: key, cost: img.bytesPerRow * img.height)
        return img
    }

    /// Chỉ tra cache (không giải mã): bucket đúng nếu có, không thì bucket gần nhất đang có (cao rồi thấp).
    public func cachedImage(_ name: String, maxPixel: CGFloat) -> (image: CGImage, exact: Bool)? {
        let want = Self.bucket(for: maxPixel)
        var sizes: [Int] = []
        var b = 64
        while b <= 16384 { sizes.append(b); b <<= 1 }
        let ordered = sizes.filter { $0 >= want } + sizes.filter { $0 < want }.reversed()
        for s in ordered {
            if let hit = imageCache.object(forKey: "\(name)#\(s)" as NSString) { return (hit.image, s == want) }
        }
        return nil
    }

    private var decoding = Set<String>()

    /// Như `decodeImageAsync` nhưng chỉ khởi chạy nếu (tên, bucket) chưa đang giải mã và chưa có trong cache.
    /// Trả về true nếu đã khởi chạy (khi đó `completion` sẽ chạy trên main); false = bỏ qua (đang giải mã hoặc đã có).
    @discardableResult
    public func requestDecode(_ name: String, maxPixel: CGFloat, completion: @escaping @MainActor () -> Void) -> Bool {
        let key = "\(name)#\(Self.bucket(for: maxPixel))"
        lock.lock()
        if decoding.contains(key) { lock.unlock(); return false }
        decoding.insert(key)
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            _ = image(name, maxPixel: maxPixel)
            lock.lock(); decoding.remove(key); lock.unlock()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
        return true
    }

    /// Giải mã ảnh trên queue nền (cùng đường ImageIO + cache như `image`), rồi gọi `completion` trên main.
    public func decodeImageAsync(_ name: String, maxPixel: CGFloat, completion: @escaping @MainActor () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            _ = image(name, maxPixel: maxPixel)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
    }
}
