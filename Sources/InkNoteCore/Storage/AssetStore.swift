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
    /// Nhóm rảnh (không bản nào đang mượn) quá chừng này giây thì thả các bản thừa, chỉ giữ một.
    public static let pdfIdleTrimDelay: TimeInterval = 10

    /// Các bản mở của một tệp PDF: lấy bản rảnh, chưa đủ `limit` thì mở thêm, đủ rồi thì chờ bản được trả.
    /// Chỉ mở thêm khi thật sự có tranh chấp, nên dùng tuần tự vẫn chỉ tốn một bản. Các bản thừa được thả khi
    /// `trim()` (đóng sổ, áp lực bộ nhớ) hoặc khi cả nhóm rảnh `idleDelay` giây; bản đang mượn không bao giờ bị đóng.
    /// Người chờ `urgent` (render trang đang thấy) được giao bản trả về trước người chờ thường (xuất, nhập…).
    private final class PDFPool: @unchecked Sendable {
        let url: URL
        let limit: Int
        let idleDelay: TimeInterval
        private let cond = NSCondition()
        private var idle: [CGPDFDocument]
        private var opened = 1
        private var inUse = 0
        private var urgentWaiting = 0
        private var lastUse = ProcessInfo.processInfo.systemUptime
        private var trimScheduled = false

        init(url: URL, first: CGPDFDocument, limit: Int, idleDelay: TimeInterval) {
            self.url = url; self.limit = max(1, limit); self.idleDelay = idleDelay; idle = [first]
        }

        var openCount: Int { cond.lock(); defer { cond.unlock() }; return opened }

        func checkout(urgent: Bool) -> CGPDFDocument? {
            cond.lock()
            if urgent { urgentWaiting += 1 }
            while (idle.isEmpty && opened >= limit) || (!urgent && urgentWaiting > 0) { cond.wait() }
            if urgent {
                urgentWaiting -= 1
                if urgentWaiting == 0 { cond.broadcast() }   // người chờ thường được thử lại
            }
            inUse += 1
            if let d = idle.popLast() { cond.unlock(); return d }
            opened += 1
            cond.unlock()
            if let d = AssetStore.openPDF(url) { return d }
            cond.lock(); opened -= 1; inUse -= 1; cond.broadcast(); cond.unlock()
            return nil
        }

        func checkin(_ d: CGPDFDocument) {
            cond.lock()
            idle.append(d)
            inUse -= 1
            lastUse = ProcessInfo.processInfo.systemUptime
            let schedule = opened > 1 && !trimScheduled
            if schedule { trimScheduled = true }
            cond.broadcast()
            cond.unlock()
            if schedule { scheduleIdleTrim(after: idleDelay) }
        }

        /// Thả các bản đang rảnh cho tới khi chỉ còn một bản mở (bản đang mượn vẫn được tính và giữ nguyên).
        func trim() {
            cond.lock()
            let dropped = trimLocked()
            cond.unlock()
            _ = dropped   // giải phóng ngoài khoá
        }

        private func trimLocked() -> [CGPDFDocument] {
            var dropped: [CGPDFDocument] = []
            while opened > 1, let d = idle.popLast() { dropped.append(d); opened -= 1 }
            return dropped
        }

        private func scheduleIdleTrim(after delay: TimeInterval) {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(delay, 0.01)) { [weak self] in
                self?.idleTick()
            }
        }

        private func idleTick() {
            cond.lock()
            let quiet = ProcessInfo.processInfo.systemUptime - lastUse
            var dropped: [CGPDFDocument] = []
            var again: TimeInterval?
            if opened <= 1 {
                trimScheduled = false
            } else if inUse == 0 && quiet >= idleDelay - 0.001 {
                dropped = trimLocked()
                trimScheduled = false
            } else {
                again = inUse > 0 ? idleDelay : idleDelay - quiet
            }
            cond.unlock()
            _ = dropped
            if let again { scheduleIdleTrim(after: again) }
        }
    }

    /// Mọi AssetStore đã mở PDF (tham chiếu yếu): áp lực bộ nhớ → thả bản thừa của tất cả.
    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private let stores = NSHashTable<AssetStore>.weakObjects()
        private var pressure: DispatchSourceMemoryPressure?

        func add(_ store: AssetStore) {
            lock.lock(); defer { lock.unlock() }
            stores.add(store)
            guard pressure == nil else { return }
            let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
            src.setEventHandler { AssetStore.trimAllPDFs() }
            src.activate()
            pressure = src
        }

        var all: [AssetStore] { lock.lock(); defer { lock.unlock() }; return stores.allObjects }
    }
    private static let registry = Registry()

    private let lock = NSLock()
    private var pdfs: [String: PDFPool] = [:]
    private let imageCache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.totalCostLimit = 256 * 1024 * 1024
        return c
    }()

    /// Ảnh xem trước nhỏ (cạnh dài ≤ `previewPixels`) của mỗi ảnh đã từng giải mã — cache riêng nên không bị các bản
    /// giải mã lớn đẩy ra. View vẽ trên main thread (không giải mã đồng bộ) dùng nó khi mọi cỡ lớn đã bị bỏ khỏi
    /// cache: ảnh mờ trong lúc chờ giải mã thay vì ô xám (vd. kéo ảnh bằng lasso trên bảng nhiều ảnh lớn).
    private let previewCache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()
    public static let previewPixels = 512
    /// Khoá riêng cho sổ sách ảnh (cỡ gốc, cỡ đã giải mã, giải mã đang chạy): không tranh với `lock` (mở PDF có I/O).
    private let imageLock = NSLock()
    /// Kích thước gốc (đã tính EXIF) đã đọc — tránh đọc metadata tệp mỗi lần tra cache.
    private var pixelSizes: [String: CGSize] = [:]
    /// Các cỡ đã từng giải mã của mỗi ảnh (bản giải mã có thể đã bị NSCache bỏ) — `cachedImage` tra theo đây.
    private var decodedSizes: [String: Set<Int>] = [:]
    /// Các lần giải mã đang chạy, theo khoá cache: luồng khác cần cùng ảnh thì chờ dùng chung (không giải mã trùng).
    private var decodesInFlight: [String: PendingDecode] = [:]

    private final class PendingDecode: @unchecked Sendable {
        private let group = DispatchGroup()
        private(set) var result: CGImage?
        init() { group.enter() }
        func finish(_ img: CGImage?) { result = img; group.leave() }
        func wait() -> CGImage? { group.wait(); return result }
    }

    private let pdfLimit: Int
    private let pdfIdleDelay: TimeInterval

    public init(notebookFolder: URL, pdfInstancesPerFile: Int = AssetStore.pdfInstancesPerFile,
                pdfIdleTrimDelay: TimeInterval = AssetStore.pdfIdleTrimDelay) {
        pdfLimit = pdfInstancesPerFile
        pdfIdleDelay = pdfIdleTrimDelay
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
        let p = PDFPool(url: u, first: d, limit: pdfLimit, idleDelay: pdfIdleDelay)
        if pdfs.isEmpty { Self.registry.add(self) }
        pdfs[name] = p
        return p
    }

    /// Chạy `body` với một bản `CGPDFDocument` của riêng lời gọi này (không ai khác dùng bản đó cùng lúc).
    /// nil nếu không mở được file. Không được gọi lồng nhau cho cùng một tệp trên cùng luồng.
    /// `urgent`: đang render trang người dùng thấy — khi phải chờ, được giao bản trả về trước các lời gọi thường.
    public func withPDF<T>(_ name: String, urgent: Bool = false, _ body: (CGPDFDocument) -> T) -> T? {
        guard let pool = pdfPool(name), let doc = pool.checkout(urgent: urgent) else { return nil }
        defer { pool.checkin(doc) }
        return body(doc)
    }

    /// Thả các bản `CGPDFDocument` thừa đang rảnh của mọi tệp, mỗi tệp giữ tối đa một bản (gọi khi đóng sổ).
    public func trimPDFs() {
        lock.lock(); let pools = Array(pdfs.values); lock.unlock()
        for p in pools { p.trim() }
    }

    /// Áp lực bộ nhớ: `trimPDFs()` trên mọi AssetStore còn sống.
    static func trimAllPDFs() {
        for store in registry.all { store.trimPDFs() }
    }

    /// Số bản đang mở (rảnh + đang mượn) của một tệp (test).
    func openPDFCount(_ name: String) -> Int {
        lock.lock(); let p = pdfs[name]; lock.unlock()
        return p?.openCount ?? 0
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
        imageLock.lock(); pixelSizes[name] = nil; decodedSizes[name] = nil; imageLock.unlock()
        try? FileManager.default.removeItem(at: url(for: name))
    }

    static func bucket(for maxPixel: CGFloat) -> Int {
        var b = 64
        let target = Int(min(max(maxPixel, 1), 16384).rounded(.up))
        while b < target { b <<= 1 }
        return b
    }

    /// Cạnh dài gốc (pixel) của ảnh; `read == false`: chỉ dùng giá trị đã biết (không đọc tệp — an toàn trên main).
    private func longSide(_ name: String, read: Bool) -> Int? {
        imageLock.lock()
        if let s = pixelSizes[name] { imageLock.unlock(); return Int(max(s.width, s.height).rounded(.up)) }
        imageLock.unlock()
        guard read, let s = Self.pixelSize(of: url(for: name)) else { return nil }
        imageLock.lock(); pixelSizes[name] = s; imageLock.unlock()
        return Int(max(s.width, s.height).rounded(.up))
    }

    /// Cỡ giải mã thật của một bucket: không lớn hơn ảnh gốc — các bucket vượt cỡ gốc (vd. 4096 và 8192 của ảnh
    /// 4032 px) dùng chung MỘT bản giải mã thay vì mỗi bucket một bản nguyên cỡ.
    private func decodeSize(_ name: String, bucket: Int, read: Bool) -> Int {
        guard let long = longSide(name, read: read) else { return bucket }
        return max(1, min(bucket, long))
    }

    private static func cacheKey(_ name: String, _ size: Int) -> NSString { "\(name)#\(size)" as NSString }

    /// Ảnh đã thu nhỏ (cạnh dài ≤ luỹ thừa 2 gần nhất không nhỏ hơn `maxPixel`, và không bao giờ phóng to
    /// quá ảnh gốc), có áp dụng hướng EXIF. Cache theo (tên, cỡ giải mã); mỗi (tên, cỡ) chỉ giải mã một lần
    /// dù nhiều luồng (tile) cùng cần — luồng đến sau chờ kết quả của luồng đầu.
    /// `exactSize`: cạnh dài đúng bằng `maxPixel` (làm tròn lên), không theo bucket — cho người gọi có tỉ lệ rời rạc
    /// (tile bảng trắng) để vẽ gần 1:1.
    /// `maxPixel == nil`: giải mã nguyên độ phân giải gốc (dùng khi xuất), không đưa vào cache.
    public func image(_ name: String, maxPixel: CGFloat?, exactSize: Bool = false) -> CGImage? {
        guard let maxPixel else { return fullImage(name) }
        let want = exactSize ? Int(min(max(maxPixel, 1), 16384).rounded(.up)) : Self.bucket(for: maxPixel)
        let size = decodeSize(name, bucket: want, read: true)
        let key = Self.cacheKey(name, size)
        if let hit = imageCache.object(forKey: key) { return hit.image }
        imageLock.lock()
        if let hit = imageCache.object(forKey: key) { imageLock.unlock(); return hit.image }
        if let pending = decodesInFlight[key as String] {
            imageLock.unlock()
            return pending.wait()
        }
        let pending = PendingDecode()
        decodesInFlight[key as String] = pending
        imageLock.unlock()
        let img = decode(name, maxPixel: size)
        if let img {
            imageCache.setObject(CGImageBox(img), forKey: key, cost: img.bytesPerRow * img.height)
            storePreview(name, from: img)
        }
        imageLock.lock()
        decodesInFlight[key as String] = nil
        if img != nil { decodedSizes[name, default: []].insert(size) }
        imageLock.unlock()
        pending.finish(img)
        return img
    }

    private func decode(_ name: String, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url(for: name) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Lưu bản xem trước (một lần cho mỗi ảnh) từ một bản đã giải mã.
    private func storePreview(_ name: String, from img: CGImage) {
        let key = name as NSString
        guard previewCache.object(forKey: key) == nil else { return }
        let long = max(img.width, img.height)
        var preview = img
        if long > Self.previewPixels {
            let f = CGFloat(Self.previewPixels) / CGFloat(long)
            let w = max(1, Int((CGFloat(img.width) * f).rounded())), h = max(1, Int((CGFloat(img.height) * f).rounded()))
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = ctx.makeImage() else { return }
            preview = small
        }
        previewCache.setObject(CGImageBox(preview), forKey: key, cost: preview.bytesPerRow * preview.height)
    }

    /// Chỉ tra cache (không giải mã, không đọc tệp): cỡ đúng (bucket) nếu có, không thì cỡ gần nhất đang có
    /// (lớn hơn rồi nhỏ hơn — gồm cả các cỡ "đúng cỡ" do tile giải mã), cuối cùng là bản xem trước nhỏ.
    public func cachedImage(_ name: String, maxPixel: CGFloat) -> (image: CGImage, exact: Bool)? {
        let want = decodeSize(name, bucket: Self.bucket(for: maxPixel), read: false)
        imageLock.lock()
        let sizes = (decodedSizes[name] ?? []).sorted()
        imageLock.unlock()
        let ordered = sizes.filter { $0 >= want } + sizes.filter { $0 < want }.reversed()
        for s in ordered {
            if let hit = imageCache.object(forKey: Self.cacheKey(name, s)) { return (hit.image, s == want) }
        }
        if let p = previewCache.object(forKey: name as NSString) { return (p.image, false) }
        return nil
    }

    /// Chỉ dùng trong test: bỏ mọi bản giải mã (như khi NSCache bị đẩy ra), giữ bản xem trước.
    func purgeDecodedImages() { imageCache.removeAllObjects() }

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
