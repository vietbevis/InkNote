import AppKit

/// NSTextView soạn chữ nhiều kiểu: thêm ⌘B / ⌘I / ⌘U (đi qua cùng đường `applyTextStyle` như thanh tuỳ chọn).
public final class RichTextView: NSTextView {
    public var styleHandler: ((TextStyleChange) -> Void)?
    /// Tay nắm đổi cỡ đi kèm: luôn là view anh em nằm ngay trên text view (thêm/gỡ cùng text view).
    public var resizeHandle: TextResizeHandleView? {
        didSet {
            guard oldValue !== resizeHandle else { return }
            oldValue?.removeFromSuperview()
            resizeHandle?.textView = self
            attachResizeHandle()
        }
    }

    /// Dải lề trong (giữa viền đứt và chữ): kéo để dời cả ô. View anh em nằm trên text view, dưới tay nắm đổi cỡ.
    public var moveBand: TextMoveBandView? {
        didSet {
            guard oldValue !== moveBand else { return }
            oldValue?.removeFromSuperview()
            moveBand?.textView = self
            attachResizeHandle()
        }
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachResizeHandle()
    }

    /// NSTextView (first responder) tự đặt I-beam ở mỗi lần di chuột/cursorUpdate trên toàn khung của nó — kể cả dải lề
    /// nằm trong khung — nên bàn tay của `moveBand` chỉ nháy lên rồi mất. Chuột ở dải lề → giữ bàn tay, không gọi super.
    /// Trả về true nếu đã đặt con trỏ bàn tay.
    @discardableResult
    func applyBandCursor(atWindowPoint p: NSPoint) -> Bool {
        guard let b = moveBand, let sv = b.superview, !b.isHidden,
              b.hitTest(sv.convert(p, from: nil)) != nil else { return false }
        (b.isDragging ? TextMoveBandView.dragCursor : TextMoveBandView.hoverCursor).set()
        return true
    }

    public override func mouseMoved(with event: NSEvent) {
        if applyBandCursor(atWindowPoint: event.locationInWindow) { return }
        super.mouseMoved(with: event)
        // Vừa rời dải lề vào vùng chữ: NSTextView có thể không đặt lại con trỏ (chưa vượt biên cursor rect của nó).
        if NSCursor.current == TextMoveBandView.hoverCursor { NSCursor.iBeam.set() }
    }

    public override func cursorUpdate(with event: NSEvent) {
        if applyBandCursor(atWindowPoint: event.locationInWindow) { return }
        super.cursorUpdate(with: event)
    }

    private func attachResizeHandle() {
        guard let sv = superview else { moveBand?.removeFromSuperview(); resizeHandle?.removeFromSuperview(); return }
        // Thứ tự từ dưới lên: text view, dải dời, tay nắm đổi cỡ (tay nắm giữ ưu tiên ở góc).
        if let b = moveBand {
            sv.addSubview(b, positioned: .above, relativeTo: self)
            b.place()
        }
        if let h = resizeHandle {
            sv.addSubview(h, positioned: .above, relativeTo: moveBand ?? self)
            h.place()
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).intersection([.command, .shift, .option, .control]) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "b": styleHandler?(.bold); return true
            case "i": styleHandler?(.italic); return true
            case "u": styleHandler?(.underline); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    // Kiểu chữ chỉ đi qua `applyTextStyle` (khớp mô hình: cỡ, đậm, nghiêng, gạch chân, màu). Chặn mọi đường khác.
    /// Chặn `changeColor:` từ responder chain; màu nền hộp / màu chữ đi qua `applyTextStyle` (bảng chọn màu trong ứng dụng).
    public override func changeColor(_ sender: Any?) {}
    public override func changeFont(_ sender: Any?) {}
    public override func changeAttributes(_ sender: Any?) {}
    public override func changeDocumentBackgroundColor(_ sender: Any?) {}
    public override func underline(_ sender: Any?) {}
    public override func pasteAsRichText(_ sender: Any?) { pasteAsPlainText(sender) }
    /// Dán luôn dạng chữ thường theo typing attributes → không mang font/cỡ/màu lạ từ nơi khác.
    public override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Cắt", action: #selector(NSText.cut(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Sao chép", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Dán", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        return m
    }
}

