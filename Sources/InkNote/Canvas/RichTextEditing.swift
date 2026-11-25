import AppKit
import InkNoteCore

/// NSTextView soạn chữ nhiều kiểu: thêm ⌘B / ⌘I / ⌘U (đi qua cùng đường `applyTextStyle` như thanh tuỳ chọn).
final class RichTextView: NSTextView {
    var styleHandler: ((TextStyleChange) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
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
    override func changeColor(_ sender: Any?) {}
    override func changeFont(_ sender: Any?) {}
    override func changeAttributes(_ sender: Any?) {}
    override func changeDocumentBackgroundColor(_ sender: Any?) {}
    override func underline(_ sender: Any?) {}
    override func pasteAsRichText(_ sender: Any?) { pasteAsPlainText(sender) }
    /// Dán luôn dạng chữ thường theo typing attributes → không mang font/cỡ/màu lạ từ nơi khác.
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func menu(for event: NSEvent) -> NSMenu? {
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
enum RichTextEditing {
    // MARK: Scale

    private static func snap(_ v: CGFloat) -> CGFloat { (v * 100).rounded() / 100 }

    static func scaled(_ tc: TextContent, by z: CGFloat) -> TextContent {
        guard z != 1 else { return tc }
        var out = tc
        out.fontSize = tc.fontSize * z
        if let runs = tc.runs {
            out.runs = runs.map { var r = $0; r.style.fontSize *= z; return r }
        }
        return out
    }

    static func unscaled(_ tc: TextContent, by z: CGFloat, base: TextContent) -> TextContent {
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
    static func layout(_ tv: NSTextView, textFrame: CGRect, fill: RGBA?, scale: CGFloat) {
        let o = fill == nil ? CGSize.zero : CGSize(width: TextMetrics.fillOutset.width * scale, height: TextMetrics.fillOutset.height * scale)
        let f = textFrame.insetBy(dx: -o.width, dy: -o.height)
        tv.frame = f
        tv.textContainerInset = o
        tv.minSize = NSSize(width: f.width, height: f.height)
        tv.maxSize = NSSize(width: f.width, height: .greatestFiniteMagnitude)
    }

    static func applyBackground(_ tv: NSTextView, fill: RGBA?, paper: NSColor, scale: CGFloat) {
        tv.wantsLayer = true
        if let fill {
            tv.layer?.backgroundColor = fill.cgColor
            tv.layer?.cornerRadius = TextMetrics.fillCornerRadius * scale
        } else {
            // Nền mờ theo màu giấy để chữ đọc được trên nét mực dày.
            tv.layer?.backgroundColor = paper.withAlphaComponent(0.85).cgColor
            tv.layer?.cornerRadius = 3
        }
    }

    // MARK: Configure

    static func configure(_ tv: NSTextView, content: TextContent, zoom: CGFloat, paper: NSColor) {
        tv.appearance = NSAppearance(named: .aqua)
        tv.isRichText = true
        tv.usesFontPanel = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.insertionPointColor = Theme.NS.accent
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
        tv.wantsLayer = true
        tv.layer?.borderWidth = 1.5
        applyBackground(tv, fill: content.fill, paper: paper, scale: zoom)
    }

    // MARK: Read back

    /// Nội dung hiện tại (toạ độ gốc, đã chia zoom) — `box` giữ kiểu cơ sở, nền và căn lề.
    static func content(of tv: NSTextView, box: TextContent, zoom: CGFloat) -> TextContent {
        let c = TextContent(attributed: tv.attributedString(), keeping: scaled(box, by: zoom))
        return unscaled(c, by: zoom, base: box)
    }

    static func mixedStyle(of tv: NSTextView, box: TextContent, zoom: CGFloat) -> MixedTextStyle {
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
    /// không → đổi typing attributes. `fill` và `align` là kiểu cả hộp → đổi `box`.
    static func apply(_ change: TextStyleChange, to tv: NSTextView, box: inout TextContent, zoom: CGFloat) {
        switch change {
        case .fill(let c):
            box.fill = c
            return
        case .align(let a):
            box.align = a
            guard let storage = tv.textStorage else { return }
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
            return
        default: break
        }
        let sel = tv.selectedRange()
        if sel.length > 0, let storage = tv.textStorage {
            let current = content(of: tv, box: box, zoom: zoom)
            let updated = scaled(current.applying(change, to: sel), by: zoom)
            let full = NSRange(location: 0, length: storage.length)
            guard tv.shouldChangeText(in: full, replacementString: nil) else { return }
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
    }
}
