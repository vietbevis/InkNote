import CoreGraphics
import Foundation

/// Ảnh chụp bất biến của bảng trắng để render tile ngoài main thread.
/// `index` phải được dựng từ đúng `page.strokes` (nếu lệch số lượng, renderer bỏ qua chỉ mục và lọc theo bounds).
public struct BoardSnapshot: Sendable {
    public let page: Page
    public let index: SpatialGrid
    public let assets: AssetStore
    /// Phiên bản nội dung (revision của trang) mà snapshot phản ánh.
    public let version: Int
    public init(page: Page, index: SpatialGrid, assets: AssetStore, version: Int) {
        self.page = page; self.index = index; self.assets = assets; self.version = version
    }
}

/// Ảnh thay thế khi tile đúng cấp chưa có: một phần (`sourceRect`, pixel, gốc trên-trái) của tile cấp khác,
/// vẽ vào `worldRect`.
public struct TilePlaceholder {
    public let image: CGImage
    public let sourceRect: CGRect
    public let worldRect: CGRect
}

/// Kho tile của bảng trắng: render nền (OperationQueue), cache LRU theo byte, đánh dấu cũ (stale) khi nội dung đổi.
/// Tile cũ vẫn được trả về để hiển thị cho đến khi bản mới thay thế (không nháy trắng).
public final class BoardTileStore: @unchecked Sendable {
    private final class Entry {
        let image: CGImage
        let bytes: Int
        let version: Int
        var stale: Bool
        var lastUse: UInt64
        init(image: CGImage, version: Int, stale: Bool, lastUse: UInt64) {
            self.image = image; self.version = version; self.stale = stale; self.lastUse = lastUse
            self.bytes = image.bytesPerRow * image.height
        }
    }

    private final class Job: Operation, @unchecked Sendable {
        let key: TileKey
        let snapshot: BoardSnapshot
        weak var store: BoardTileStore?
        /// Bị invalidate trong lúc chờ/đang render → kết quả cài ở trạng thái cũ.
        var dirtied = false
        /// Epoch của kho lúc tạo job; mọi invalidate sau đó giao tile này đều làm kết quả bị coi là cũ.
        var epoch: UInt64 = 0
        var completion: @MainActor (TileKey) -> Void
        #if DEBUG || INKNOTE_PROBE
        let enqueued = RenderProbe.now()
        #endif
        init(key: TileKey, snapshot: BoardSnapshot, store: BoardTileStore, completion: @escaping @MainActor (TileKey) -> Void) {
            self.key = key; self.snapshot = snapshot; self.store = store; self.completion = completion
        }
        override func main() {
            guard !isCancelled, let store else { return }
            store.beforeRender?(key)
            guard !isCancelled else { return }
            store.midRender?(key)
            #if DEBUG || INKNOTE_PROBE
            let started = RenderProbe.now()
            #endif
            let img = BoardTileStore.renderTile(key, snapshot: snapshot)
            #if DEBUG || INKNOTE_PROBE
            TileProbe.record(key, priority: queuePriority.rawValue, enqueued: enqueued, started: started, finished: RenderProbe.now())
            #endif
            store.finish(self, image: img)
        }
    }

    private let lock = NSLock()
    private var entries: [TileKey: Entry] = [:]
    private var inflight: [TileKey: Job] = [:]
    private var bytes = 0
    private var useClock: UInt64 = 0
    /// Epoch tăng mỗi lần invalidate; `invalidations` giữ các lần gần nhất để job (kể cả job đã bị huỷ) kiểm tra.
    private var epoch: UInt64 = 0
    private var invalidations: [(epoch: UInt64, rect: CGRect)] = []
    private static let invalidationLogLimit = 512
    private var rendered = 0
    private let limit: Int
    private let queue = OperationQueue()
    /// Chỉ dùng trong test: chạy trên luồng render ngay trước khi vẽ tile.
    var beforeRender: (@Sendable (TileKey) -> Void)?
    /// Chỉ dùng trong test: sau khi đã qua kiểm tra huỷ, ngay trước khi vẽ (job không còn huỷ được nữa).
    var midRender: (@Sendable (TileKey) -> Void)?

