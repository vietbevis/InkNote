import AppKit
import Foundation

/// Máy trạng thái công cụ dùng chung cho trang sổ tay (`PageCanvasView`) và bảng trắng (`WhiteboardView`).
/// View đổi toạ độ sự kiện sang toạ độ trang/thế giới rồi gọi `down` / `dragged` / `up`; mọi chỉnh sửa
/// đi qua `NotebookEditor`. Giá trị trả về là vùng (toạ độ trang/thế giới) cần vẽ lại lớp phủ:
/// nil = không cần, `.infinite` = vẽ lại toàn bộ. Công cụ "Cuộn" (hand) do view tự xử lý.
@MainActor
public final class CanvasInteraction {
    public enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    public enum Phase: Equatable {
        case idle
        case ink
        /// Kéo tạo hình (đường/mũi tên/chữ nhật/elip/tam giác) từ `start`.
        case shape(start: CGPoint)
        case erase
        case lasso
        case move(start: CGPoint)
        case resize(elementID: UUID, start: CGPoint, original: CGRect, text: TextContent?)
        /// Kéo góc để phóng cả vùng chọn; `original` = khung chưa lề của vùng chọn, `anchor` = góc đối diện.
        /// `start` = điểm bấm lúc nắm tay nắm (hệ số đo từ đây nên nắm mà không kéo luôn cho 1);
        /// `minFactor` = hệ số nhỏ nhất giữ chữ ≥ 4 pt và hộp chữ ≥ 24 pt rộng.
        case scale(corner: Corner, anchor: CGPoint, original: CGRect, start: CGPoint, minFactor: CGFloat)
    }

    public weak var editor: NotebookEditor?
    public var pageID: UUID
    /// Số point của view trên một point trang/thế giới (magnification hoặc camera.zoom).
    public var viewScale: CGFloat = 1 {
        didSet { if !(viewScale.isFinite && viewScale > 0) { viewScale = 1 } }
    }
    /// View mở ô soạn chữ cho phần tử có sẵn (hoặc nil = khung mới) tại điểm trang/thế giới.
    public var onBeginTextEditing: ((PageElement?, CGPoint) -> Void)?

    public private(set) var phase: Phase = .idle
    public private(set) var live: LiveStrokeBuilder?
    public private(set) var liveColor: RGBA = .ink
    /// Kiểu bút của nét đang vẽ (lấy từ `editor.penStyle` lúc chạm bút; bút dạ quang luôn `.ballpoint`).
    public var liveStyle: PenStyle { live?.style ?? .ballpoint }
    public private(set) var lassoPath: [CGPoint] = []
    public private(set) var moveOffset: CGSize = .zero
    public private(set) var resizeOverride: (id: UUID, frame: CGRect)?
    /// Phép phóng đang kéo; chỉ khác nil trong `.scale`.
    public private(set) var selectionScale: SelectionScale?
    /// Tâm vòng tròn tẩy (nil = không hiển thị).
    public private(set) var hoverPoint: CGPoint?

    private var lastErasePoint: CGPoint?
    /// Phần tử trên cùng dưới điểm bấm lasso; được chọn khi thao tác chỉ là nhấp (không kéo).
    private var lassoClickTarget: UUID?
    /// Ngưỡng (point màn hình) để coi lasso là nhấp: mọi điểm nằm trong bán kính này quanh điểm bấm.
    public static let clickSlop: CGFloat = 3
    /// Lưới mẫu (n×n) trên khung phần tử; chọn khi ≥ 50% mẫu nằm trong vòng lasso.
    private static let elementSamples = 5

