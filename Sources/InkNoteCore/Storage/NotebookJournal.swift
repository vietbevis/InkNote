import Foundation

// MARK: - File format

/// Nhật ký ghi nối `journal.bin` cạnh `notebook.json`: mỗi lần lưu chỉ nối phần đổi, thay vì ghi lại cả sổ.
///
/// Định dạng: header `"INKJ"` + phiên bản UInt8 + UUID base (16 byte), rồi các bản ghi
/// `[UInt32 LE độ dài payload][UInt32 LE CRC32 payload][payload]`, payload = JSON một `JournalRecord`.
/// Đọc: base + replay khi UUID header == `journalBase` của base; dừng ở bản ghi cụt / sai CRC / không giải mã
/// được / không áp được. Header sai hoặc lệch base → bỏ cả journal.
enum NotebookJournal {
    static let fileName = "journal.bin"
    static let magic: [UInt8] = Array("INKJ".utf8)
    static let version: UInt8 = 1
    static let headerSize = 4 + 1 + 16
    static let frameOverhead = 8

    /// Ngưỡng nén mặc định: journal vượt `max(256 KB, 25 % notebook.json)` thì ghi lại base đầy đủ.
    static let minCompactBytes = 256 * 1024
    static let compactFraction = 0.25

    static func url(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }

    static func header(base: UUID) -> Data {
        var d = Data(magic)
        d.append(version)
        withUnsafeBytes(of: base.uuid) { d.append(contentsOf: $0) }
        return d
    }

    static func frame(_ payload: Data) -> Data {
        var d = Data(capacity: frameOverhead + payload.count)
        appendLE(UInt32(payload.count), to: &d)
        appendLE(crc32(payload), to: &d)
        d.append(payload)
        return d
    }

    /// Replay `data` (nội dung journal.bin) lên `base`. Trả về sổ sau các bản ghi hợp lệ và độ dài phần hợp lệ
    /// (0 = header sai/lệch base: cả file bị bỏ, lần nối sau ghi đè từ đầu).
    static func replay(_ data: Data, base: UUID, onto notebook: Notebook) -> (notebook: Notebook, length: Int) {
        let bytes = [UInt8](data)
        guard bytes.count >= headerSize, Data(bytes[0..<headerSize]) == header(base: base) else { return (notebook, 0) }
        var nb = notebook
        var off = headerSize
        let dec = JSONDecoder()
        while bytes.count - off >= frameOverhead {
            let len = Int(readLE(bytes, off)), crc = readLE(bytes, off + 4)
            let start = off + frameOverhead
            guard bytes.count - start >= len else { break }            // bản ghi cuối bị cắt
            let payload = Data(bytes[start..<(start + len)])
            guard crc32(payload) == crc,
                  let rec = try? dec.decode(JournalRecord.self, from: payload) else { break }
            var next = nb
            guard (try? rec.apply(to: &next)) != nil else { break }
            nb = next
            off = start + len
        }
        return (nb, off)
    }

    // MARK: CRC32 (IEEE, đa thức đảo 0xEDB88320)

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for b in raw { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }

    private static func appendLE(_ v: UInt32, to d: inout Data) {
        d.append(contentsOf: [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8),
                              UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 24)])
    }

    private static func readLE(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }
}

// MARK: - Records

/// Một lần lưu = một bản ghi (bản ghi cụt thì mất trọn lần lưu đó, không bao giờ áp dở một nửa).
/// - `modified` luôn có; `title`/`kind` chỉ khi đổi.
/// - `order`: thứ tự trang (id) khi có trang thêm/xoá/đổi chỗ.
/// - `pages`: trang đầy đủ — trang chưa có ở trạng thái đã lưu trước, hoặc trang không diễn tả được bằng delta
///   (nét/phần tử chung đổi thứ tự tương đối, id trùng). Không có `order` thì chúng thay trang cùng id tại chỗ.
/// - `deltas`: thay đổi theo trang, áp theo ngữ nghĩa của `PageDiff` (xoá id, rồi chèn theo chỉ số tăng dần).
struct JournalRecord: Codable {
    var modified: Date
    var title: String?
    var kind: NotebookKind?
    var order: [UUID]?
    var pages: [Page]?
    var deltas: [PageDelta]?