    /// Số luồng render mặc định: số lõi trừ 2 (chừa main thread + hệ thống), trong khoảng 2…8.
    /// Tile độc lập nhau nên render song song gần tuyến tính; quá 8 thì tranh băng thông bộ nhớ, lợi ít.
    public static var defaultConcurrency: Int {
        #if DEBUG || INKNOTE_PROBE
        // Đo hiệu năng: ép số luồng (`INKNOTE_TILE_THREADS=n`).
        if let n = ProcessInfo.processInfo.environment["INKNOTE_TILE_THREADS"].flatMap(Int.init), n > 0 { return n }
        #endif
        return min(8, max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
    }

    /// Số byte của một tile (512 × 512 RGBA).
    public static let tileBytes = TileMath.tilePixels * TileMath.tilePixels * 4

    public init(cacheBytes: Int = 320 << 20, concurrency: Int = BoardTileStore.defaultConcurrency) {
        limit = max(cacheBytes, 1)
        queue.maxConcurrentOperationCount = max(concurrency, 1)
        queue.qualityOfService = .userInitiated
        queue.name = "inknote.board-tiles"
    }

    /// Số tile đã render thật (test hook).
    public var renderCount: Int { lock.lock(); defer { lock.unlock() }; return rendered }
    public var cachedBytes: Int { lock.lock(); defer { lock.unlock() }; return bytes }
    public var pendingCount: Int { lock.lock(); defer { lock.unlock() }; return inflight.count }
    /// Số tile cache chứa được trước khi phải bỏ bớt (LRU).
    public var capacityTiles: Int { limit / Self.tileBytes }
    public var concurrency: Int { queue.maxConcurrentOperationCount }

    // MARK: Lookup

    public func tile(_ k: TileKey) -> (image: CGImage, stale: Bool, version: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let e = entries[k] else { return nil }
        touch(e)
        return (e.image, e.stale, e.version)
    }

    /// Tile cấp thô hơn gần nhất đang có trong cache, cắt đúng phần phủ `k`.
    public func placeholder(for k: TileKey) -> TilePlaceholder? {
        lock.lock(); defer { lock.unlock() }
        return coarserPlaceholder(for: k)
    }

    /// Ảnh thay thế cho `k`: tile cấp thô hơn (một ảnh), nếu không có thì các tile con cấp mịn hơn đang có.
    public func placeholders(for k: TileKey) -> [TilePlaceholder] {
        lock.lock(); defer { lock.unlock() }
        if let p = coarserPlaceholder(for: k) { return [p] }
        guard k.level < TileMath.maxLevel else { return [] }
        var out: [TilePlaceholder] = []
        for dy in 0...1 {
            for dx in 0...1 {
                let c = TileKey(level: k.level + 1, tx: k.tx * 2 + dx, ty: k.ty * 2 + dy)
                if let e = entries[c] {
                    touch(e)
                    out.append(TilePlaceholder(image: e.image,
                                               sourceRect: CGRect(x: 0, y: 0, width: e.image.width, height: e.image.height),
                                               worldRect: TileMath.worldRect(of: c)))
                }
            }
        }
        return out
    }

    private func coarserPlaceholder(for k: TileKey) -> TilePlaceholder? {
        let child = TileMath.worldRect(of: k)
        var level = k.level - 1
        var shift = 1
        while level >= TileMath.minLevel {
            let p = TileKey(level: level, tx: k.tx >> shift, ty: k.ty >> shift)
            if let e = entries[p] {
                touch(e)
                let pr = TileMath.worldRect(of: p)
                let d = CGFloat(e.image.width) / pr.width
                let src = CGRect(x: (child.minX - pr.minX) * d, y: (child.minY - pr.minY) * d,
                                 width: child.width * d, height: child.height * d)
                return TilePlaceholder(image: e.image, sourceRect: src, worldRect: child)
            }
            level -= 1
            shift += 1
        }
        return nil
    }

    private func touch(_ e: Entry) {
        useClock &+= 1
        e.lastUse = useClock
    }

    // MARK: Requests

    /// Yêu cầu các tile `keys` (theo thứ tự ưu tiên, cùng mức gấp `.visible`). Xem `request(_:keep:snapshot:completion:)`.
    public func request(_ keys: [TileKey], snapshot: BoardSnapshot, completion: @escaping @MainActor (TileKey) -> Void) {
        request(keys.map { TileRequest($0, .visible) }, snapshot: snapshot, completion: completion)
    }

    /// Yêu cầu các tile trong `items` (theo thứ tự ưu tiên; mức gấp → `queuePriority`). Tile còn mới bỏ qua
    /// (được đánh dấu vừa dùng để LRU không bỏ nó trước); tile đang chờ/đang render được giữ và cập nhật mức gấp.
    /// Job đang chờ mà không còn được xin: nếu còn trong `keep` (vùng giữ) thì hạ xuống mức thấp nhất thay vì huỷ
    /// — pan liên tục không huỷ/xin lại các tile ở rìa mỗi khung hình; ngoài `keep` thì huỷ.
    /// `completion` chạy trên main mỗi khi một tile mới được cài.
    public func request(_ items: [TileRequest], keep: Set<TileKey> = [], snapshot: BoardSnapshot,
                        completion: @escaping @MainActor (TileKey) -> Void) {
        lock.lock()
        var wanted = [TileKey: TilePriority](minimumCapacity: items.count)
        for it in items where wanted[it.key] == nil { wanted[it.key] = it.priority }
        var cancelled = 0
        for (k, job) in inflight where wanted[k] == nil {
            if keep.contains(k), !job.dirtied {
                if !job.isExecuting { job.queuePriority = .veryLow }
                continue
            }
            job.cancel()
            inflight[k] = nil
            cancelled += 1
        }
        #if DEBUG || INKNOTE_PROBE
        TileProbe.cancelled(cancelled)
        #else
        _ = cancelled
        #endif
        var ops: [Operation] = []
        var added = Set<TileKey>()
        for it in items where added.insert(it.key).inserted {
            let k = it.key
            let qp = Self.queuePriority(it.priority)
            if let e = entries[k] {
                touch(e)
                if !e.stale { continue }
            }
            if let j = inflight[k] {
                if !j.dirtied {
                    j.completion = completion
                    if !j.isExecuting, j.queuePriority != qp { j.queuePriority = qp }
                    continue
                }
                j.cancel()   // đã bị invalidate: render lại từ snapshot mới
            }
            let job = Job(key: k, snapshot: snapshot, store: self, completion: completion)
            job.epoch = epoch
            job.queuePriority = qp
            inflight[k] = job
            ops.append(job)
        }
        lock.unlock()
        if !ops.isEmpty { queue.addOperations(ops, waitUntilFinished: false) }
    }

    static func queuePriority(_ p: TilePriority) -> Operation.QueuePriority {
        switch p {
        case .visible: return .veryHigh
        case .backdrop: return .high
        case .ahead: return .normal
        case .margin: return .low
        }
    }

    private func finish(_ job: Job, image: CGImage?) {
        lock.lock()
        rendered += 1
        let isCurrent = inflight[job.key] === job
        if isCurrent { inflight[job.key] = nil }
        let stale = job.dirtied || invalidatedSince(job.epoch, key: job.key)
        if let image {
            let v = job.snapshot.version
            if isCurrent || entries[job.key].map({ $0.version < v || ($0.version == v && $0.stale) }) ?? true {
                install(job.key, Entry(image: image, version: v, stale: stale, lastUse: 0))
            }
        }
        let completion = job.completion
        lock.unlock()
        guard isCurrent, image != nil else { return }
        let key = job.key
        DispatchQueue.main.async { MainActor.assumeIsolated { completion(key) } }
    }

    /// Có invalidate nào sau `since` giao tile `key` không (log đã bị cắt bớt → coi là có).
    private func invalidatedSince(_ since: UInt64, key: TileKey) -> Bool {
        guard epoch > since else { return false }
        if let first = invalidations.first, first.epoch > since + 1 { return true }
        if invalidations.isEmpty { return true }
        let r = TileMath.worldRect(of: key)
        return invalidations.contains { $0.epoch > since && $0.rect.intersects(r) }
    }

    private func install(_ k: TileKey, _ e: Entry) {
        if let old = entries[k] { bytes -= old.bytes }
        touch(e)
        entries[k] = e
        bytes += e.bytes
        while bytes > limit, entries.count > 1 {
            guard let victim = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) else { break }
            bytes -= victim.value.bytes
            entries[victim.key] = nil
        }
    }