    /// View đặt từ sự kiện (⇧ đang giữ) trước mỗi `dragged` / `up`; `.shape` dùng để ép vuông/tròn/góc 45°.
    public var shiftHeld = false
    /// Giữ yên bao lâu thì nét bút tự nắn thành hình.
    public static let holdDelay: TimeInterval = 0.5
    /// Tăng mỗi khi bút chạm xuống hoặc dời quá 3 pt màn hình khỏi điểm neo; hẹn giờ cũ thành vô hiệu.
    public private(set) var holdToken = 0
    private var holdAnchor: CGPoint?
    private var snapped = false
    /// Đồng hồ cấp mốc thời gian cho bộ ổn định nét; test có thể thay bằng đồng hồ giả.
    public var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var stabilizer: StrokeStabilizer?
    /// Mẫu thô mới nhất của nét đang vẽ (chưa lọc); nét kết thúc đúng tại điểm này.
    private var lastRaw: CGPoint?

    public init(editor: NotebookEditor, pageID: UUID) {
        self.editor = editor
        self.pageID = pageID
    }

    public var isBusy: Bool { phase != .idle }

    /// Bỏ mọi trạng thái tạm (thu hồi view / đổi trang). Không chốt gì vào sổ.
    public func reset(pageID newID: UUID? = nil) {
        if case .erase = phase { editor?.endGesture() }
        if let newID { pageID = newID }
        phase = .idle
        live = nil
        lassoPath = []
        moveOffset = .zero
        resizeOverride = nil
        selectionScale = nil
        hoverPoint = nil
        lastErasePoint = nil
        holdAnchor = nil
        snapped = false
        stabilizer = nil
        lastRaw = nil
        shiftHeld = false
    }

    // MARK: Events

    @discardableResult
    public func down(at p: CGPoint, pressure: CGFloat, modifiers: NSEvent.ModifierFlags, clickCount: Int,
                     tool explicitTool: Tool? = nil) -> CGRect? {
        guard let editor, phase == .idle || isRecoverable else { return nil }
        if phase != .idle { reset() }
        switch explicitTool ?? editor.tool {
        case .pen, .highlighter:
            let kind: StrokeKind = (explicitTool ?? editor.tool) == .highlighter ? .highlighter : .pen
            editor.clearSelection()
            liveColor = kind == .pen ? editor.penColor : editor.highlighterColor
            let b = LiveStrokeBuilder(kind: kind, width: kind == .pen ? editor.penWidth : editor.highlighterWidth,
                                      style: kind == .pen ? editor.penStyle : .ballpoint)
            live = b
            phase = .ink
            snapped = false
            stabilizer = StrokeStabilizer(level: editor.stabilizerLevel, viewScale: viewScale, start: p, time: clock())
            lastRaw = p
            holdAnchor = p
            holdToken += 1
            return b.append(InkPoint(x: p.x, y: p.y, pressure: pressure))
        case .shape:
            editor.clearSelection()
            liveColor = editor.penColor
            live = nil
            phase = .shape(start: p)
            return nil
        case .eraser:
            editor.clearSelection()
            editor.beginGesture(on: pageID)
            phase = .erase
            lastErasePoint = nil
            return eraseStep(to: p)
        case .lasso:
            return lassoDown(at: p, clickCount: clickCount)
        case .text:
            editor.clearSelection()
            let el = editor.page(pageID)?.elements.last { el in
                if case .text = el.content { return el.visualBounds.contains(p) }
                return false
            }
            onBeginTextEditing?(el, p)
            return nil
        case .hand:
            return nil
        }
    }

    /// Một cử chỉ trước bị bỏ dở (không nhận được mouseUp) — cho phép bắt đầu cử chỉ mới.
    private var isRecoverable: Bool { true }