    struct ApplyError: Error {}

    func apply(to nb: inout Notebook) throws {
        nb.modified = modified
        if let title { nb.title = title }
        if let kind { nb.kind = kind }
        if let order {
            var byID: [UUID: Page] = [:]
            for p in nb.pages { byID[p.id] = p }
            for p in pages ?? [] { byID[p.id] = p }
            nb.pages = try order.map { id in
                guard let p = byID[id] else { throw ApplyError() }
                return p
            }
        } else if let pages {
            for p in pages {
                guard let i = nb.pages.firstIndex(where: { $0.id == p.id }) else { throw ApplyError() }
                nb.pages[i] = p
            }
        }
        if let deltas, !deltas.isEmpty {
            var index: [UUID: Int] = [:]
            for (i, p) in nb.pages.enumerated() { index[p.id] = i }
            for d in deltas {
                guard let i = index[d.page] else { throw ApplyError() }
                d.apply(&nb.pages[i])
            }
        }
    }

    /// Kết quả so trạng thái đã lưu với sổ hiện tại.
    enum Diff {
        case same
        case record(JournalRecord)
        /// Thay đổi không diễn tả được bằng bản ghi (id/ngày tạo sổ, camera cũ trong base, id trang trùng) → ghi đầy đủ.
        case needsFullWrite
    }

    static func diff(from old: Notebook, to new: Notebook) -> Diff {
        guard old.id == new.id, old.created == new.created, old.boardCamera == new.boardCamera else { return .needsFullWrite }
        var oldByID: [UUID: Page] = [:]
        oldByID.reserveCapacity(old.pages.count)
        for p in old.pages { oldByID[p.id] = p }
        guard oldByID.count == old.pages.count, Set(new.pages.lazy.map(\.id)).count == new.pages.count else {
            return .needsFullWrite
        }
        var r = JournalRecord(modified: new.modified)
        if old.title != new.title { r.title = new.title }
        if old.kind != new.kind { r.kind = new.kind }
        if !old.pages.lazy.map(\.id).elementsEqual(new.pages.lazy.map(\.id)) { r.order = new.pages.map(\.id) }
        var full: [Page] = [], deltas: [PageDelta] = []
        for p in new.pages {
            guard let o = oldByID[p.id] else { full.append(p); continue }
            switch PageDelta.make(old: o, new: p) {
            case .same: break
            case .delta(let d): deltas.append(d)
            case .fullPage: full.append(p)
            }
        }
        if !full.isEmpty { r.pages = full }
        if !deltas.isEmpty { r.deltas = deltas }
        if old.modified == new.modified, r.title == nil, r.kind == nil, r.order == nil, r.pages == nil, r.deltas == nil {
            return .same
        }
        return .record(r)
    }
}

/// Thuộc tính trang trong bản ghi (giống `PageMeta`, có Codable).
struct PageMetaRecord: Codable, Equatable {
    var background: PageBackground
    var paperColor: RGBA
    var size: CGSize
}

/// Delta của một trang: chỉ lưu id phần bị xoá, phần thêm kèm chỉ số trong trang mới.
struct PageDelta: Codable {
    struct IndexedStroke: Codable {
        var i: Int
        var s: Stroke
    }
    struct IndexedElement: Codable {
        var i: Int
        var e: PageElement
    }

    var page: UUID
    var removedStrokes: [UUID]?
    var removedElements: [UUID]?
    var strokes: [IndexedStroke]?
    var elements: [IndexedElement]?
    var meta: PageMetaRecord?

    enum Result { case same, delta(PageDelta), fullPage }

    /// So nghiêm ngặt cho việc lưu: id, loại, màu, độ dày, kiểu bút VÀ toàn bộ điểm
    /// (`PageDiff.sameContent` chỉ so số điểm — đủ cho undo, không đủ cho đĩa).
    static func sameStroke(_ a: Stroke, _ b: Stroke) -> Bool {
        a.id == b.id && a.kind == b.kind && a.color == b.color && a.width == b.width && a.style == b.style
            && a.points == b.points
    }