/// Tay nắm góc dưới-phải của ô đang soạn: view riêng nằm trên text view, tự xử lý kéo đổi cỡ.
/// Không nhận first responder → NSWindow không lấy focus khỏi text view khi bấm (canvas nhận first responder,
/// nên nếu canvas nhận cú bấm thì text view mất focus, `textDidEndEditing` chốt chữ trước cả `mouseDown`).
/// Vùng bấm theo `RichTextEditing.hitsHandle`: phần nằm trong khung chữ để dành cho chữ.
public final class TextResizeHandleView: NSView {
    /// Khung chữ mới (toạ độ superview) sau mỗi lần kéo, và khung text view trước đó (để vẽ lại vùng cũ).
    public var onResize: ((_ textFrame: CGRect, _ oldChrome: CGRect) -> Void)?
    /// Thả chuột sau khi kéo.
    public var onEnd: (() -> Void)?

    public internal(set) weak var textView: NSTextView?
    /// Số đơn vị text view trên một đơn vị trang (lề trong) và một point màn hình theo đơn vị text view.
    public internal(set) var scale: CGFloat = 1
    public internal(set) var pointSize: CGFloat = 1
    private var drag: (original: CGRect, from: CGPoint)?
    public var isDragging: Bool { drag != nil }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }

    /// Con trỏ đổi cỡ chéo (macOS 15+); macOS 14 dùng dấu thập như tay nắm chọn ảnh.
    public static var cursor: NSCursor {
        if #available(macOS 15.0, *) { return NSCursor.frameResize(position: .bottomRight, directions: .all) }
        return .crosshair
    }

    /// Đặt khung theo text view (vùng tay nắm + 4 pt nới).
    func place() {
        guard let tv = textView else { return }
        frame = RichTextEditing.handleRect(chrome: tv.frame, pointSize: pointSize)
            .insetBy(dx: -4 * pointSize, dy: -4 * pointSize)
        window?.invalidateCursorRects(for: self)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let tv = textView, tv.superview === superview,
              RichTextEditing.hitsHandle(point, chrome: tv.frame, pointSize: pointSize, scale: scale) else { return nil }
        return self
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: Self.cursor)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    public override func cursorUpdate(with event: NSEvent) { Self.cursor.set() }
    public override func mouseEntered(with event: NSEvent) { Self.cursor.set() }

    private func location(_ event: NSEvent) -> CGPoint? {
        superview?.convert(event.locationInWindow, from: nil)
    }

    public override func mouseDown(with event: NSEvent) {
        guard let tv = textView, let p = location(event) else { return }
        drag = (RichTextEditing.textFrame(of: tv, scale: scale), p)
        Self.cursor.set()
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let d = drag, let tv = textView, let p = location(event) else { return }
        let old = tv.frame
        let f = RichTextEditing.liveResize(tv, original: d.original, dragFrom: d.from, to: p, scale: scale, pointSize: pointSize)
        onResize?(f, old)
        Self.cursor.set()
    }

    public override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        onEnd?()
    }
}

/// Dải lề trong của ô đang soạn (khoảng giữa viền đứt và chữ): kéo = dời cả ô, chữ giữ focus và vùng chọn.
/// Cùng cách làm với `TextResizeHandleView` (view riêng không nhận first responder). Chỉ trúng ở dải lề
/// (`RichTextEditing.hitsBand`): chữ vẫn nhận con trỏ/bôi đen, tay nắm góc giữ ưu tiên.
public final class TextMoveBandView: NSView {
    /// Khung chữ mới (toạ độ superview) sau mỗi bước kéo, và khung text view trước đó (để vẽ lại vùng cũ).
    public var onMove: ((_ textFrame: CGRect, _ oldChrome: CGRect) -> Void)?
    /// Thả chuột sau khi bấm/kéo; `moved` = có dời thật không (bấm không kéo → false).
    public var onEnd: ((_ moved: Bool) -> Void)?

