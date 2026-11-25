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

/// Thứ tự ưu tiên: trang đang thấy > đọc trước khi cuộn > thumbnail thanh bên.
public enum RenderPriority: Sendable {
    case visible, prefetch, thumbnail
    var rank: Int {
        switch self {
        case .visible: return 0
        case .prefetch: return 1
        case .thumbnail: return 2
        }
    }
}

/// Thẻ huỷ của MỘT yêu cầu. `cancel(token)` chỉ bỏ waiter này.
public struct RenderToken: Hashable, Sendable {
    fileprivate let id: Int
    fileprivate let key: PDFPageKey?
    fileprivate let bucket: CGFloat
}

/// Trang nào cần đọc trước (render sẵn) khi cuộn: các trang trong cửa sổ ±1 khung nhìn mà chưa thấy,
/// ưu tiên phía đang cuộn tới, gần trước xa sau. Hàm thuần để test được.
public enum RenderScheduler {
    /// - Parameters:
    ///   - visible: các trang đang giao với khung nhìn (có thể rỗng khi khung nhìn nằm giữa hai trang).
    ///   - window: các trang trong vùng mở rộng (thường là khung nhìn ± một khung nhìn).
    ///   - direction: > 0 đang cuộn xuống, < 0 đang cuộn lên, 0 đứng yên (xen kẽ hai phía theo khoảng cách).
    ///   - limit: số trang tối đa trả về.
    public static func pagesToPrefetch(visible: Range<Int>, window: Range<Int>, direction: Int, limit: Int) -> [Int] {
        guard limit > 0 else { return [] }
        let ahead = Array(max(visible.upperBound, window.lowerBound)..<max(window.upperBound, visible.upperBound))
        let behind = Array((window.lowerBound..<max(min(visible.lowerBound, window.upperBound), window.lowerBound)).reversed())
        var out: [Int] = []
        out.reserveCapacity(min(limit, ahead.count + behind.count))
        if direction > 0 {
            out = ahead + behind
        } else if direction < 0 {
            out = behind + ahead
        } else {
            for i in 0..<max(ahead.count, behind.count) {
                if i < ahead.count { out.append(ahead[i]) }
                if i < behind.count { out.append(behind[i]) }
            }
        }
        return Array(out.prefix(limit))
    }

    /// Ảnh xem trước cho các trang không có view: huỷ yêu cầu của trang không còn cần (ra khỏi khung nhìn,
    /// đã có bitmap), rồi bắt đầu thêm theo thứ tự `needed` tới khi đủ `limit` yêu cầu cùng lúc.
    public static func placeholderPreviews<K: Hashable>(inFlight: Set<K>, needed: [K], limit: Int) -> (cancel: [K], start: [K]) {
        let neededSet = Set(needed)
        let cancel = inFlight.filter { !neededSet.contains($0) }
        var room = max(0, limit - (inFlight.count - cancel.count))
        var start: [K] = []
        for k in needed where room > 0 && !inFlight.contains(k) {
            start.append(k)
            room -= 1
        }
        return (Array(cancel), start)
    }
}

