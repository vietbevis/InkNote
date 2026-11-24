import AppKit
import Combine
import UniformTypeIdentifiers

enum CanvasCommand {
    case scrollToPage(Int)
    case zoomIn, zoomOut, fitWidth, actualSize
}

final class WeakCanvas {
    weak var view: PageCanvasView?
    init(_ v: PageCanvasView) { view = v }
}

/// Trạng thái + mọi thao tác chỉnh sửa của một sổ tay đang mở.
/// Mọi thay đổi đi qua `mutatePage` / `mutatePages` để có undo/redo và tự lưu.
@MainActor
final class NotebookEditor: ObservableObject {
    // Dữ liệu
    @Published var notebook: Notebook

    // Công cụ
    @Published var tool: Tool = .pen {
        didSet { if oldValue != tool { toolDidChange(from: oldValue) } }
    }
    @Published var penColor: RGBA = .ink
    @Published var penWidth: CGFloat = 2.0
    @Published var highlighterColor: RGBA = RGBA.highlighterPalette[0]
    @Published var highlighterWidth: CGFloat = 14
    @Published var straightHighlighter = true
    @Published var eraserMode: EraserMode = .stroke
    @Published var eraserSize: CGFloat = 14
    @Published var textSize: CGFloat = 16
    @Published var usePressure = true

    // Hiển thị
    @Published var currentPageIndex = 0
    @Published var zoom: CGFloat = 1
    @Published var selection: InkSelection? = nil {
        didSet {
            guard oldValue != selection else { return }
            if let o = oldValue { refresh(o.pageID) }
            if let n = selection { refresh(n.pageID) }
        }
    }
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var errorMessage: String? = nil

    let id: UUID
    let folder: URL
    let assets: AssetStore
    let commands = PassthroughSubject<CanvasCommand, Never>()
    /// Tăng mỗi khi danh sách trang thay đổi (thêm/xoá/sắp xếp) — canvas dựa vào đây để dàn lại.
    private(set) var structureVersion = 0

    private enum UndoEntry {
        case page(Page)
        case pages([Page])
    }
    private var undoStack: [UndoEntry] = []
    private var redoStack: [UndoEntry] = []
    private var canvases: [UUID: WeakCanvas] = [:]
    private var revisions: [UUID: Int] = [:]
    private var thumbCache: [UUID: (rev: Int, image: NSImage)] = [:]
    private var gesture: (pageID: UUID, snapshot: Page, changed: Bool)?
    private var saveTask: Task<Void, Never>?
    private let ioQueue = DispatchQueue(label: "inknote.save", qos: .utility)

    init(id: UUID, library: LibraryStore) throws {
        self.id = id
        self.folder = library.folder(for: id)
        var nb = try library.load(id)
        if nb.pages.isEmpty {
            nb.pages = [Page(size: PageSizePreset.a4Portrait.size, background: .paper(.lined))]
        }
        self.notebook = nb
        self.assets = AssetStore(notebookFolder: library.folder(for: id))
    }

    // MARK: - Lookup

    func pageIndex(_ id: UUID) -> Int? { notebook.pages.firstIndex { $0.id == id } }
    func page(_ id: UUID) -> Page? { pageIndex(id).map { notebook.pages[$0] } }
    var currentPage: Page? {
        notebook.pages.indices.contains(currentPageIndex) ? notebook.pages[currentPageIndex] : notebook.pages.first
    }

    // MARK: - Canvas registry

    func register(_ v: PageCanvasView) { canvases[v.pageID] = WeakCanvas(v) }
    func refresh(_ pageID: UUID) { canvases[pageID]?.view?.needsDisplay = true }
    func refreshAll() { for c in canvases.values { c.view?.needsDisplay = true } }

    func setCurrentPage(_ pageID: UUID) {
        if let i = pageIndex(pageID), i != currentPageIndex { currentPageIndex = i }
    }

    func endAllTextEditing() {
        for c in canvases.values { c.view?.commitTextEditing() }
    }

    private func toolDidChange(from old: Tool) {
        endAllTextEditing()
        if old == .lasso { selection = nil }
        for c in canvases.values { c.view?.toolChanged() }
    }