    /// O(n). `.fullPage` khi phần chung đổi thứ tự tương đối (vi phạm bất biến của `PageDiff`) hoặc có id trùng.
    static func make(old: Page, new: Page) -> Result {
        var d = PageDelta(page: new.id)
        // Nét
        do {
            var oldIndex: [UUID: Int] = [:]
            oldIndex.reserveCapacity(old.strokes.count)
            for (i, s) in old.strokes.enumerated() { oldIndex[s.id] = i }
            guard oldIndex.count == old.strokes.count else { return .fullPage }
            var matched = [Bool](repeating: false, count: old.strokes.count)
            var seen = Set<UUID>()
            seen.reserveCapacity(new.strokes.count)
            var last = -1
            var added: [IndexedStroke] = []
            for (j, s) in new.strokes.enumerated() {
                guard seen.insert(s.id).inserted else { return .fullPage }
                if let i = oldIndex[s.id], sameStroke(old.strokes[i], s) {
                    guard i > last else { return .fullPage }
                    last = i
                    matched[i] = true
                } else {
                    added.append(IndexedStroke(i: j, s: s))
                }
            }
            let removed = old.strokes.indices.filter { !matched[$0] }.map { old.strokes[$0].id }
            if !removed.isEmpty { d.removedStrokes = removed }
            if !added.isEmpty { d.strokes = added }
        }
        // Phần tử
        do {
            var oldIndex: [UUID: Int] = [:]
            for (i, e) in old.elements.enumerated() { oldIndex[e.id] = i }
            guard oldIndex.count == old.elements.count else { return .fullPage }
            var matched = [Bool](repeating: false, count: old.elements.count)
            var seen = Set<UUID>()
            var last = -1
            var added: [IndexedElement] = []
            for (j, e) in new.elements.enumerated() {
                guard seen.insert(e.id).inserted else { return .fullPage }
                if let i = oldIndex[e.id], old.elements[i] == e {
                    guard i > last else { return .fullPage }
                    last = i
                    matched[i] = true
                } else {
                    added.append(IndexedElement(i: j, e: e))
                }
            }
            let removed = old.elements.indices.filter { !matched[$0] }.map { old.elements[$0].id }
            if !removed.isEmpty { d.removedElements = removed }
            if !added.isEmpty { d.elements = added }
        }
        if PageMeta(old) != PageMeta(new) {
            d.meta = PageMetaRecord(background: new.background, paperColor: new.paperColor, size: new.size)
        }
        if d.removedStrokes == nil, d.removedElements == nil, d.strokes == nil, d.elements == nil, d.meta == nil {
            return .same
        }
        return .delta(d)
    }

    func apply(_ page: inout Page) {
        PageDiff.transform(&page, remove: removedStrokes ?? [], insert: (strokes ?? []).map { ($0.i, $0.s) },
                           removeEl: removedElements ?? [], insertEl: (elements ?? []).map { ($0.i, $0.e) })
        if let meta {
            page.background = meta.background
            page.paperColor = meta.paperColor
            page.size = meta.size
        }
    }
}

// MARK: - Persisted state

/// Trạng thái đã nằm trên đĩa (base + journal) của một thư mục sổ.
struct PersistedNotebook: Sendable {
    /// Sổ sau replay (bản sao chép-khi-ghi, rẻ).
    var notebook: Notebook
    /// `journalBase` của base; nil = base cũ chưa có khoá này (lần lưu sau phải ghi đầy đủ).
    var baseID: UUID?
    var baseSize: Int
    /// Dấu của `notebook.json` (cỡ + ngày sửa) lúc đọc/ghi — để phát hiện base bị ghi lại sau lưng writer.
    var baseModified: Date?
    /// Độ dài phần hợp lệ của journal.bin (gồm header); 0 = chưa có journal dùng được.
    var journalLength: Int
}

/// Kết quả một lần lưu qua `NotebookJournalWriter` (số byte phần sổ: bản ghi nối hoặc cả notebook.json).
enum JournalSaveResult: Equatable {
    case unchanged
    case appended(bytes: Int)
    case compacted(bytes: Int)
}

// MARK: - Writer

