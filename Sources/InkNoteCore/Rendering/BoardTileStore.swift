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
        init(key: TileKey, snapshot: BoardSnapshot, store: BoardTileStore, completion: @escaping @MainActor (TileKey) -> Void) {
            self.key = key; self.snapshot = snapshot; self.store = store; self.completion = completion
        }
        override func main() {
            guard !isCancelled, let store else { return }
            store.beforeRender?(key)
            guard !isCancelled else { return }
            store.midRender?(key)
            let img = BoardTileStore.renderTile(key, snapshot: snapshot)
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

    public init(cacheBytes: Int = 320 << 20, concurrency: Int = 3) {
        limit = max(cacheBytes, 1)
        queue.maxConcurrentOperationCount = max(concurrency, 1)
        queue.qualityOfService = .userInitiated
        queue.name = "inknote.board-tiles"
    }

    /// Số tile đã render thật (test hook).
    public var renderCount: Int { lock.lock(); defer { lock.unlock() }; return rendered }
    public var cachedBytes: Int { lock.lock(); defer { lock.unlock() }; return bytes }
    public var pendingCount: Int { lock.lock(); defer { lock.unlock() }; return inflight.count }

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

    /// Yêu cầu các tile `keys` (theo thứ tự ưu tiên). Tile còn mới bỏ qua; tile đang render được giữ;
    /// tile đang chờ mà không còn trong `keys` bị huỷ. `completion` chạy trên main mỗi khi một tile mới được cài.
    public func request(_ keys: [TileKey], snapshot: BoardSnapshot, completion: @escaping @MainActor (TileKey) -> Void) {
        lock.lock()
        let wanted = Set(keys)
        for (k, job) in inflight where !wanted.contains(k) {
            job.cancel()
            inflight[k] = nil
        }
        var ops: [Operation] = []
        for k in keys {
            if let e = entries[k], !e.stale { continue }
            if let j = inflight[k] {
                if !j.dirtied {
                    j.completion = completion
                    continue
                }
                j.cancel()   // đã bị invalidate: render lại từ snapshot mới
            }
            let job = Job(key: k, snapshot: snapshot, store: self, completion: completion)
            job.epoch = epoch
            inflight[k] = job
            ops.append(job)
        }
        lock.unlock()
        if !ops.isEmpty { queue.addOperations(ops, waitUntilFinished: false) }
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

    /// Chỉ giữ các tile trong `keys` (ngoài ra, nếu có `rect`: giữ tile ở các cấp KHÁC giao `rect` để làm ảnh thay thế).
    public func retainOnly(_ keys: Set<TileKey>, keepingOtherLevelsIntersecting rect: CGRect? = nil) {
        let levels = Set(keys.map(\.level))
        lock.lock(); defer { lock.unlock() }
        for (k, e) in entries where !keys.contains(k) {
            if let rect, !levels.contains(k.level), TileMath.worldRect(of: k).intersects(rect) { continue }
            bytes -= e.bytes
            entries[k] = nil
        }
    }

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