    @discardableResult
    public func dragged(to p: CGPoint, pressure raw: CGFloat) -> CGRect? {
        switch phase {
        case .shape(let start):
            guard let editor else { return nil }
            let old = live?.bounds ?? .null
            let b = LiveStrokeBuilder(kind: .pen, width: editor.penWidth, style: editor.penStyle)
            let pts = ShapeGeometry.densified(ShapeGeometry.outline(editor.shapeKind, from: start, to: p,
                                                                    constrained: shiftHeld, width: editor.penWidth))
            for q in pts { b.append(q) }
            live = b
            let r = old.union(b.bounds)
            return r.isNull ? nil : r
        case .ink:
            if snapped { return nil }
            if let a = holdAnchor, hypot(p.x - a.x, p.y - a.y) > 3 / viewScale {
                holdAnchor = p
                holdToken += 1
            }
            lastRaw = p
            guard let live, let last = live.points.last else { return nil }
            let q = stabilizer?.filter(p, time: clock()) ?? p
            if hypot(q.x - last.x, q.y - last.y) < 0.35 / viewScale { return nil }
            // Làm mượt lực nhấn theo thời gian để độ dày không giật.
            let pr = last.pressure + (raw - last.pressure) * 0.35
            return live.append(InkPoint(x: q.x, y: q.y, pressure: pr))
        case .erase:
            return eraseStep(to: p)
        case .lasso:
            lassoPath.append(p)
            let n = lassoPath.count
            guard n >= 2 else { return nil }
            let a = lassoPath[n - 2], b = lassoPath[n - 1]
            let pad = 4 / viewScale
            return CGRect(x: min(a.x, b.x) - pad, y: min(a.y, b.y) - pad,
                          width: abs(a.x - b.x) + pad * 2, height: abs(a.y - b.y) + pad * 2)
        case .move(let start):
            moveOffset = CGSize(width: p.x - start.x, height: p.y - start.y)
            return .infinite
        case .resize(let id, let start, let original, let text):
            if let text {
                resizeOverride = (id, text.resizedFrame(original: original, dragFrom: start, to: p))
            } else {
                let w = max(24, original.width + (p.x - start.x))
                resizeOverride = (id, CGRect(origin: original.origin, size: CGSize(width: w, height: w * original.height / max(original.width, 1))))
            }
            return .infinite
        case .scale(let corner, let anchor, let original, let start, let minFactor):
            let c = Self.corner(corner, of: original)
            let dx = c.x - anchor.x, dy = c.y - anchor.y
            let len2 = dx * dx + dy * dy
            guard len2 > 0 else { return nil }
            var denom = (start.x - anchor.x) * dx + (start.y - anchor.y) * dy
            if !(denom > 1e-6) { denom = len2 }
            let raw = ((p.x - anchor.x) * dx + (p.y - anchor.y) * dy) / denom
            selectionScale = SelectionScale(anchor: anchor,
                                            factor: SelectionScale.clampedFactor(raw, bounds: original, minimum: minFactor))
            return .infinite
        case .idle:
            return nil
        }
    }