    public internal(set) weak var textView: NSTextView?
    public internal(set) var scale: CGFloat = 1
    public internal(set) var pointSize: CGFloat = 1
    private var drag: (original: CGRect, from: CGPoint, moved: Bool)?
    public var isDragging: Bool { drag != nil }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }

    /// Con trỏ khi rê lên dải / khi đang kéo (cùng bộ bàn tay với công cụ tay).
    public static var hoverCursor: NSCursor { .openHand }
    public static var dragCursor: NSCursor { .closedHand }

    func place() {
        guard let tv = textView else { return }
        frame = tv.frame
        window?.invalidateCursorRects(for: self)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let tv = textView, tv.superview === superview,
              RichTextEditing.hitsBand(point, chrome: tv.frame, pointSize: pointSize, scale: scale) else { return nil }
        return self
    }

    /// Bốn dải riêng (không phủ chữ) → con trỏ bàn tay chỉ hiện trên lề, chữ giữ con trỏ I-beam.
    public override func resetCursorRects() {
        guard let tv = textView else { return }
        let o = RichTextEditing.padding(scale: scale)
        for r in RichTextEditing.bandRects(chrome: CGRect(origin: .zero, size: tv.frame.size), padding: o) {
            addCursorRect(r, cursor: Self.hoverCursor)
        }
    }

    private func location(_ event: NSEvent) -> CGPoint? {
        superview?.convert(event.locationInWindow, from: nil)
    }

    public override func mouseDown(with event: NSEvent) {
        guard let tv = textView, let p = location(event) else { return }
        drag = (RichTextEditing.textFrame(of: tv, scale: scale), p, false)
        Self.dragCursor.set()
    }

    public override func mouseDragged(with event: NSEvent) {
        guard var d = drag, let tv = textView, let p = location(event) else { return }
        let dx = p.x - d.from.x, dy = p.y - d.from.y
        guard d.moved || dx != 0 || dy != 0 else { return }
        d.moved = true
        drag = d
        let old = tv.frame
        let f = d.original.offsetBy(dx: dx, dy: dy)
        RichTextEditing.layout(tv, textFrame: f, scale: scale, pointSize: pointSize)
        onMove?(f, old)
        Self.dragCursor.set()
    }

    public override func mouseUp(with event: NSEvent) {
        guard let d = drag else { return }
        drag = nil
        Self.hoverCursor.set()
        onEnd?(d.moved)
    }
}

/// Lớp phủ trong suốt của bảng trắng chứa ô soạn chữ. `bounds` = vùng thế giới đang nhìn, nên NSTextView bên trong
/// có toạ độ và cỡ chữ thế giới (như trang sổ tay trong NSScrollView phóng to) và được phóng bằng bounds — bố cục
/// chữ khi soạn trùng hệ với CoreText khi chốt ở mọi zoom. Bấm ngoài ô soạn đi thẳng xuống canvas.
public final class TextEditingHostView: NSView {
    public override var isFlipped: Bool { true }

    /// Hiển thị đúng vùng thế giới `world` (toạ độ trên-trái, y xuống) trên toàn bộ khung view.
    public func showWorld(_ world: CGRect) {
        bounds = world
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }
}

/// Mã dùng chung cho soạn chữ ở sổ tay và bảng trắng. `zoom` = hệ số cỡ chữ trên màn hình
/// (bảng trắng = zoom camera; sổ tay = 1 vì ScrollView tự phóng).
@MainActor
public enum RichTextEditing {
    // MARK: Scale

    private static func snap(_ v: CGFloat) -> CGFloat { (v * 100).rounded() / 100 }

    public static func scaled(_ tc: TextContent, by z: CGFloat) -> TextContent {
        guard z != 1 else { return tc }
        var out = tc
        out.fontSize = tc.fontSize * z
        if let runs = tc.runs {
            out.runs = runs.map { var r = $0; r.style.fontSize *= z; return r }
        }
        return out
    }

    public static func unscaled(_ tc: TextContent, by z: CGFloat, base: TextContent) -> TextContent {
        guard z != 1 else { return tc }
        var out = tc
        out.baseStyle = base.baseStyle
        if let runs = tc.runs {
            out.runs = runs.map { var r = $0; r.style.fontSize = snap(r.style.fontSize / z); return r }
        }
        return out.normalized()
    }

    // MARK: Layout