/// Writer của một thư mục sổ: giữ trạng thái đã lưu gần nhất (base + journal), offset journal và cỡ base.
/// CHỈ dùng trên hàng đợi I/O nối tiếp của sổ (`NotebookEditor.ioQueue`) → lưu async/sync luôn đúng thứ tự.
final class NotebookJournalWriter: @unchecked Sendable {
    let folder: URL
    private(set) var state: PersistedNotebook?
    var minCompactBytes = NotebookJournal.minCompactBytes
    var compactFraction = NotebookJournal.compactFraction

    /// `persisted` = trạng thái lúc mở sổ; nil → lần lưu đầu ghi đầy đủ.
    init(folder: URL, persisted: PersistedNotebook?) {
        self.folder = folder
        self.state = persisted
    }

    func threshold(baseSize: Int) -> Int { max(minCompactBytes, Int(Double(baseSize) * compactFraction)) }

    /// Lưu `nb`: nối một bản ghi nếu được, ngược lại ghi đầy đủ (nén). Sau đó ghi `meta.json` + `thumb.png` như cũ.
    /// Lỗi ở bước ghi sổ → trạng thái không tiến (lần sau diff lại từ trạng thái tốt cuối cùng).
    func save(_ nb: Notebook, thumbnail: Data?) throws -> JournalSaveResult {
        let result = try saveNotebook(nb)
        try NotebookIO.writeMeta(nb, to: folder)
        if let thumbnail {
            try thumbnail.write(to: folder.appendingPathComponent("thumb.png"), options: .atomic)
        }
        return result
    }

    private func saveNotebook(_ nb: Notebook) throws -> JournalSaveResult {
        guard let s = state, let baseID = s.baseID, onDiskMatches(s, baseID: baseID) else { return try compact(nb) }
        let rec: JournalRecord
        switch JournalRecord.diff(from: s.notebook, to: nb) {
        case .same: return .unchanged
        case .needsFullWrite: return try compact(nb)
        case .record(let r): rec = r
        }
        var bytes = s.journalLength == 0 ? NotebookJournal.header(base: baseID) : Data()
        bytes.append(NotebookJournal.frame(try JSONEncoder().encode(rec)))
        guard s.journalLength + bytes.count <= threshold(baseSize: s.baseSize) else { return try compact(nb) }
        try append(bytes, at: s.journalLength)
        // Bản ghi đã xuống đĩa: tiến trạng thái ngay (kể cả khi ghi meta/thumb sau đó lỗi), nếu không lần sau sẽ áp lại.
        state?.notebook = nb
        state?.journalLength = s.journalLength + bytes.count
        return .appended(bytes: bytes.count)
    }

    /// Ghi đầy đủ (base mới + xoá journal).
    private func compact(_ nb: Notebook) throws -> JournalSaveResult {
        state = nil
        let p = try NotebookIO.writeBase(nb, to: folder)
        state = p
        return .compacted(bytes: p.baseSize)
    }

    /// Base vẫn là bản writer biết (cỡ + ngày sửa), và journal (nếu đã có) còn đúng header + đủ dài.
    private func onDiskMatches(_ s: PersistedNotebook, baseID: UUID) -> Bool {
        let fm = FileManager.default
        guard let a = try? fm.attributesOfItem(atPath: folder.appendingPathComponent("notebook.json").path),
              (a[.size] as? NSNumber)?.intValue == s.baseSize,
              let m = a[.modificationDate] as? Date, m == s.baseModified else { return false }
        guard s.journalLength > 0 else { return true }
        guard let h = try? FileHandle(forReadingFrom: NotebookJournal.url(in: folder)) else { return false }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), end >= UInt64(s.journalLength) else { return false }
        try? h.seek(toOffset: 0)
        guard let head = try? h.read(upToCount: NotebookJournal.headerSize) else { return false }
        return head == NotebookJournal.header(base: baseID)
    }

    /// Nối `bytes` tại `offset` (cắt phần thừa sau offset tốt cuối cùng — rác của lần ghi đứt trước), rồi fsync.
    private func append(_ bytes: Data, at offset: Int) throws {
        let url = NotebookJournal.url(in: folder)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        let end = try h.seekToEnd()
        if end != UInt64(offset) {
            try h.truncate(atOffset: UInt64(offset))
            try h.seek(toOffset: UInt64(offset))
        }
        try h.write(contentsOf: bytes)
        try h.synchronize()
    }
}