    @discardableResult
    public func up(at p: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGRect? {
        let state = phase
        phase = .idle
        guard let editor else { return nil }
        switch state {
        case .ink:
            lastRaw = p
            return finishInk(end: p, modifiers: modifiers)
        case .shape(let start):
            return finishShape(from: start, to: p, editor: editor)
        case .erase:
            editor.endGesture()
            lastErasePoint = nil
            return .infinite
        case .lasso:
            finishLasso()
            return .infinite
        case .move:
            let d = moveOffset
            moveOffset = .zero
            if abs(d.width) > 0.01 || abs(d.height) > 0.01 { editor.translateSelection(by: d) }
            return .infinite
        case .resize(let id, _, _, _):
            if let r = resizeOverride { editor.setElementFrame(id, on: pageID, frame: r.frame) }
            resizeOverride = nil
            return .infinite
        case .scale:
            if let s = selectionScale { editor.scaleSelection(s) }
            selectionScale = nil
            return .infinite
        case .idle:
            return nil
        }
    }

    /// Di chuột (không bấm): cập nhật vòng tròn tẩy. Trả về vùng cần vẽ lại.
    @discardableResult
    public func hover(at p: CGPoint?, tool: Tool) -> CGRect? {
        let old = hoverPoint
        hoverPoint = tool == .eraser ? p : nil
        if old == nil && hoverPoint == nil { return nil }
        return hoverRect(old).union(hoverRect(hoverPoint))
    }

    // MARK: Ink

    /// Giữ yên đủ lâu: nhận dạng nét đang vẽ; khớp hình thì thay bằng đường nắn. Trả về vùng cần vẽ lại.
    @discardableResult
    public func holdElapsed(token: Int) -> CGRect? {
        guard phase == .ink, !snapped, token == holdToken, let live, live.kind == .pen else { return nil }
        // Cổng kích thước theo màn hình: nét nhỏ hơn 40 pt trên màn hình là chữ viết, không phải hình.
        let lb = live.bounds
        guard max(lb.width, lb.height) * viewScale >= 40 else { return nil }
        var pts = live.points
        if stabilizer != nil, let raw = lastRaw, let last = pts.last,
           hypot(raw.x - last.x, raw.y - last.y) > 1e-6 {
            pts.append(InkPoint(x: raw.x, y: raw.y, pressure: last.pressure))
        }
        let smoothed = InkMath.smooth(pts, radius: 0.8 / viewScale)
        guard let shape = ShapeRecognizer.recognize(smoothed) else { return nil }
        // Nắn hình giữ kiểu bút của nét đang vẽ (= `editor.penStyle` lúc chạm bút).
        let b = LiveStrokeBuilder(kind: .pen, width: live.width, style: live.style)
        for q in ShapeGeometry.densified(shape.outline) { b.append(q) }
        let dirty = live.bounds.union(b.bounds)
        self.live = b
        snapped = true
        return dirty
    }

    private func finishShape(from start: CGPoint, to p: CGPoint, editor: NotebookEditor) -> CGRect? {
        let old = live?.bounds ?? .null
        live = nil
        guard hypot(p.x - start.x, p.y - start.y) * viewScale >= 2 else { return old.isNull ? nil : old }
        let stroke = ShapeGeometry.stroke(editor.shapeKind, from: start, to: p, constrained: shiftHeld,
                                          color: liveColor, width: editor.penWidth, style: editor.penStyle)
        editor.addStroke(stroke, to: pageID)
        let pad = editor.penWidth * 2 + 2
        return old.union(stroke.bounds.insetBy(dx: -pad, dy: -pad))
    }

    private func finishInk(end: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGRect? {
        let stab = stabilizer
        stabilizer = nil
        lastRaw = nil
        guard let editor, let builder = live, !builder.points.isEmpty else { live = nil; return nil }
        var liveBounds = builder.bounds
        if snapped {
            snapped = false
            live = nil
            let stroke = Stroke(kind: builder.kind, color: liveColor, width: builder.width, points: builder.points,
                                style: builder.style)
            editor.addStroke(stroke, to: pageID)
            let pad = builder.width * 2 + 2
            return liveBounds.union(stroke.bounds.insetBy(dx: -pad, dy: -pad))
        }
        // Bộ ổn định làm nét trễ sau bút: nối nốt tới điểm nhấc bút để nét kết thúc đúng chỗ.
        if let stab, !stab.isOff, let last = builder.points.last, last.x != end.x || last.y != end.y {
            liveBounds = liveBounds.union(builder.append(InkPoint(x: end.x, y: end.y, pressure: last.pressure)))
        }
        let radius = stab.map { StrokeStabilizer.finishRadius(level: $0.level, viewScale: viewScale) } ?? 0.8 / viewScale
        var pts = InkMath.smooth(builder.points, radius: radius)
        if builder.kind == .highlighter, modifiers.contains(.shift) || editor.straightHighlighter {
            if modifiers.contains(.shift), let f = pts.first, let l = pts.last, pts.count > 1 {
                pts = [f, l]
            } else if let straight = StrokeOps.straightenedIfNearlyStraight(pts) {
                pts = straight
            }
        }
        live = nil
        let stroke = Stroke(kind: builder.kind, color: liveColor, width: builder.width, points: pts,
                            style: builder.style)
        editor.addStroke(stroke, to: pageID)
        // Nét sau làm mượt/làm thẳng có thể lệch khỏi nét tạm: vẽ lại hợp của hai vùng.
        let pad = builder.width * 2 + 2
        return liveBounds.union(stroke.bounds.insetBy(dx: -pad, dy: -pad))
    }

    // MARK: Eraser

    private func eraseStep(to p: CGPoint) -> CGRect? {
        guard let editor else { return nil }
        let r = editor.eraserSize / 2
        var samples: [CGPoint] = []
        if let last = lastErasePoint {
            let d = hypot(p.x - last.x, p.y - last.y)
            let n = max(1, Int(ceil(d / max(1, r * 0.5))))
            for k in 1...n {
                let t = CGFloat(k) / CGFloat(n)
                samples.append(CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t))
            }
        } else {
            samples = [p]
        }
        let oldHover = hoverPoint
        lastErasePoint = p
        hoverPoint = p
        var dirty = hoverRect(oldHover).union(hoverRect(p))
        if let erased = editor.erase(on: pageID, samples: samples, radius: r) {
            dirty = dirty.union(erased.insetBy(dx: -2, dy: -2))
        }
        return dirty
    }

    private func hoverRect(_ q: CGPoint?) -> CGRect {
        guard let q, let editor else { return .null }
        let r = editor.eraserSize / 2 + 3 / viewScale
        return CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)
    }