    /// Lề trong theo đơn vị của text view (`scale` = số đơn vị view trên một đơn vị trang).
    public static func padding(scale: CGFloat) -> CGSize {
        CGSize(width: TextMetrics.boxPadding.width * scale, height: TextMetrics.boxPadding.height * scale)
    }

    /// Đặt khung NSTextView quanh khung chữ `textFrame` (toạ độ superview): nới ra đúng lề trong như `visualBounds`,
    /// phần nới là `textContainerInset` → chữ nằm đúng chỗ khi chốt. `pointSize` = một point màn hình theo đơn vị
    /// của text view (sổ tay: 1/magnification; bảng trắng: 1) — nét viền và tay nắm luôn cùng cỡ trên màn hình.
    public static func layout(_ tv: NSTextView, textFrame: CGRect, scale: CGFloat, pointSize: CGFloat = 1) {
        let o = padding(scale: scale)
        let f = textFrame.insetBy(dx: -o.width, dy: -o.height)
        tv.frame = f
        tv.textContainerInset = o
        tv.minSize = NSSize(width: f.width, height: f.height)
        tv.maxSize = NSSize(width: f.width, height: .greatestFiniteMagnitude)
        updateChrome(tv, pointSize: pointSize)
        if let h = (tv as? RichTextView)?.resizeHandle {
            h.scale = scale
            h.pointSize = pointSize
            h.place()
        }
        if let b = (tv as? RichTextView)?.moveBand {
            b.scale = scale
            b.pointSize = pointSize
            b.place()
        }
    }

    /// Khung chữ (không gồm lề) của text view đang soạn, theo toạ độ superview.
    public static func textFrame(of tv: NSTextView, scale: CGFloat) -> CGRect {
        let o = padding(scale: scale)
        return tv.frame.insetBy(dx: o.width, dy: o.height)
    }

    /// Tay nắm góc dưới-phải của khung soạn `chrome` (= `tv.frame`), cùng cỡ/vị trí với tay nắm chọn ảnh.
    public static func handleRect(chrome: CGRect, pointSize: CGFloat) -> CGRect {
        CanvasInteraction.cornerHandle(for: chrome, pointSize: pointSize)
    }

    /// Điểm `p` (toạ độ của `chrome`) có trúng tay nắm không (nới 4 pt màn hình cho dễ bấm).
    /// Tay nắm và vùng nới theo point màn hình, còn lề trong theo đơn vị trang (`scale`): khi thu nhỏ nhiều vùng bấm
    /// lớn hơn lề và lấn vào chữ → phần nằm trong khung chữ luôn để dành cho chữ (đặt con trỏ, bôi đen).
    public static func hitsHandle(_ p: CGPoint, chrome: CGRect, pointSize: CGFloat, scale: CGFloat = 1) -> Bool {
        let o = padding(scale: scale)
        let text = chrome.insetBy(dx: o.width, dy: o.height)
        if text.contains(p) { return false }
        return handleRect(chrome: chrome, pointSize: pointSize).insetBy(dx: -4 * pointSize, dy: -4 * pointSize).contains(p)
    }

    /// Điểm `p` (toạ độ của `chrome`) có nằm trong dải lề không: trong khung soạn, ngoài khung chữ và không trúng tay nắm.
    public static func hitsBand(_ p: CGPoint, chrome: CGRect, pointSize: CGFloat, scale: CGFloat = 1) -> Bool {
        let o = padding(scale: scale)
        guard chrome.contains(p), !chrome.insetBy(dx: o.width, dy: o.height).contains(p) else { return false }
        return !hitsHandle(p, chrome: chrome, pointSize: pointSize, scale: scale)
    }

    /// Bốn dải lề (trên, dưới, trái, phải; không chồng nhau) của khung `chrome` với lề `padding`.
    static func bandRects(chrome: CGRect, padding o: CGSize) -> [CGRect] {
        let w = min(o.width, chrome.width / 2), h = min(o.height, chrome.height / 2)
        return [CGRect(x: chrome.minX, y: chrome.minY, width: chrome.width, height: h),
                CGRect(x: chrome.minX, y: chrome.maxY - h, width: chrome.width, height: h),
                CGRect(x: chrome.minX, y: chrome.minY + h, width: w, height: chrome.height - 2 * h),
                CGRect(x: chrome.maxX - w, y: chrome.minY + h, width: w, height: chrome.height - 2 * h)]
    }

