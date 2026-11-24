import CoreGraphics
import Foundation

public struct PDFPageKey: Hashable, Sendable {
    public let folder: URL
    public let asset: String
    public let index: Int
    public init(folder: URL, asset: String, index: Int) {
        self.folder = folder; self.asset = asset; self.index = index
    }
}

public enum RenderPriority: Sendable { case visible, prefetch, thumbnail }

/// Rasteriser PDF bất đồng bộ: bucket theo luỹ thừa 2 của mật độ điểm ảnh, cache theo dung lượng,
/// gộp các yêu cầu trùng, ảnh xem trước nhỏ (bucket 0.25) luôn sẵn để làm placeholder.
/// Luồng chính KHÔNG được gọi `AssetStore.withPDF`; chỉ các queue render ở đây gọi.
public final class PDFRenderService: @unchecked Sendable {
    public static let shared = PDFRenderService()
    static let buckets: [CGFloat] = [0.25, 0.5, 1, 2, 4, 8]

    private final class KeyBox: NSObject {
        let key: PDFPageKey; let bucket: CGFloat
        init(_ k: PDFPageKey, _ b: CGFloat) { key = k; bucket = b }
        override var hash: Int { var h = Hasher(); h.combine(key); h.combine(bucket); return h.finalize() }
        override func isEqual(_ o: Any?) -> Bool { (o as? KeyBox).map { $0.key == key && $0.bucket == bucket } ?? false }
    }
    private final class ImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }
    private struct Flight: Hashable { let key: PDFPageKey; let bucket: CGFloat }
    private struct Waiter { let id: Int; let completion: @MainActor (CGImage?, CGFloat) -> Void }

    private let cache = NSCache<KeyBox, ImageBox>()
    private let previews = NSCache<KeyBox, ImageBox>()
    private let queue: OperationQueue
    private let maxPixels: Int
    private let lock = NSLock()
    private var flights: [Flight: (op: Operation, waiters: [Waiter])] = [:]
    private var rendered = 0
    private var nextWaiter = 0

    public init(cacheBytes: Int = 384 << 20, maxPixels: Int = 16_000_000) {
        self.maxPixels = maxPixels
        cache.totalCostLimit = cacheBytes
        previews.totalCostLimit = 48 << 20
        queue = OperationQueue()
        queue.name = "inknote.pdf-render"
        queue.maxConcurrentOperationCount = 3
    }

    /// Số lần thực sự render (dùng cho test).
    public var renderCount: Int { lock.lock(); defer { lock.unlock() }; return rendered }

    public static func bucket(forDensity d: CGFloat, pageSize: CGSize, maxPixels: Int) -> CGFloat {
        var idx = buckets.firstIndex(where: { $0 >= d }) ?? buckets.count - 1
        let area = max(pageSize.width * pageSize.height, 1)
        while idx > 0 && area * buckets[idx] * buckets[idx] > CGFloat(maxPixels) { idx -= 1 }
        return buckets[idx]
    }

    public static func shouldRerender(displayed: CGFloat, needed: CGFloat) -> Bool {
        needed > displayed * 1.25 || needed < displayed * 0.5
    }

    /// Cache: bucket đúng → cao hơn gần nhất → thấp hơn gần nhất (cao nhất có sẵn) → xem trước. Không bao giờ render.
    /// Không truyền `density` → trả bản chi tiết nhất đang có.
    public func bestAvailable(_ key: PDFPageKey, density: CGFloat? = nil) -> (image: CGImage, scale: CGFloat)? {
        let full = Self.buckets.filter { $0 > 0.25 }
        let target = density.flatMap { d in full.first(where: { $0 >= d }) } ?? full.last!
        let higher = full.filter { $0 >= target }
        let lower = full.filter { $0 < target }.reversed()
        for b in (density == nil ? full.reversed() : higher + lower) {
            if let i = cache.object(forKey: KeyBox(key, b)) { return (i.image, b) }
        }
        if let i = previews.object(forKey: KeyBox(key, 0.25)) { return (i.image, 0.25) }
        return nil
    }

    /// Ảnh đã cache cho đúng bucket cần (không render).
    func cached(_ key: PDFPageKey, bucket: CGFloat) -> CGImage? {
        (bucket <= 0.25 ? previews : cache).object(forKey: KeyBox(key, bucket))?.image
    }

    public func request(_ key: PDFPageKey, pageSize: CGSize, assets: AssetStore, density: CGFloat,
                        priority: RenderPriority, completion: @escaping @MainActor (CGImage, CGFloat) -> Void) {
        requestResult(key, pageSize: pageSize, assets: assets, density: density, priority: priority) { img, s in
            if let img { completion(img, s) }
        }
    }

    /// Như `request` nhưng báo cả khi render thất bại (ảnh nil) — dùng cho nơi phải chờ kết quả (thumbnail).
    func requestResult(_ key: PDFPageKey, pageSize: CGSize, assets: AssetStore, density: CGFloat,
                       priority: RenderPriority, completion: @escaping @MainActor (CGImage?, CGFloat) -> Void) {
        let bucket = Self.bucket(forDensity: density, pageSize: pageSize, maxPixels: maxPixels)
        if let hit = cached(key, bucket: bucket) {
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(hit, bucket) } }
            return
        }
        let flight = Flight(key: key, bucket: bucket)
        lock.lock()
        nextWaiter += 1
        let waiter = Waiter(id: nextWaiter, completion: completion)
        if var f = flights[flight] {
            f.waiters.append(waiter)
            if priority == .visible { f.op.queuePriority = .high }
            flights[flight] = f
            lock.unlock()
            return
        }
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, unowned op] in
            guard let self, !op.isCancelled else { return }
            self.run(flight, pageSize: pageSize, assets: assets, op: op)
        }
        switch priority {
        case .visible: op.queuePriority = .high; op.qualityOfService = .userInitiated
        case .prefetch: op.queuePriority = .normal; op.qualityOfService = .utility
        case .thumbnail: op.queuePriority = .low; op.qualityOfService = .utility
        }
        flights[flight] = (op, [waiter])
        lock.unlock()
        queue.addOperation(op)
    }

    private func run(_ flight: Flight, pageSize: CGSize, assets: AssetStore, op: Operation) {
        let image = assets.withPDF(flight.key.asset) { doc -> CGImage? in
            guard let page = doc.page(at: flight.key.index + 1) else { return nil }
            return PDFUtil.bitmap(page, size: pageSize, scale: flight.bucket)
        } ?? nil
        lock.lock()
        if image != nil { rendered += 1 }
        let waiters = op.isCancelled ? [] : (flights[flight]?.waiters ?? [])
        if flights[flight]?.op === op { flights[flight] = nil }
        lock.unlock()
        guard let image else {
            if !waiters.isEmpty {
                DispatchQueue.main.async { MainActor.assumeIsolated { for w in waiters { w.completion(nil, flight.bucket) } } }
            }
            return
        }
        let box = ImageBox(image)
        let cost = image.bytesPerRow * image.height
        if flight.bucket <= 0.25 { previews.setObject(box, forKey: KeyBox(flight.key, 0.25), cost: cost) }
        else { cache.setObject(box, forKey: KeyBox(flight.key, flight.bucket), cost: cost) }
        guard !waiters.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { for w in waiters { w.completion(image, flight.bucket) } }
        }
    }

    /// Huỷ các yêu cầu chưa chạy của trang này (trang đã ra khỏi vùng nhìn).
    public func cancel(_ key: PDFPageKey) {
        lock.lock()
        let mine = flights.filter { $0.key.key == key }
        for (f, v) in mine { v.op.cancel(); flights[f] = nil }
        lock.unlock()
    }
}