    // MARK: Lasso / move / resize

    /// Đúng một hộp chữ được chọn (giữ tay nắm đổi bề rộng cũ thay vì phóng).
    private func isSingleTextSelection() -> Bool {
        guard let editor, let sel = editor.selection, sel.pageID == pageID,
              sel.strokeIDs.isEmpty, sel.elementIDs.count == 1, let id = sel.elementIDs.first,
              let el = editor.page(pageID)?.elements.first(where: { $0.id == id }) else { return false }
        if case .text = el.content { return true }
        return false
    }

    /// Ô kéo đổi kích thước (góc dưới-phải): chỉ khi chọn đúng một hộp chữ.
    public func resizeHandleRect(for b: CGRect) -> CGRect? {
        guard isSingleTextSelection() else { return nil }
        return Self.cornerHandle(for: b, pointSize: 1 / viewScale)
    }

    /// Bốn ô phóng ở các góc của `b` (khung đã lề); nil nếu không có chọn trên trang này hoặc chỉ chọn một hộp chữ.
    public func scaleHandleRects(for b: CGRect) -> [Corner: CGRect]? {
        guard let sel = editor?.selection, sel.pageID == pageID, !isSingleTextSelection() else { return nil }
        let s = 10 / viewScale
        var out: [Corner: CGRect] = [:]
        for c in Corner.allCases {
            let q = Self.corner(c, of: b)
            out[c] = CGRect(x: q.x - s / 2, y: q.y - s / 2, width: s, height: s)
        }
        return out
    }

    /// Góc phóng đang ở dưới điểm `p` (toạ độ trang/thế giới); nil nếu công cụ khác lasso, không có ô phóng hoặc đang kéo.
    public func scaleCorner(at p: CGPoint) -> Corner? {
        guard phase == .idle, let editor, editor.selection?.pageID == pageID,
              let vb = editor.selectionVisualBounds() else { return nil }
        return hitScaleCorner(at: p, visual: vb)
    }

    /// Góc phóng trúng tại `p`: góc gần nhất trong các ô (đã nới); với vùng chọn nhỏ trên màn hình
    /// (< 30 pt) chỉ tính khi `p` nằm ngoài nội dung `vb`, để bên trong vẫn dùng để dời.
    private func hitScaleCorner(at p: CGPoint, visual vb: CGRect) -> Corner? {
        let b = vb.insetBy(dx: -4, dy: -4)
        guard let rects = scaleHandleRects(for: b) else { return nil }
        if min(b.width, b.height) * viewScale < 30, vb.contains(p) { return nil }
        let slop = 4 / viewScale
        var best: (Corner, CGFloat)?
        for c in Corner.allCases {
            guard rects[c]?.insetBy(dx: -slop, dy: -slop).contains(p) == true else { continue }
            let q = Self.corner(c, of: b)
            let d = hypot(p.x - q.x, p.y - q.y)
            if best == nil || d < best!.1 { best = (c, d) }
        }
        return best?.0
    }