    // MARK: - Mutation core + undo

    private func pushUndo(_ e: UndoEntry) {
        undoStack.append(e)
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    private func updateUndoFlags() {
        if canUndo != !undoStack.isEmpty { canUndo = !undoStack.isEmpty }
        if canRedo != !redoStack.isEmpty { canRedo = !redoStack.isEmpty }
    }

    private func pageDidChange(_ id: UUID) {
        revisions[id, default: 0] += 1
        refresh(id)
        scheduleSave()
    }

    private func structureDidChange() {
        structureVersion += 1
        for p in notebook.pages { revisions[p.id, default: 0] += 1 }
        currentPageIndex = max(0, min(currentPageIndex, notebook.pages.count - 1))
        refreshAll()
        scheduleSave()
    }

    func mutatePage(_ id: UUID, _ body: (inout Page) -> Void) {
        guard let i = pageIndex(id) else { return }
        let old = notebook.pages[i]
        body(&notebook.pages[i])
        pushUndo(.page(old))
        pageDidChange(id)
    }

    func mutatePages(_ body: (inout [Page]) -> Void) {
        let old = notebook.pages
        var pages = notebook.pages
        body(&pages)
        guard !pages.isEmpty else { return }
        selection = nil
        notebook.pages = pages
        pushUndo(.pages(old))
        structureDidChange()
    }

    func undo() {
        endAllTextEditing()
        guard let e = undoStack.popLast() else { return }
        redoStack.append(apply(e))
        updateUndoFlags()
    }

    func redo() {
        endAllTextEditing()
        guard let e = redoStack.popLast() else { return }
        undoStack.append(apply(e))
        updateUndoFlags()
    }

    private func apply(_ e: UndoEntry) -> UndoEntry {
        selection = nil
        switch e {
        case .page(let p):
            guard let i = pageIndex(p.id) else { return e }
            let cur = notebook.pages[i]
            notebook.pages[i] = p
            pageDidChange(p.id)
            return .page(cur)
        case .pages(let ps):
            let cur = notebook.pages
            notebook.pages = ps
            structureDidChange()
            return .pages(cur)
        }
    }

    /// Thao tác liên tục (tẩy) — chỉ ghi một bước undo khi kết thúc.
    func beginGesture(on pageID: UUID) {
        guard let p = page(pageID) else { return }
        gesture = (pageID, p, false)
    }

    func endGesture() {
        guard let g = gesture else { return }
        gesture = nil
        if g.changed {
            pushUndo(.page(g.snapshot))
            pageDidChange(g.pageID)
        }
    }

    // MARK: - Ink

    func addStroke(_ s: Stroke, to pageID: UUID) {
        mutatePage(pageID) { $0.strokes.append(s) }
    }

    /// Trả về vùng cần vẽ lại (nil nếu không có gì bị tẩy).
    func erase(on pageID: UUID, samples: [CGPoint], radius: CGFloat) -> CGRect? {
        guard let i = pageIndex(pageID), !samples.isEmpty else { return nil }
        var hit = CGRect.null
        for s in samples { hit = hit.union(CGRect(x: s.x - radius, y: s.y - radius, width: radius * 2, height: radius * 2)) }

        let strokes = notebook.pages[i].strokes
        var result: [Stroke] = []
        result.reserveCapacity(strokes.count)
        var dirty = CGRect.null
        for s in strokes {
            guard s.bounds.intersects(hit) else { result.append(s); continue }
            let r = radius + s.width / 2
            switch eraserMode {
            case .stroke:
                if StrokeOps.hits(s, samples: samples, radius: r) {
                    dirty = dirty.union(s.bounds)
                } else {
                    result.append(s)
                }
            case .partial:
                if let pieces = StrokeOps.erase(s, samples: samples, radius: r) {
                    dirty = dirty.union(s.bounds)
                    result.append(contentsOf: pieces)
                } else {
                    result.append(s)
                }
            }
        }
        guard !dirty.isNull else { return nil }
        notebook.pages[i].strokes = result
        if gesture?.pageID == pageID { gesture?.changed = true }
        return dirty
    }

    // MARK: - Selection

    func select(on pageID: UUID, strokes: Set<UUID>, elements: Set<UUID>) {
        if strokes.isEmpty && elements.isEmpty {
            selection = nil
        } else {
            selection = InkSelection(pageID: pageID, strokeIDs: strokes, elementIDs: elements)
        }
    }

    func clearSelection() { if selection != nil { selection = nil } }

    func selectionBounds() -> CGRect? {
        guard let sel = selection, let p = page(sel.pageID) else { return nil }
        var r = CGRect.null
        for s in p.strokes where sel.strokeIDs.contains(s.id) { r = r.union(s.bounds) }
        for e in p.elements where sel.elementIDs.contains(e.id) { r = r.union(e.frame) }
        return r.isNull ? nil : r
    }

    func deleteSelection() {
        guard let sel = selection else { return }
        mutatePage(sel.pageID) { p in
            p.strokes.removeAll { sel.strokeIDs.contains($0.id) }
            p.elements.removeAll { sel.elementIDs.contains($0.id) }
        }
        selection = nil
    }

    func translateSelection(by d: CGSize) {
        guard let sel = selection else { return }
        var newIDs = Set<UUID>()
        mutatePage(sel.pageID) { p in
            for k in p.strokes.indices where sel.strokeIDs.contains(p.strokes[k].id) {
                let t = p.strokes[k].translated(by: d)
                p.strokes[k] = t
                newIDs.insert(t.id)
            }
            for k in p.elements.indices where sel.elementIDs.contains(p.elements[k].id) {
                p.elements[k].frame = p.elements[k].frame.offsetBy(dx: d.width, dy: d.height)
            }
        }
        selection = InkSelection(pageID: sel.pageID, strokeIDs: newIDs, elementIDs: sel.elementIDs)
    }

    func recolorSelection(_ c: RGBA) {
        guard let sel = selection else { return }
        mutatePage(sel.pageID) { p in
            for k in p.strokes.indices where sel.strokeIDs.contains(p.strokes[k].id) {
                p.strokes[k].color = c
            }
            for k in p.elements.indices where sel.elementIDs.contains(p.elements[k].id) {
                if case .text(var tc) = p.elements[k].content {
                    tc.color = c
                    p.elements[k].content = .text(tc)
                }
            }
        }
    }

    func duplicateSelection() {
        guard let sel = selection, let p = page(sel.pageID) else { return }
        let d = CGSize(width: 16, height: 16)
        let newStrokes = p.strokes.filter { sel.strokeIDs.contains($0.id) }.map { $0.translated(by: d) }
        let newEls: [PageElement] = p.elements.filter { sel.elementIDs.contains($0.id) }.map { el in
            var e = el
            e.id = UUID()
            e.frame = e.frame.offsetBy(dx: d.width, dy: d.height)
            return e
        }
        guard !newStrokes.isEmpty || !newEls.isEmpty else { return }
        mutatePage(sel.pageID) { page in
            page.strokes.append(contentsOf: newStrokes)
            page.elements.append(contentsOf: newEls)
        }
        selection = InkSelection(pageID: sel.pageID,
                                 strokeIDs: Set(newStrokes.map(\.id)),
                                 elementIDs: Set(newEls.map(\.id)))
    }

    func setElementFrame(_ elementID: UUID, on pageID: UUID, frame: CGRect) {
        mutatePage(pageID) { p in
            if let k = p.elements.firstIndex(where: { $0.id == elementID }) { p.elements[k].frame = frame }
        }
    }

    // MARK: - Text

    func commitText(on pageID: UUID, id elementID: UUID, content: TextContent, frame: CGRect) {
        guard let p = page(pageID) else { return }
        let existing = p.elements.first { $0.id == elementID }
        let isEmpty = content.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isEmpty {
            if existing != nil {
                mutatePage(pageID) { page in page.elements.removeAll { $0.id == elementID } }
            }
            return
        }
        if let existing, case .text(let old) = existing.content, old == content, existing.frame == frame { return }
        mutatePage(pageID) { page in
            let el = PageElement(id: elementID, frame: frame, content: .text(content))
            if let k = page.elements.firstIndex(where: { $0.id == elementID }) {
                page.elements[k] = el
            } else {
                page.elements.append(el)
            }
        }
    }

    // MARK: - Pages

    private func template(basedOn page: Page?) -> Page {
        if let page, case .paper(let style) = page.background {
            return Page(size: page.size, background: .paper(style), paperColor: page.paperColor)
        }
        return Page(size: PageSizePreset.a4Portrait.size, background: .paper(.lined))
    }

    func addPage(after index: Int? = nil, style: PaperStyle? = nil) {
        let idx = index ?? currentPageIndex
        var p = template(basedOn: notebook.pages.indices.contains(idx) ? notebook.pages[idx] : nil)
        if let style { p.background = .paper(style) }
        let insertAt = min(idx + 1, notebook.pages.count)
        mutatePages { $0.insert(p, at: insertAt) }
        goToPage(insertAt)
    }

    func duplicatePage(at idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        var p = notebook.pages[idx]
        p.id = UUID()
        mutatePages { $0.insert(p, at: idx + 1) }
        goToPage(idx + 1)
    }

    func deletePage(at idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        guard notebook.pages.count > 1 else {
            errorMessage = "Sổ tay cần ít nhất một trang."
            return
        }
        mutatePages { $0.remove(at: idx) }
    }

    func movePage(from idx: Int, by delta: Int) {
        let target = idx + delta
        guard notebook.pages.indices.contains(idx), notebook.pages.indices.contains(target) else { return }
        mutatePages { $0.swapAt(idx, target) }
        goToPage(target)
    }

    func setPaper(_ style: PaperStyle, at idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        mutatePage(notebook.pages[idx].id) { $0.background = .paper(style) }
    }

    func goToPage(_ idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        endAllTextEditing()
        currentPageIndex = idx
        Task { @MainActor [weak self] in self?.commands.send(.scrollToPage(idx)) }
    }

    // MARK: - Import / insert

    func insertDocuments(_ urls: [URL], after idx: Int) {
        var newPages: [Page] = []
        var failures: [String] = []
        for url in urls {
            do {
                newPages += try DocumentImporter.makePages(from: url, assets: assets)
            } catch {
                failures.append("• \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { errorMessage = "Không nhập được:\n" + failures.joined(separator: "\n") }
        guard !newPages.isEmpty else { return }
        let at = min(idx + 1, notebook.pages.count)
        mutatePages { $0.insert(contentsOf: newPages, at: at) }
        goToPage(at)
    }

    func importDocumentsWithPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = DocumentImporter.allowedTypes
        panel.message = "Chọn PDF, Word, RTF, TXT/MD hoặc ảnh để chèn thành trang mới"
        guard panel.runModal() == .OK else { return }
        insertDocuments(panel.urls, after: currentPageIndex)
    }

    func insertImagesWithPanel() {
        guard let pid = currentPage?.id else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { addImageElement(from: url, to: pid, at: nil) }
    }

    func addImageElement(from url: URL, to pageID: UUID, at point: CGPoint?) {
        guard let img = NSImage(contentsOf: url), let name = try? assets.importFile(url) else {
            errorMessage = "Không đọc được ảnh \(url.lastPathComponent)."
            return
        }
        addImageElement(named: name, size: img.size, to: pageID, at: point)
    }

    @discardableResult
    func addImage(_ img: NSImage, to pageID: UUID, at point: CGPoint?) -> Bool {
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              let name = try? assets.add(data: png, ext: "png")
        else {
            errorMessage = "Không đọc được ảnh."
            return false
        }
        addImageElement(named: name, size: img.size, to: pageID, at: point)
        return true
    }

    func addImageElement(named name: String, size: CGSize, to pageID: UUID, at point: CGPoint?) {
        guard let p = page(pageID) else { return }
        let maxW = p.size.width * 0.6, maxH = p.size.height * 0.5
        let s = min(1, maxW / max(size.width, 1), maxH / max(size.height, 1))
        let sz = CGSize(width: size.width * s, height: size.height * s)
        let c = point ?? CGPoint(x: p.size.width / 2, y: p.size.height / 2)
        var f = CGRect(x: c.x - sz.width / 2, y: c.y - sz.height / 2, width: sz.width, height: sz.height)
        f.origin.x = min(max(0, f.origin.x), max(0, p.size.width - f.width))
        f.origin.y = min(max(0, f.origin.y), max(0, p.size.height - f.height))
        let el = PageElement(frame: f, content: .image(asset: name))
        mutatePage(pageID) { $0.elements.append(el) }
        tool = .lasso
        selection = InkSelection(pageID: pageID, strokeIDs: [], elementIDs: [el.id])
    }

    func handleDrop(_ urls: [URL], on pageID: UUID, at point: CGPoint?) {
        var docs: [URL] = []
        for url in urls {
            if let t = UTType(filenameExtension: url.pathExtension.lowercased()), t.conforms(to: .image) {
                addImageElement(from: url, to: pageID, at: point)
            } else {
                docs.append(url)
            }
        }
        if !docs.isEmpty, let idx = pageIndex(pageID) { insertDocuments(docs, after: idx) }
    }

    /// Dán từ clipboard: file → như kéo thả, ảnh → phần tử ảnh, chữ → khung chữ.
    @discardableResult
    func pasteFromClipboard(onto pageID: UUID?) -> Bool {
        guard let pid = pageID ?? currentPage?.id, let p = page(pid) else { return false }
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            handleDrop(urls, on: pid, at: nil)
            return true
        }
        if let img = NSImage(pasteboard: pb) { return addImage(img, to: pid, at: nil) }
        if let s = pb.string(forType: .string), !s.isEmpty {
            let tc = TextContent(string: s, fontSize: textSize, color: penColor)
            let w = p.size.width - 120
            let frame = CGRect(x: 60, y: 80, width: w, height: TextMetrics.height(tc, width: w))
            let el = PageElement(frame: frame, content: .text(tc))
            mutatePage(pid) { $0.elements.append(el) }
            tool = .lasso
            selection = InkSelection(pageID: pid, strokeIDs: [], elementIDs: [el.id])
            return true
        }
        return false
    }

    // MARK: - Export

    func exportPDFWithPanel() {
        endAllTextEditing()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = notebook.title + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PageRenderer.exportPDF(pages: notebook.pages, assets: assets, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            errorMessage = "Xuất PDF thất bại: \(error.localizedDescription)"
        }
    }

    func exportCurrentPagePNG() {
        endAllTextEditing()
        guard let page = currentPage else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(notebook.title) - trang \(currentPageIndex + 1).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let cg = PageRenderer.renderImage(page, assets: assets, scale: 3),
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        else {
            errorMessage = "Không render được trang."
            return
        }
        do { try data.write(to: url) } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Thumbnails

    func thumbnail(for page: Page, width: CGFloat = 128) -> NSImage {
        let rev = revisions[page.id] ?? 0
        if let c = thumbCache[page.id], c.rev == rev { return c.image }
        let size = NSSize(width: width, height: width * page.size.height / max(page.size.width, 1))
        let img: NSImage
        if let cg = PageRenderer.renderImage(page, assets: assets, scale: width * 2 / max(page.size.width, 1)) {
            img = NSImage(cgImage: cg, size: size)
        } else {
            img = NSImage(size: size)
        }
        thumbCache[page.id] = (rev, img)
        return img
    }

    // MARK: - Saving

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow(sync: Bool = false) {
        saveTask?.cancel()
        saveTask = nil
        notebook.modified = Date()
        let nb = notebook
        let dir = folder
        let thumb = PageRenderer.pngData(page: nb.pages.first, assets: assets, width: 320)
        let work = {
            do {
                try NotebookIO.write(nb, to: dir, thumbnail: thumb)
            } catch {
                NSLog("InkNote: save failed: \(error)")
            }
        }
        if sync { ioQueue.sync(execute: work) } else { ioQueue.async(execute: work) }
    }
}