    // MARK: Invalidation / eviction

    /// Đánh dấu cũ mọi tile (mọi cấp) giao `worldRect`, kể cả tile đang render. Ảnh vẫn được giữ để hiển thị.
    public func invalidate(worldRect: CGRect) {
        guard !worldRect.isNull else { return }
        let r = worldRect.isInfinite ? worldRect : worldRect.insetBy(dx: -1, dy: -1)
        lock.lock(); defer { lock.unlock() }
        epoch += 1
        invalidations.append((epoch, r))
        if invalidations.count > Self.invalidationLogLimit { invalidations.removeFirst(invalidations.count - Self.invalidationLogLimit) }
        for (k, e) in entries where !e.stale && TileMath.worldRect(of: k).intersects(r) { e.stale = true }
        for (k, j) in inflight where TileMath.worldRect(of: k).intersects(r) { j.dirtied = true }
    }

    /// Chỉ giữ các tile trong `keys` (ngoài ra, nếu có `rect`: giữ tile ở các cấp KHÔNG có mặt trong `keys` mà giao
    /// `rect` để làm ảnh thay thế khi vừa đổi cấp). Các cấp có trong `keys` (cấp mịn, cấp nền thô) chỉ giữ đúng `keys`.
    public func retainOnly(_ keys: Set<TileKey>, keepingOtherLevelsIntersecting rect: CGRect? = nil) {
        let levels = Set(keys.map(\.level))
        var dropped: [CGImage] = []
        lock.lock()
        for (k, e) in entries where !keys.contains(k) {
            if let rect, !levels.contains(k.level), TileMath.worldRect(of: k).intersects(rect) { continue }
            bytes -= e.bytes
            entries[k] = nil
            dropped.append(e.image)
        }
        lock.unlock()
        // Đổi cấp có thể bỏ hàng trăm tile 1 MB một lúc: giải phóng bộ nhớ ngoài main thread (không giật khung hình).
        if !dropped.isEmpty { Self.releaseQueue.async { _ = dropped.count } }
    }