    /// Hệ số nhỏ nhất của lần phóng: cạnh dài ≥ 12 pt, mọi cỡ chữ ≥ 4 pt, mọi hộp chữ rộng ≥ 24 pt.
    private func minScaleFactor(vb: CGRect, selection sel: InkSelection, page: Page) -> CGFloat {
        var m = 12 / max(vb.width, vb.height, 1e-6)
        for el in page.elements where sel.elementIDs.contains(el.id) {
            guard case .text(let tc) = el.content else { continue }
            let smallest = ([tc.fontSize] + (tc.runs ?? []).map { $0.style.fontSize }).min() ?? tc.fontSize
            if smallest > 0 { m = max(m, 4 / smallest) }
            if el.frame.width > 0 { m = max(m, 24 / el.frame.width) }
        }
        return m
    }

    /// Góc đang kéo (chỉ trong `.scale`).
    public var draggedCorner: Corner? {
        if case .scale(let c, _, _, _, _) = phase { return c }
        return nil
    }

    public static func corner(_ c: Corner, of r: CGRect) -> CGPoint {
        switch c {
        case .topLeft: return CGPoint(x: r.minX, y: r.minY)
        case .topRight: return CGPoint(x: r.maxX, y: r.minY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    private static func opposite(_ c: Corner) -> Corner {
        switch c {
        case .topLeft: return .bottomRight
        case .topRight: return .bottomLeft
        case .bottomLeft: return .topRight
        case .bottomRight: return .topLeft
        }
    }

    /// Ô vuông 10 pt màn hình, tâm ở góc dưới-phải của `b`. `pointSize` = một point màn hình theo đơn vị của `b`.
    public nonisolated static func cornerHandle(for b: CGRect, pointSize: CGFloat) -> CGRect {
        let s = 10 * pointSize
        return CGRect(x: b.maxX - s / 2, y: b.maxY - s / 2, width: s, height: s)
    }

    /// Khung vùng chọn để vẽ (đã cộng lề, theo độ dời/đổi kích thước đang kéo); nil nếu không có chọn trên trang này.
    public func selectionDisplayBounds() -> CGRect? {
        guard let editor, let sel = editor.selection, sel.pageID == pageID, var b = editor.selectionVisualBounds() else { return nil }
        if case .move = phase { b = b.offsetBy(dx: moveOffset.width, dy: moveOffset.height) }
        if case .scale = phase, let s = selectionScale, let page = editor.page(pageID) {
            // Đúng khung mà các phần tử sẽ có sau khi thả: nét = hộp thô phóng rồi cộng lề theo bề dày mới,
            // phần tử = visualBounds của bản đã phóng (nên khung không nhảy khi thả chuột).
            var r = CGRect.null
            for st in page.strokes where sel.strokeIDs.contains(st.id) {
                let oldPad = st.width / 2 + 2
                let raw = st.bounds.insetBy(dx: oldPad, dy: oldPad).applying(s.transform)
                let newPad = max(0.5, st.width * s.factor) / 2 + 2
                r = r.union(raw.insetBy(dx: -newPad, dy: -newPad))
            }
            for el in page.elements where sel.elementIDs.contains(el.id) {
                r = r.union(el.scaled(by: s.factor, about: s.anchor).visualBounds)
            }
            if r.isNull { r = b.applying(s.transform) }
            return r.insetBy(dx: -4, dy: -4)
        }
        // Đúng một hộp chữ: viền chọn = khung có lề trong (như viền đứt khi soạn), không nới thêm.
        var single: PageElement?
        if sel.strokeIDs.isEmpty, sel.elementIDs.count == 1, let id = sel.elementIDs.first {
            single = editor.page(pageID)?.elements.first(where: { $0.id == id })
        }
        if let r = resizeOverride {
            b = single.map { PageElement.visualBounds($0.content, frame: r.frame) } ?? r.frame
        }
        if let single, case .text = single.content { return b }
        return b.insetBy(dx: -4, dy: -4)
    }

    private func lassoDown(at p: CGPoint, clickCount: Int) -> CGRect? {
        guard let editor, let page = editor.page(pageID) else { return nil }
        if let sel = editor.selection, sel.pageID == pageID,
           let b = editor.selectionVisualBounds()?.insetBy(dx: -4, dy: -4) {
            if let vb = editor.selectionVisualBounds(), let c = hitScaleCorner(at: p, visual: vb) {
                selectionScale = nil
                phase = .scale(corner: c, anchor: Self.corner(Self.opposite(c), of: vb), original: vb, start: p,
                               minFactor: minScaleFactor(vb: vb, selection: sel, page: page))
                return nil
            }
            if let h = resizeHandleRect(for: b),
               h.insetBy(dx: -4 / viewScale, dy: -4 / viewScale).contains(p),
               let eid = sel.elementIDs.first,
               let el = page.elements.first(where: { $0.id == eid }) {
                var text: TextContent? = nil
                if case .text(let tc) = el.content { text = tc }
                phase = .resize(elementID: eid, start: p, original: el.frame, text: text)
                return nil
            }
            if b.contains(p) {
                if clickCount == 2, sel.strokeIDs.isEmpty, sel.elementIDs.count == 1,
                   let el = page.elements.first(where: { sel.elementIDs.contains($0.id) }),
                   case .text = el.content {
                    editor.clearSelection()
                    onBeginTextEditing?(el, p)
                    return nil
                }
                moveOffset = .zero
                phase = .move(start: p)
                return nil
            }
        }
        // Chưa chọn gì dưới con trỏ: luôn bắt đầu vòng lasso (kể cả khi bấm lên ảnh/hộp chữ). Phần tử trên cùng
        // được nhớ lại để chọn nếu thao tác hoá ra chỉ là một cú nhấp (xem `finishLasso`).
        lassoClickTarget = page.elements.last(where: { $0.visualBounds.contains(p) })?.id
        editor.clearSelection()
        lassoPath = [p]
        phase = .lasso
        return nil
    }

    private func finishLasso() {
        let target = lassoClickTarget
        defer { lassoPath = []; lassoClickTarget = nil }
        guard let editor, let page = editor.page(pageID) else { return }
        if let o = lassoPath.first {
            let slop = Self.clickSlop / viewScale
            let isClick = lassoPath.allSatisfy { hypot($0.x - o.x, $0.y - o.y) <= slop }
            if isClick {
                if let target { editor.select(on: pageID, strokes: [], elements: [target]) }
                return
            }
        }
        guard lassoPath.count > 2 else { return }
        let path = CGMutablePath()
        path.addLines(between: lassoPath)
        path.closeSubpath()
        let box = path.boundingBox
        var strokes = Set<UUID>()
        var elements = Set<UUID>()
        for idx in editor.strokeIndices(on: pageID, in: box) {
            let s = page.strokes[idx]
            guard s.bounds.intersects(box) else { continue }
            var inside = 0
            for pt in s.points where path.contains(pt.cg) { inside += 1 }
            if CGFloat(inside) >= CGFloat(s.points.count) * 0.5 { strokes.insert(s.id) }
        }
        let n = Self.elementSamples
        for e in page.elements where e.frame.intersects(box) {
            var inside = 0
            for i in 0..<n {
                for j in 0..<n {
                    let q = CGPoint(x: e.frame.minX + e.frame.width * (CGFloat(i) + 0.5) / CGFloat(n),
                                    y: e.frame.minY + e.frame.height * (CGFloat(j) + 0.5) / CGFloat(n))
                    if path.contains(q) { inside += 1 }
                }
            }
            if inside * 2 >= n * n { elements.insert(e.id) }
        }
        editor.select(on: pageID, strokes: strokes, elements: elements)
    }
}