/// Rasteriser PDF bất đồng bộ: bucket mật độ điểm ảnh (bước ≤ 1/3), cache LRU theo dung lượng,
/// gộp các yêu cầu trùng, ảnh xem trước nhỏ (bucket 0.25) để làm placeholder.
/// Lập lịch riêng (không dùng OperationQueue): yêu cầu `.visible` luôn chạy trước, và luôn chừa một luồng
/// cho chúng — prefetch/thumbnail chỉ dùng tối đa `concurrency − 1` luồng nên không bao giờ chặn trang đang thấy.
/// Mỗi luồng render mượn một `CGPDFDocument` riêng từ `AssetStore` nên các trang của CÙNG một tài liệu render song song.
/// Luồng chính KHÔNG được gọi `AssetStore.withPDF`; chỉ các luồng render ở đây gọi.
public final class PDFRenderService: @unchecked Sendable {
    public static let shared = PDFRenderService()
    static let buckets: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 3.5, 4, 5, 6, 8]
    public static let previewBucket: CGFloat = 0.25
    /// Giới hạn điểm ảnh của một bitmap trang (lúc đứng yên).
    public static let maxPixels = 16_000_000
    /// Giới hạn khi đang cuộn: đủ cho A4/Letter vừa chiều rộng trên màn retina (bucket 4), nhỏ hơn khi phóng lớn;
    /// dừng cuộn thì trang thấy được nâng lên bucket thật.
    public static let scrollingMaxPixels = 8_500_000

    fileprivate struct Flight: Hashable { let key: PDFPageKey; let bucket: CGFloat }
    fileprivate struct Waiter { let id: Int; let completion: @MainActor (CGImage?, CGFloat) -> Void }
    private struct Job {
        var waiters: [Waiter]
        var priority: RenderPriority
        var started = false
        /// Đang chiếm một luồng "ưu tiên thấp" (bắt đầu khi còn là prefetch/thumbnail).
        var low = false
        let pageSize: CGSize
        let assets: AssetStore
        let enqueued: Double
    }

    private let cache: PageImageCache
    private let previews: PageImageCache
    private let pixelLimit: Int
    private let concurrency: Int
    private let lock = NSLock()
    private var jobs: [Flight: Job] = [:]
    /// Hàng đợi FIFO theo mức ưu tiên (chỉ số = `rank`).
    private var pending: [[Flight]] = [[], [], []]
    private var running = 0
    private var runningLow = 0
    private var rendered = 0
    private var nextWaiter = 0
    /// Waiter của yêu cầu trúng cache (giao ở lượt main kế tiếp, vẫn huỷ được).
    private var hitWaiters: [Int: Waiter] = [:]
    private let active = DispatchGroup()
    private var pressure: DispatchSourceMemoryPressure?
    private var suspended = false

    /// Mặc định: cache tỉ lệ với RAM (256–640 MB), tối đa 4 luồng render.
    public init(cacheBytes: Int = PDFRenderService.defaultCacheBytes, maxPixels: Int = PDFRenderService.maxPixels,
                concurrency: Int = PDFRenderService.defaultConcurrency) {
        pixelLimit = maxPixels
        self.concurrency = max(1, concurrency)
        cache = PageImageCache(costLimit: cacheBytes)
        previews = PageImageCache(costLimit: 48 << 20)
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            if src.data.contains(.critical) {
                self.cache.trim(toCost: 0)
                self.previews.trim(toCost: self.previews.costLimit / 2)
            } else {
                self.cache.trim(toCost: self.cache.costLimit / 2)
            }
        }
        src.activate()
        pressure = src
    }

    deinit { pressure?.cancel() }

    public static var defaultCacheBytes: Int {
        let ram = Int(min(ProcessInfo.processInfo.physicalMemory, UInt64(Int.max)))
        return min(max(ram / 32, 256 << 20), 640 << 20)
    }

    public static var defaultConcurrency: Int { min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)) }

    /// Số lần thực sự render (dùng cho test).
    public var renderCount: Int { lock.lock(); defer { lock.unlock() }; return rendered }

    /// Test: tạm không khởi chạy việc mới (việc đang chạy vẫn chạy tiếp).
    var isSuspended: Bool {
        get { lock.lock(); defer { lock.unlock() }; return suspended }
        set { lock.lock(); suspended = newValue; lock.unlock(); pump() }
    }

    /// Test: chờ tới khi không còn việc đang chờ hay đang chạy.
    func waitUntilIdle() {
        while true {
            active.wait()
            lock.lock(); let busy = running > 0 || pending.contains { !$0.isEmpty }; lock.unlock()
            if !busy { return }
            Thread.sleep(forTimeInterval: 0.001)
        }
    }

    // MARK: Bucket

    /// Bucket nhỏ nhất ≥ `d`. Nếu nó vượt `maxPixels` thì dùng đúng mật độ trần của khổ trang này
    /// (√(maxPixels / diện tích), làm tròn xuống 0.01) — nét nhất có thể, thay vì tụt hẳn xuống bucket dưới.
    public static func bucket(forDensity d: CGFloat, pageSize: CGSize, maxPixels: Int) -> CGFloat {
        let b = buckets.first(where: { $0 >= d - 1e-6 }) ?? buckets[buckets.count - 1]
        let area = max(pageSize.width * pageSize.height, 1)
        guard area * b * b > CGFloat(maxPixels) else { return b }
        return max((sqrt(CGFloat(maxPixels) / area) * 100).rounded(.down) / 100, 0.01)
    }

    /// Giới hạn điểm ảnh của bitmap trang: nhỏ hơn khi đang cuộn.
    public static func pixelCap(scrolling: Bool) -> Int {
        scrolling ? min(scrollingMaxPixels, maxPixels) : maxPixels
    }

    /// Bucket nên xin cho mật độ `needed` (= độ phóng × backing scale). Khi đang cuộn, giới hạn số điểm ảnh.
    /// Xin render bucket này thì truyền cùng giới hạn (`request(…, maxPixels: pixelCap(scrolling:))`) để nó không bị snap lại.
    public static func targetBucket(needed: CGFloat, pageSize: CGSize, scrolling: Bool) -> CGFloat {
        bucket(forDensity: needed, pageSize: pageSize, maxPixels: pixelCap(scrolling: scrolling))
    }

    /// Có cần render bitmap khác thay cho bitmap đang có (`displayed`, nil = chưa có gì) không.
    /// Thiếu nét so với min(mật độ cần, bucket đích) → cần; dư quá 2× mật độ cần (sau khi thu nhỏ) → cần bản nhỏ hơn.
    public static func needsRender(displayed: CGFloat?, needed: CGFloat, target: CGFloat) -> Bool {
        guard let d = displayed, d > previewBucket else { return true }
        if d + 1e-3 < min(needed, target) { return true }
        return needed < d * 0.5
    }

    // MARK: Cache

    /// Cache: bucket nhỏ nhất ≥ `density` → bucket lớn nhất có sẵn → xem trước. Không bao giờ render.
    /// Không truyền `density` → trả bản chi tiết nhất đang có. Không cấp phát; đánh dấu "vừa dùng" cho LRU.
    public func bestAvailable(_ key: PDFPageKey, density: CGFloat? = nil) -> (image: CGImage, scale: CGFloat)? {
        if let hit = cache.best(key, density: density) { return hit }
        if let i = previews.image(key, bucket: Self.previewBucket) { return (i, Self.previewBucket) }
        return nil
    }

    /// Ảnh đã cache cho đúng bucket cần (không render).
    func cached(_ key: PDFPageKey, bucket: CGFloat) -> CGImage? {
        (bucket <= Self.previewBucket ? previews : cache).image(key, bucket: bucket)
    }

    /// Đang có yêu cầu render (đang chờ hoặc đang chạy) cho đúng bucket này.
    public func isRendering(_ key: PDFPageKey, bucket: CGFloat) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return jobs[Flight(key: key, bucket: bucket)] != nil
    }

    // MARK: Request

    /// Mỗi `completion` chạy đúng một lần trên main: ảnh khi thành công, `nil` khi huỷ hoặc render thất bại.
    /// `maxPixels`: giới hạn điểm ảnh khi snap `density` (nil = giới hạn của service). Bucket đã chọn bằng
    /// `targetBucket(…, scrolling: true)` phải đi kèm `pixelCap(scrolling: true)`, nếu không nó bị snap lên bucket lớn hơn.
    @discardableResult
    public func request(_ key: PDFPageKey, pageSize: CGSize, assets: AssetStore, density: CGFloat, maxPixels: Int? = nil,
                        priority: RenderPriority, completion: @escaping @MainActor (CGImage?, CGFloat) -> Void) -> RenderToken {
        let limit = min(maxPixels ?? pixelLimit, pixelLimit)
        let bucket = Self.bucket(forDensity: density, pageSize: pageSize, maxPixels: limit)
        let flight = Flight(key: key, bucket: bucket)
        lock.lock()
        // Tra cache khi đang giữ khoá: việc vừa xong (vào cache rồi mới gỡ job, cũng dưới khoá này) luôn được thấy là trúng.
        let hit = cached(key, bucket: bucket)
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
        if var job = jobs[flight] {
            job.waiters.append(waiter)
            if !job.started && priority.rank < job.priority.rank {
                // Nâng hạng: chuyển sang hàng đợi ưu tiên cao hơn (cuối hàng).
                pending[job.priority.rank].removeAll { $0 == flight }
                pending[priority.rank].append(flight)
                job.priority = priority
            } else if priority.rank < job.priority.rank {
                job.priority = priority
            }
            jobs[flight] = job
            lock.unlock()
            pump()
            return token
        }
        #if DEBUG || INKNOTE_PROBE
        let enq = RenderProbe.now()
        #else
        let enq = 0.0
        #endif
        jobs[flight] = Job(waiters: [waiter], priority: priority, pageSize: pageSize, assets: assets, enqueued: enq)
        pending[priority.rank].append(flight)
        lock.unlock()
        pump()
        return token
    }

    /// Khởi chạy việc đang chờ khi còn luồng: `.visible` trước; việc ưu tiên thấp chừa lại một luồng.
    private func pump() {
        var start: [(Flight, Job)] = []
        lock.lock()
        while !suspended && running < concurrency {
            var pick: Flight?
            if !pending[0].isEmpty {
                pick = pending[0].removeFirst()
            } else if runningLow < max(1, concurrency - 1) {
                if !pending[1].isEmpty { pick = pending[1].removeFirst() }
                else if !pending[2].isEmpty { pick = pending[2].removeFirst() }
            }
            guard let flight = pick else { break }
            guard var job = jobs[flight], !job.started else { continue }
            job.started = true
            job.low = job.priority != .visible
            jobs[flight] = job
            running += 1
            if job.low { runningLow += 1 }
            start.append((flight, job))
        }
        lock.unlock()
        for (flight, job) in start {
            active.enter()
            let qos: DispatchQoS.QoSClass = job.priority == .thumbnail ? .utility : .userInitiated
            DispatchQueue.global(qos: qos).async { [self] in
                execute(flight, job)
                active.leave()
            }
        }
    }

    private func execute(_ flight: Flight, _ job: Job) {
        #if DEBUG || INKNOTE_PROBE
        let t0 = RenderProbe.now()
        #endif
        let image = job.assets.withPDF(flight.key.asset, urgent: job.priority == .visible) { doc -> CGImage? in
            guard let page = doc.page(at: flight.key.index + 1) else { return nil }
            return PDFUtil.bitmap(page, size: job.pageSize, scale: flight.bucket)
        } ?? nil
        // Vào cache TRƯỚC khi gỡ job: yêu cầu mới tới giữa chừng hoặc gộp vào job, hoặc trúng cache.
        if let image {
            (flight.bucket <= Self.previewBucket ? previews : cache).insert(image, for: flight.key, bucket: flight.bucket)
        }
        lock.lock()
        if image != nil { rendered += 1 }
        let finished = jobs.removeValue(forKey: flight)
        let waiters = finished?.waiters ?? []
        running -= 1
        if job.low { runningLow -= 1 }
        lock.unlock()
        #if DEBUG || INKNOTE_PROBE
        RenderProbe.record(priority: finished?.priority ?? job.priority, bucket: flight.bucket, enqueued: job.enqueued, started: t0,
                           finished: RenderProbe.now(), pixels: image.map { $0.width * $0.height } ?? 0)
        #endif
        pump()
        guard !waiters.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { for w in waiters { w.completion(image, flight.bucket) } }
        }
    }

    /// Huỷ đúng yêu cầu của `token`: waiter nhận nil. Khi không còn waiter: việc chưa chạy bị bỏ;
    /// việc đang chạy vẫn chạy xong và vào cache (có ích khi cuộn ngược lại).
    public func cancel(_ token: RenderToken) {
        lock.lock()
        var dropped: Waiter?
        if let w = hitWaiters.removeValue(forKey: token.id) {
            dropped = w
        } else if let key = token.key {
            let flight = Flight(key: key, bucket: token.bucket)
            if var job = jobs[flight], let i = job.waiters.firstIndex(where: { $0.id == token.id }) {
                dropped = job.waiters.remove(at: i)
                if job.waiters.isEmpty && !job.started {
                    pending[job.priority.rank].removeAll { $0 == flight }
                    jobs[flight] = nil
                } else {
                    jobs[flight] = job
                }
            }
        }
        lock.unlock()
        if let dropped {
            let bucket = token.bucket
            DispatchQueue.main.async { MainActor.assumeIsolated { dropped.completion(nil, bucket) } }
        }
    }
}