    /// Chiều cao nội dung (đơn vị text view, cộng lề dưới 4 pt trang như `TextMetrics.contentHeight`) đo bằng
    /// layout manager của chính text view — rẻ, không chuyển đổi attributed string, không dựng CoreText.
    public static func measuredContentHeight(_ tv: NSTextView, scale: CGFloat) -> CGFloat {
        guard let lm = tv.layoutManager, let tcn = tv.textContainer else { return 0 }
        lm.ensureLayout(for: tcn)
        return ceil(lm.usedRect(for: tcn).height) + 4 * scale
    }

    /// Khung chữ sau một phím gõ / đổi kiểu (toạ độ superview, đơn vị text view): giữ gốc và bề rộng, chỉ cao
    /// thêm theo layout manager — rẻ hơn `content(of:).fittedFrame` (chạy khi chốt) nên dùng được mỗi phím.
    public static func typingFrame(_ tv: NSTextView, current: CGRect, scale: CGFloat) -> CGRect {
        let w = max(24 * scale, current.width)
        return CGRect(x: current.minX, y: current.minY, width: w, height: max(current.height, measuredContentHeight(tv, scale: scale)))
    }

    /// Kéo tay nắm khi đang soạn: chỉ bố cục lại text view (không đọc/ghi nội dung, không phát textDidChange).
    /// Trả khung chữ mới (toạ độ superview): rộng theo chuột, cao kẹp theo chiều cao nội dung ở bề rộng mới.
    @discardableResult
    public static func liveResize(_ tv: NSTextView, original: CGRect, dragFrom: CGPoint, to p: CGPoint,
                                  scale: CGFloat, pointSize: CGFloat) -> CGRect {
        let f = TextContent.resizedFrame(original: original, dragFrom: dragFrom, to: p) { w in
            layout(tv, textFrame: CGRect(x: original.minX, y: original.minY, width: w, height: 1), scale: scale, pointSize: pointSize)
            return measuredContentHeight(tv, scale: scale)
        }
        layout(tv, textFrame: f, scale: scale, pointSize: pointSize)
        return f
    }

    /// Nền trong suốt (thấy đúng trang/bảng phía sau, như khi đã chốt). Hộp cũ có `fill`: lớp nền riêng đúng
    /// phần nới 8×6 như khi vẽ, nằm dưới chữ (lề trong lớn hơn phần nới nên nền không chạm viền đứt).
    public static func applyBackground(_ tv: NSTextView, fill: RGBA?, paper: NSColor, scale: CGFloat) {
        tv.wantsLayer = true
        tv.layer?.backgroundColor = NSColor.clear.cgColor
        guard let layer = tv.layer else { return }
        let existing = layer.sublayers?.first(where: { $0.name == fillName })
        guard let fill else { existing?.removeFromSuperlayer(); return }
        let l = existing ?? CALayer()
        l.name = fillName
        l.zPosition = -1
        l.backgroundColor = fill.cgColor
        l.cornerRadius = TextMetrics.fillCornerRadius * scale
        l.setValue(scale, forKey: "inkScale")
        if existing == nil { layer.insertSublayer(l, at: 0) }
        positionFill(tv)
    }

    private static let fillName = "inknote.fill"

    private static func positionFill(_ tv: NSTextView) {
        guard let l = tv.layer?.sublayers?.first(where: { $0.name == fillName }) else { return }
        let s = (l.value(forKey: "inkScale") as? CGFloat) ?? 1
        let o = padding(scale: s)
        let r = tv.bounds.insetBy(dx: o.width - TextMetrics.fillOutset.width * s, dy: o.height - TextMetrics.fillOutset.height * s)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.frame = r
        CATransaction.commit()
    }

    // MARK: Border

    private static let dashName = "inknote.dash"
    private static let handleName = "inknote.handle"