    private static let releaseQueue = DispatchQueue(label: "inknote.board-tiles.release", qos: .utility)

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        for j in inflight.values { j.cancel() }
        inflight.removeAll()
        entries.removeAll()
        bytes = 0
    }

    // MARK: Rendering

    /// Vẽ một tile 512×512 (nền trong suốt) từ snapshot. Gọi được trên mọi luồng.
    public static func renderTile(_ k: TileKey, snapshot: BoardSnapshot) -> CGImage? {
        let rect = TileMath.worldRect(of: k)
        let d = TileMath.pixelDensity(level: k.level)
        let px = TileMath.tilePixels
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(px))
        ctx.scaleBy(x: d, y: -d)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        var o = RenderOptions()
        let clip = rect.insetBy(dx: -1, dy: -1)
        o.clip = clip
        o.scale = d
        o.clipToPage = false
        o.drawBackground = false
        o.minStrokeScreenSize = 0.75
        o.simplifyBelowScreenSize = 6
        o.exactImageSize = true
        if snapshot.index.count == snapshot.page.strokes.count {
            o.visibleStrokeIndices = snapshot.index.query(clip)
        }
        PageRenderer.drawPage(snapshot.page, in: ctx, assets: snapshot.assets, options: o)
        return ctx.makeImage()
    }
}

/// Vùng vừa thay đổi mà tile phủ nó chưa được render lại: view vẽ nội dung các vùng này dạng vector
/// đè lên tile cũ cho tới khi mọi tile (ở cấp đang hiển thị) phủ vùng đó đã mới (không nháy/mất nét vừa vẽ).
public struct PendingRegions: Sendable {
    public let limit: Int
    private var items: [(rect: CGRect, version: Int)] = []

    public init(limit: Int = 256) { self.limit = max(limit, 1) }

    public var count: Int { items.count }

    public mutating func add(_ rect: CGRect, version: Int) {
        guard !rect.isNull, !rect.isInfinite, rect.width.isFinite, rect.height.isFinite else { return }
        items.append((rect, version))
        if items.count > limit { items.removeFirst(items.count - limit) }
    }

    public func regions(intersecting r: CGRect) -> [CGRect] {
        items.filter { $0.rect.intersects(r) }.map(\.rect)
    }

    /// Bỏ các vùng mà mọi tile cấp `level` phủ phần nhìn thấy của nó đã mới (phiên bản ≥ phiên bản của vùng).
    public mutating func prune(level: Int, visible: CGRect, isFresh: (TileKey, Int) -> Bool) {
        items.removeAll { item in
            let area = item.rect.intersection(visible)
            guard !area.isNull else { return false }
            let keys = TileMath.tiles(covering: area, level: level)
            return !keys.isEmpty && keys.allSatisfy { isFresh($0, item.version) }
        }
    }

    public mutating func removeAll() { items.removeAll() }
}