/// Cache bitmap trang theo dung lượng, bỏ mục ít dùng gần đây nhất trước (NSCache bỏ tuỳ ý, kể cả trang vừa xem).
/// An toàn đa luồng. Mỗi trang giữ vài bucket; tra cứu một lần băm, không cấp phát.
final class PageImageCache: @unchecked Sendable {
    private struct Entry { let bucket: CGFloat; let image: CGImage; let cost: Int; var stamp: UInt64 }
    let costLimit: Int
    private let lock = NSLock()
    private var entries: [PDFPageKey: [Entry]] = [:]
    private var clock: UInt64 = 0
    private var total = 0

    init(costLimit: Int) { self.costLimit = costLimit }

    var totalCost: Int { lock.lock(); defer { lock.unlock() }; return total }

    func image(_ key: PDFPageKey, bucket: CGFloat) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        guard var list = entries[key], let i = list.firstIndex(where: { $0.bucket == bucket }) else { return nil }
        clock += 1
        list[i].stamp = clock
        entries[key] = list
        return list[i].image
    }

    /// Bucket nhỏ nhất ≥ `density`, không có thì lớn nhất; `density == nil` → lớn nhất.
    func best(_ key: PDFPageKey, density: CGFloat?) -> (image: CGImage, scale: CGFloat)? {
        lock.lock(); defer { lock.unlock() }
        guard var list = entries[key], !list.isEmpty else { return nil }
        var pick = -1, largest = 0
        for (i, e) in list.enumerated() {
            if e.bucket > list[largest].bucket { largest = i }
            if let d = density, e.bucket >= d - 1e-6, pick < 0 || e.bucket < list[pick].bucket { pick = i }
        }
        if pick < 0 { pick = largest }
        clock += 1
        list[pick].stamp = clock
        entries[key] = list
        return (list[pick].image, list[pick].bucket)
    }

    func insert(_ image: CGImage, for key: PDFPageKey, bucket: CGFloat) {
        let cost = image.bytesPerRow * image.height
        guard cost <= costLimit else { return }
        lock.lock(); defer { lock.unlock() }
        clock += 1
        var list = entries[key] ?? []
        if let i = list.firstIndex(where: { $0.bucket == bucket }) { total -= list[i].cost; list.remove(at: i) }
        list.append(Entry(bucket: bucket, image: image, cost: cost, stamp: clock))
        entries[key] = list
        total += cost
        evict(downTo: costLimit)
    }

    func trim(toCost limit: Int) {
        lock.lock(); defer { lock.unlock() }
        evict(downTo: max(0, limit))
    }

    /// Gọi khi đang giữ khoá. O(số mục) mỗi lần bỏ — vài trăm mục là cùng.
    private func evict(downTo limit: Int) {
        while total > limit {
            var oldKey: PDFPageKey?, oldIndex = 0, oldStamp = UInt64.max
            for (k, list) in entries {
                for (i, e) in list.enumerated() where e.stamp < oldStamp { oldStamp = e.stamp; oldKey = k; oldIndex = i }
            }
            guard let k = oldKey, var list = entries[k] else { return }
            total -= list[oldIndex].cost
            list.remove(at: oldIndex)
            entries[k] = list.isEmpty ? nil : list
        }
    }
}
