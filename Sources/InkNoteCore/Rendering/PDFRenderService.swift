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

/// Thẻ huỷ của MỘT yêu cầu. `cancel(token)` chỉ bỏ waiter này.
public struct RenderToken: Hashable, Sendable {
    fileprivate let id: Int
    fileprivate let key: PDFPageKey?
    fileprivate let bucket: CGFloat
}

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
    fileprivate struct Flight: Hashable { let key: PDFPageKey; let bucket: CGFloat }
    fileprivate struct Waiter { let id: Int; let completion: @MainActor (CGImage?, CGFloat) -> Void }

    private let cache = NSCache<KeyBox, ImageBox>()
    private let previews = NSCache<KeyBox, ImageBox>()
    let queue: OperationQueue
    private let maxPixels: Int
    private let lock = NSLock()
    private var flights: [Flight: (op: Operation, waiters: [Waiter])] = [:]
    private var rendered = 0
    private var nextWaiter = 0
    /// Waiter của yêu cầu trúng cache (giao ở lượt main kế tiếp, vẫn huỷ được).
    private var hitWaiters: [Int: Waiter] = [:]

    public init(cacheBytes: Int = 384 << 20, maxPixels: Int = 16_000_000, concurrency: Int = 3) {
        self.maxPixels = maxPixels
        cache.totalCostLimit = cacheBytes
        previews.totalCostLimit = 48 << 20
        queue = OperationQueue()
        queue.name = "inknote.pdf-render"
        queue.maxConcurrentOperationCount = concurrency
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

    /// Mỗi `completion` chạy đúng một lần trên main: ảnh khi thành công, `nil` khi huỷ hoặc render thất bại.
    @discardableResult
    public func request(_ key: PDFPageKey, pageSize: CGSize, assets: AssetStore, density: CGFloat,
                        priority: RenderPriority, completion: @escaping @MainActor (CGImage?, CGFloat) -> Void) -> RenderToken {
        let bucket = Self.bucket(forDensity: density, pageSize: pageSize, maxPixels: maxPixels)
        let flight = Flight(key: key, bucket: bucket)
        let hit = cached(key, bucket: bucket)
        lock.lock()
        nextWaiter += 1
        let waiter = Waiter(id: nextWaiter, completion: completion)
        let token = RenderToken(id: waiter.id, key: hit == nil ? key : nil, bucket: bucket)
        if let hit {
            hitWaiters[waiter.id] = waiter
            lock.unlock()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock(); let w = self.hitWaiters.removeValue(forKey: waiter.id); self.lock.unlock()
                if let w { MainActor.assumeIsolated { w.completion(hit, bucket) } }
            }
            return token
        }
        if var f = flights[flight] {
            f.waiters.append(waiter)
            if priority == .visible { f.op.queuePriority = .high }
            flights[flight] = f
            lock.unlock()
            return token
        }
        let op = BlockOperation()
        #if DEBUG || INKNOTE_PROBE
        let enq = RenderProbe.now()
        #endif
        op.addExecutionBlock { [weak self, unowned op] in
            guard let self, !op.isCancelled else { return }
            #if DEBUG || INKNOTE_PROBE
            let t0 = RenderProbe.now()
            #endif
            self.run(flight, pageSize: pageSize, assets: assets, op: op)
            #if DEBUG || INKNOTE_PROBE
            RenderProbe.record(priority: priority, bucket: bucket, enqueued: enq, started: t0, finished: RenderProbe.now(),
                               pixels: Int(pageSize.width * bucket * pageSize.height * bucket))
            #endif
        }
        switch priority {
        case .visible: op.queuePriority = .high; op.qualityOfService = .userInitiated
        case .prefetch: op.queuePriority = .normal; op.qualityOfService = .utility
        case .thumbnail: op.queuePriority = .low; op.qualityOfService = .utility
        }
        flights[flight] = (op, [waiter])
        lock.unlock()
        queue.addOperation(op)
        return token
    }

    private func run(_ flight: Flight, pageSize: CGSize, assets: AssetStore, op: Operation) {
        let image = assets.withPDF(flight.key.asset) { doc -> CGImage? in
            guard let page = doc.page(at: flight.key.index + 1) else { return nil }
            return PDFUtil.bitmap(page, size: pageSize, scale: flight.bucket)
        } ?? nil
        lock.lock()
        if image != nil { rendered += 1 }
        // Chỉ nhận các waiter còn lại của đúng flight này (waiter đã huỷ đã được báo nil ở `cancel`).
        var waiters: [Waiter] = []
        if flights[flight]?.op === op { waiters = flights[flight]!.waiters; flights[flight] = nil }
        lock.unlock()
        if let image {
            let box = ImageBox(image)
            let cost = image.bytesPerRow * image.height
            if flight.bucket <= 0.25 { previews.setObject(box, forKey: KeyBox(flight.key, 0.25), cost: cost) }
            else { cache.setObject(box, forKey: KeyBox(flight.key, flight.bucket), cost: cost) }
        }
        guard !waiters.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { for w in waiters { w.completion(image, flight.bucket) } }
        }
    }

    /// Huỷ đúng yêu cầu của `token`: waiter nhận nil; chỉ khi không còn waiter nào thì mới huỷ thao tác render.
    public func cancel(_ token: RenderToken) {
        lock.lock()
        var dropped: Waiter?
        if let w = hitWaiters.removeValue(forKey: token.id) {
            dropped = w
        } else if let key = token.key {
            let flight = Flight(key: key, bucket: token.bucket)
            if var f = flights[flight], let i = f.waiters.firstIndex(where: { $0.id == token.id }) {
                dropped = f.waiters.remove(at: i)
                if f.waiters.isEmpty { f.op.cancel(); flights[flight] = nil } else { flights[flight] = f }
            }
        }
        lock.unlock()
        if let dropped {
            let bucket = token.bucket
            DispatchQueue.main.async { MainActor.assumeIsolated { dropped.completion(nil, bucket) } }
        }
    }
}