    /// Viền đứt mảnh quanh ô đang soạn (giống viền chọn ảnh). CALayer.border không vẽ được nét đứt → dùng CAShapeLayer.
    public static func setBorderColor(_ tv: NSTextView, _ color: NSColor) {
        tv.wantsLayer = true
        tv.layer?.borderWidth = 0
        dashLayer(tv)?.strokeColor = color.cgColor
        handleLayer(tv)?.strokeColor = color.cgColor
    }

    private static func dashLayer(_ tv: NSTextView) -> CAShapeLayer? {
        guard let layer = tv.layer else { return nil }
        if let d = layer.sublayers?.first(where: { $0.name == dashName }) as? CAShapeLayer { return d }
        let d = CAShapeLayer()
        d.name = dashName
        d.fillColor = nil
        d.lineWidth = 1
        d.lineDashPattern = [4, 3]
        d.zPosition = 10
        layer.addSublayer(d)
        return d
    }

    /// Tay nắm góc (ô trắng viền accent như khi chọn ảnh), tâm ở góc dưới-phải — một nửa nằm ngoài khung.
    private static func handleLayer(_ tv: NSTextView) -> CAShapeLayer? {
        guard let layer = tv.layer else { return nil }
        if let h = layer.sublayers?.first(where: { $0.name == handleName }) as? CAShapeLayer { return h }
        let h = CAShapeLayer()
        h.name = handleName
        h.fillColor = CGColor(gray: 1, alpha: 1)
        h.strokeColor = dashLayer(tv)?.strokeColor
        h.zPosition = 11
        layer.masksToBounds = false
        layer.addSublayer(h)
        return h
    }

    private static func updateChrome(_ tv: NSTextView, pointSize ps: CGFloat) {
        guard let d = dashLayer(tv), let h = handleLayer(tv) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = tv.bounds
        d.frame = b
        d.lineWidth = ps
        d.lineDashPattern = [NSNumber(value: Double(4 * ps)), NSNumber(value: Double(3 * ps))]
        d.path = CGPath(rect: b.insetBy(dx: ps / 2, dy: ps / 2), transform: nil)
        h.frame = b
        h.lineWidth = ps
        // Đặt theo hướng thật của layer. Cờ lật hình học tính theo layer cha: text view đứng riêng có cờ trên chính
        // layer của nó, còn khi nằm trong canvas có layer thì cờ chuyển lên layer cha → phải xét cả chuỗi superlayer,
        // không thì sau mỗi lần bố cục lại (gõ chữ, kéo, đổi zoom) tay nắm vẽ lên góc trên trong khi vùng bấm ở dưới.
        var corner = handleRect(chrome: b, pointSize: ps)
        if let layer = tv.layer, isEffectivelyFlipped(layer) != tv.isFlipped {
            corner.origin.y = b.height - corner.maxY
        }
        h.path = CGPath(rect: corner, transform: nil)
        CATransaction.commit()
        positionFill(tv)
    }

    /// Hệ toạ độ của `layer` có y hướng xuống trên màn hình không (gốc macOS: y lên; mỗi cờ lật trong chuỗi đảo một lần).
    static func isEffectivelyFlipped(_ layer: CALayer) -> Bool {
        var flipped = false
        var l: CALayer? = layer
        while let x = l {
            if x.isGeometryFlipped { flipped.toggle() }
            l = x.superlayer
        }
        return flipped
    }

    // MARK: Configure

    public static func configure(_ tv: NSTextView, content: TextContent, zoom: CGFloat, paper: NSColor,
                                 insertionColor: NSColor = .controlAccentColor) {
        tv.appearance = NSAppearance(named: .aqua)
        tv.isRichText = true
        tv.usesFontPanel = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.insertionPointColor = insertionColor
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        let display = scaled(content, by: zoom)
        tv.textStorage?.setAttributedString(TextMetrics.attributedString(display))
        tv.typingAttributes = TextMetrics.typingAttributes(display.baseStyle, align: display.align)
        applyBackground(tv, fill: content.fill, paper: paper, scale: zoom)
        setBorderColor(tv, insertionColor)
    }

    // MARK: Read back

