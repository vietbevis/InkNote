import AppKit

/// NSTextView soạn chữ nhiều kiểu: thêm ⌘B / ⌘I / ⌘U (đi qua cùng đường `applyTextStyle` như thanh tuỳ chọn).
public final class RichTextView: NSTextView {
    public var styleHandler: ((TextStyleChange) -> Void)?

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
    /// NSColorPanel gửi `changeColor:` lên responder chain; màu nền hộp / màu chữ đã đi qua ColorPanelBridge.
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

    /// Đặt khung NSTextView quanh khung chữ `textFrame` (toạ độ view). Có nền thì khung nới ra như `visualBounds`
    /// và phần nới là `textContainerInset` → chữ vẫn nằm đúng chỗ khi chốt.
    public static func layout(_ tv: NSTextView, textFrame: CGRect, fill: RGBA?, scale: CGFloat) {
        let o = fill == nil ? CGSize.zero : CGSize(width: TextMetrics.fillOutset.width * scale, height: TextMetrics.fillOutset.height * scale)
        let f = textFrame.insetBy(dx: -o.width, dy: -o.height)
        tv.frame = f
        tv.textContainerInset = o
        tv.minSize = NSSize(width: f.width, height: f.height)
        tv.maxSize = NSSize(width: f.width, height: .greatestFiniteMagnitude)
        updateDash(tv)
    }

    public static func applyBackground(_ tv: NSTextView, fill: RGBA?, paper: NSColor, scale: CGFloat) {
        tv.wantsLayer = true
        // Không nền thì trong suốt (thấy đúng trang/bảng phía sau, như khi đã chốt); có nền thì vẽ đúng màu nền hộp.
        tv.layer?.backgroundColor = fill?.cgColor ?? NSColor.clear.cgColor
        tv.layer?.cornerRadius = fill == nil ? 0 : TextMetrics.fillCornerRadius * scale
    }

    // MARK: Border

    private static let dashName = "inknote.dash"

    /// Viền đứt mảnh quanh ô đang soạn (giống viền chọn ảnh). CALayer.border không vẽ được nét đứt → dùng CAShapeLayer.
    public static func setBorderColor(_ tv: NSTextView, _ color: NSColor) {
        tv.wantsLayer = true
        tv.layer?.borderWidth = 0
        dashLayer(tv)?.strokeColor = color.cgColor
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

    private static func updateDash(_ tv: NSTextView) {
        guard let d = dashLayer(tv) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        d.frame = tv.bounds
        d.path = CGPath(rect: tv.bounds.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        CATransaction.commit()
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
        return MixedTextStyle(fontSize: s.fontSize, bold: s.bold, italic: s.italic, underline: s.underline, color: s.color)
    }

    private static func typingStyle(of tv: NSTextView, box: TextContent, zoom: CGFloat) -> TextStyle {
        var s = TextMetrics.style(from: tv.typingAttributes, fallback: box.baseStyle)
        s.fontSize = TextContent.logicalSize(screenSize: s.fontSize, zoom: zoom)
        return s
    }

    // MARK: Apply

    /// Áp một thay đổi kiểu cho NSTextView đang soạn: có bôi đen → sửa thuộc tính đoạn (undo của text view);
    /// không → đổi typing attributes. `fill` và `align` là kiểu cả hộp → có trong hộp trả về.
    ///
    /// Nhận và trả hộp theo giá trị (không `inout`): `didChangeText()` bên trong phát `textDidChange`, và canvas
    /// đọc lại hộp đang soạn trong handler đó. Với `inout` trỏ vào thuộc tính của canvas, lần đọc ấy chồng lên lần
    /// ghi đang mở → Swift dừng app (lỗi exclusivity). Gọi: `box = RichTextEditing.apply(change, to: tv, box: box, …)`.
    @discardableResult
    public static func apply(_ change: TextStyleChange, to tv: NSTextView, box original: TextContent, zoom: CGFloat) -> TextContent {
        var box = original
        switch change {
        case .fill(let c):
            box.fill = c
            return box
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
            let one = TextContent(string: "x", fontSize: style.fontSize, color: style.color, bold: style.bold,
                                  italic: style.italic, underline: style.underline)
            let next = scaled(one.applying(change, to: nil), by: zoom).baseStyle
            tv.typingAttributes = TextMetrics.typingAttributes(next, align: box.align)
        }
        return box
    }
}