    /// Nội dung hiện tại (toạ độ gốc, đã chia zoom) — `box` giữ kiểu cơ sở, nền và căn lề.
    public static func content(of tv: NSTextView, box: TextContent, zoom: CGFloat) -> TextContent {
        let c = TextContent(attributed: tv.attributedString(), keeping: scaled(box, by: zoom))
        return unscaled(c, by: zoom, base: box)
    }

    public static func mixedStyle(of tv: NSTextView, box: TextContent, zoom: CGFloat) -> MixedTextStyle {
        let sel = tv.selectedRange()
        if sel.length > 0 {
            return content(of: tv, box: box, zoom: zoom).styles(in: sel)
        }
        var s = typingStyle(of: tv, box: box, zoom: zoom)
        s.fontSize = snap(s.fontSize)
        return MixedTextStyle(fontSize: s.fontSize, bold: s.bold, italic: s.italic, underline: s.underline, color: s.color,
                              highlight: MixedHighlight(s.highlight))
    }

    private static func typingStyle(of tv: NSTextView, box: TextContent, zoom: CGFloat) -> TextStyle {
        var s = TextMetrics.style(from: tv.typingAttributes, fallback: box.baseStyle)
        s.fontSize = TextContent.logicalSize(screenSize: s.fontSize, zoom: zoom)
        return s
    }

    // MARK: Apply

    /// Áp một thay đổi kiểu cho NSTextView đang soạn: có bôi đen → sửa thuộc tính đoạn (undo của text view);
    /// không → đổi typing attributes. `align` là kiểu cả hộp → có trong hộp trả về.
    ///
    /// Nhận và trả hộp theo giá trị (không `inout`): `didChangeText()` bên trong phát `textDidChange`, và canvas
    /// đọc lại hộp đang soạn trong handler đó. Với `inout` trỏ vào thuộc tính của canvas, lần đọc ấy chồng lên lần
    /// ghi đang mở → Swift dừng app (lỗi exclusivity). Gọi: `box = RichTextEditing.apply(change, to: tv, box: box, …)`.
    @discardableResult
    public static func apply(_ change: TextStyleChange, to tv: NSTextView, box original: TextContent, zoom: CGFloat) -> TextContent {
        var box = original
        switch change {
        case .align(let a):
            box.align = a
            guard let storage = tv.textStorage else { return box }
            let p = NSMutableParagraphStyle()
            p.alignment = a == .left ? .left : (a == .center ? .center : .right)
            let full = NSRange(location: 0, length: storage.length)
            if full.length > 0, tv.shouldChangeText(in: full, replacementString: nil) {
                storage.beginEditing()
                storage.addAttribute(.paragraphStyle, value: p, range: full)
                storage.endEditing()
                tv.didChangeText()
            }
            var t = tv.typingAttributes
            t[.paragraphStyle] = p
            tv.typingAttributes = t
            return box
        default: break
        }
        let sel = tv.selectedRange()
        if sel.length > 0, let storage = tv.textStorage {
            let current = content(of: tv, box: box, zoom: zoom)
            let updated = scaled(current.applying(change, to: sel), by: zoom)
            let full = NSRange(location: 0, length: storage.length)
            guard tv.shouldChangeText(in: full, replacementString: nil) else { return box }
            storage.beginEditing()
            var pos = 0
            for run in updated.effectiveRuns() {
                let r = NSRange(location: pos, length: run.length)
                let a = TextMetrics.typingAttributes(run.style, align: box.align)
                storage.setAttributes(a, range: r)
                pos += run.length
            }
            storage.endEditing()
            tv.didChangeText()
            tv.setSelectedRange(sel)
        } else {
            // Không bôi đen: đổi kiểu cho chữ gõ tiếp.
            let style = typingStyle(of: tv, box: box, zoom: zoom)
            // Mang cả màu tô hiện tại: bấm lại đúng màu đó = bỏ tô, và B/I/U/cỡ/màu không làm mất màu tô.
            let one = TextContent(string: "x", fontSize: style.fontSize, color: style.color, bold: style.bold,
                                  italic: style.italic, underline: style.underline, highlight: style.highlight)
            let next = scaled(one.applying(change, to: nil), by: zoom).baseStyle
            tv.typingAttributes = TextMetrics.typingAttributes(next, align: box.align)
        }
        return box
    }
}
