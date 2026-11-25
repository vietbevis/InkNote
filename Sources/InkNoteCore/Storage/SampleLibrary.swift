import AppKit
import Foundation
import ImageIO

/// Sinh thư viện mẫu để thử giao diện/hiệu năng (`InkNote --generate-samples <thư mục>`):
/// 1. sổ nhập từ PDF ~300 trang (TextPaginator) có ghi chú tay trên vài trang đầu;
/// 2. sổ kẻ ngang 5 trang chữ viết tay giả;
/// 3. bảng trắng ~50.000 nét trải trên ~20.000 × 20.000 pt cùng vài khung chữ và ảnh.
/// Dữ liệu tất định (seed cố định). Không dùng `LibraryStore` nên gọi được từ mọi luồng.
public enum SampleLibrary {
    @discardableResult
    public static func generate(at root: URL, pdfPages: Int = 300, boardStrokes: Int = 50_000) throws -> [UUID] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var rng = SampleRNG(seed: 0x1A2B_3C4D)
        return [
            try makePDFNotebook(root: root, pages: pdfPages, rng: &rng),
            try makeLinedNotebook(root: root, rng: &rng),
            try makeBoard(root: root, strokes: boardStrokes, rng: &rng),
        ]
    }

    // MARK: Notebooks

    private static func makePDFNotebook(root: URL, pages target: Int, rng: inout SampleRNG) throws -> UUID {
        let id = UUID()
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let assets = AssetStore(notebookFolder: dir)
        let size = PageSizePreset.a4Portrait.size
        let body = NSFont.systemFont(ofSize: 12)
        let head = NSFont.boldSystemFont(ofSize: 18)
        let text = NSMutableAttributedString()
        let words = Self.words
        for p in 1...max(target, 1) {
            text.append(NSAttributedString(string: "Chương \(p)\n", attributes: [.font: head]))
            var para = ""
            for line in 0..<38 {
                var l: [String] = []
                for _ in 0..<12 { l.append(words[rng.int(words.count)]) }
                para += l.joined(separator: " ").capitalizedFirst + (line % 6 == 5 ? ".\n\n" : ". ")
            }
            text.append(NSAttributedString(string: para, attributes: [.font: body]))
            if p < target { text.append(NSAttributedString(string: "\u{0C}", attributes: [.font: body])) }
        }
        let pdf = TextPaginator.pdfData(from: text, pageSize: size)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Giáo trình mẫu-\(id.uuidString).pdf")
        try pdf.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var pages = try DocumentImporter.makePagesSync(from: tmp, assets: assets)
        for i in 0..<min(3, pages.count) {
            pages[i].strokes = annotations(pageSize: pages[i].size, rng: &rng)
        }
        let nb = Notebook(id: id, title: "Giáo trình mẫu (300 trang)", created: Date(), modified: Date(), pages: pages)
        try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
        return id
    }

    private static func makeLinedNotebook(root: URL, rng: inout SampleRNG) throws -> UUID {
        let id = UUID()
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let size = PageSizePreset.a4Portrait.size
        var pages: [Page] = []
        for _ in 0..<5 {
            var strokes: [Stroke] = []
            var y: CGFloat = 72 + 24
            while y < size.height - 64 {
                strokes += lineOfWords(from: 72, to: size.width - 40, baseline: y - 4, xHeight: 9, color: .ink, rng: &rng)
                y += 24 * (rng.unit() < 0.15 ? 2 : 1)
            }
            var elements: [PageElement] = []
            if pages.isEmpty {
                let tc = styledSample()
                let w: CGFloat = 380
                elements.append(PageElement(frame: tc.fittedFrame(CGRect(x: 72, y: 130, width: w, height: 0)), content: .text(tc)))
            }
            pages.append(Page(size: size, background: .paper(.lined), strokes: strokes, elements: elements))
        }
        let nb = Notebook(id: id, title: "Ghi chép viết tay", created: Date(), modified: Date(), pages: pages)
        try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: nil, width: 320))
        return id
    }

    private static func makeBoard(root: URL, strokes count: Int, rng: inout SampleRNG) throws -> UUID {
        let id = UUID()
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let assets = AssetStore(notebookFolder: dir)
        var strokes: [Stroke] = []
        strokes.reserveCapacity(count + 64)
        let half: CGFloat = 10_000
        // Bốn góc có nét để vùng nội dung phủ ~20.000 × 20.000 pt.
        for (cx, cy) in [(-half, -half), (half, -half), (-half, half), (half, half)] {
            strokes.append(Stroke(kind: .pen, color: RGBA.penPalette[2], width: 4,
                                  points: circle(center: CGPoint(x: cx * 0.98, y: cy * 0.98), radius: 120)))
        }
        // Các "cụm ghi chú": khối dòng chữ viết tay, xen nét dạ quang và hình vẽ.
        while strokes.count < count {
            let origin = CGPoint(x: rng.range(-half * 0.95, half * 0.85), y: rng.range(-half * 0.95, half * 0.9))
            let width = rng.range(300, 900)
            let color = RGBA.penPalette[rng.int(RGBA.penPalette.count)]
            let lines = 3 + rng.int(10)
            for l in 0..<lines where strokes.count < count {
                let baseline = origin.y + CGFloat(l) * 28
                strokes += lineOfWords(from: origin.x, to: origin.x + width, baseline: baseline, xHeight: 10, color: color, rng: &rng)
                    .prefix(count - strokes.count)
            }
            if strokes.count < count, rng.unit() < 0.3 {
                strokes.append(Stroke(kind: .highlighter, color: RGBA.highlighterPalette[rng.int(RGBA.highlighterPalette.count)],
                                      width: 14, points: [InkPoint(x: origin.x, y: origin.y - 4, pressure: 1),
                                                          InkPoint(x: origin.x + width * 0.6, y: origin.y - 4, pressure: 1)]))
            }
            if strokes.count < count, rng.unit() < 0.2 {
                strokes.append(Stroke(kind: .pen, color: color, width: 2.5,
                                      points: circle(center: CGPoint(x: origin.x + width + 80, y: origin.y + 40), radius: rng.range(30, 90))))
            }
        }
        var elements: [PageElement] = []
        let notes = ["Bảng trắng mẫu — 50.000 nét", "Kế hoạch dự án: thiết kế → thử nghiệm → phát hành",
                     "Ý tưởng: phóng to/thu nhỏ để xem mức chi tiết", "Góc dưới bên phải"]
        let spots = [CGPoint(x: -400, y: -300), CGPoint(x: 2000, y: 1500), CGPoint(x: -6000, y: 4000), CGPoint(x: 8000, y: 8000)]
        for (s, p) in zip(notes, spots) {
            let tc = TextContent(string: s, fontSize: 28, color: .ink, bold: true)
            elements.append(PageElement(frame: CGRect(x: p.x, y: p.y, width: 520, height: TextMetrics.contentHeight(tc, width: 520)),
                                        content: .text(tc)))
        }
        for (i, p) in [CGPoint(x: 600, y: -900), CGPoint(x: -3000, y: -2500)].enumerated() {
            let name = try assets.add(data: gradientPNG(width: 800, height: 500, hue: CGFloat(i) * 0.4), ext: "png")
            elements.append(PageElement(frame: CGRect(x: p.x, y: p.y, width: 400, height: 250), content: .image(asset: name)))
        }
        do {
            let tc = styledSample()
            elements.append(PageElement(frame: tc.fittedFrame(CGRect(x: 100, y: 100, width: 380, height: 0)), content: .text(tc)))
        }
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(.dotted), strokes: strokes, elements: elements)
        let nb = Notebook(id: id, title: "Bảng trắng 50k nét", created: Date(), modified: Date(), pages: [page], kind: .whiteboard)
        try NotebookIO.write(nb, to: dir, thumbnail: PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
        // Mở bảng trắng ngay tại hộp chữ nhiều kiểu ở độ phóng đại dễ đọc (cũng để chụp màn hình kiểm tra).
        try CameraFile.write(Camera(offset: CGPoint(x: 40, y: 40), zoom: 1.5), to: dir)
        return id
    }

    // MARK: Handwriting-like strokes

    /// Một dòng "chữ viết tay": các từ là đường lượn có vòng, độ dài và khoảng cách ngẫu nhiên.
    /// Hộp chữ nhiều kiểu (đậm + màu + cỡ khác nhau, nghiêng, gạch chân, tô nền theo đoạn (dạ quang), căn giữa).
    static func styledSample() -> TextContent {
        var tc = TextContent(string: "Câu 1. Tính giá trị của biểu thức 2x + 3 khi x = 2. Đáp án đúng là 7 👍", fontSize: 16, color: .ink)
        func r(_ s: String) -> NSRange { (tc.string as NSString).range(of: s) }
        tc = tc.applying(.bold, to: r("Câu 1."))
        tc = tc.applying(.fontSize(24), to: r("Câu 1."))
        tc = tc.applying(.color(RGBA(0.86, 0.20, 0.20)), to: r("Câu 1."))
        tc = tc.applying(.italic, to: r("biểu thức"))
        tc = tc.applying(.underline, to: r("2x + 3"))
        tc = tc.applying(.color(RGBA(0.12, 0.36, 0.85)), to: r("2x + 3"))
        tc = tc.applying(.highlight(RGBA(1.00, 0.95, 0.65)), to: r("Đáp án đúng là 7"))
        tc = tc.applying(.highlight(RGBA(0.82, 0.91, 1.00)), to: r("biểu thức 2x + 3 khi x = 2."))
        tc = tc.applying(.align(.center), to: nil)
        return tc
    }

    static func lineOfWords(from x0: CGFloat, to x1: CGFloat, baseline: CGFloat, xHeight: CGFloat,
                            color: RGBA, rng: inout SampleRNG) -> [Stroke] {
        var out: [Stroke] = []
        var x = x0
        while x < x1 - 20 {
            let w = min(rng.range(18, 70), x1 - x)
            out.append(Stroke(kind: .pen, color: color, width: rng.range(1.6, 2.4),
                              points: word(at: CGPoint(x: x, y: baseline), width: w, xHeight: xHeight, rng: &rng)))
            x += w + rng.range(6, 14)
        }
        return out
    }

    static func word(at o: CGPoint, width: CGFloat, xHeight h: CGFloat, rng: inout SampleRNG) -> [InkPoint] {
        let letters = max(2, Int(width / (h * 0.8)))
        let n = max(4, min(18, letters * 2))
        let phase = rng.range(0, .pi)
        var pts: [InkPoint] = []
        pts.reserveCapacity(n)
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(n - 1)
            let a = t * CGFloat(letters) * 2 * .pi + phase
            let tall: CGFloat = (i % 7 == 3) ? 1.8 : 1
            pts.append(InkPoint(x: o.x + t * width + sin(a) * h * 0.25,
                                y: o.y - h * 0.5 * tall - cos(a) * h * 0.45 * tall + rng.range(-0.6, 0.6),
                                pressure: 0.8 + 0.35 * sin(t * .pi)))
        }
        return pts
    }

    private static func circle(center c: CGPoint, radius r: CGFloat) -> [InkPoint] {
        (0...36).map { i in
            let a = CGFloat(i) / 36 * 2 * .pi
            return InkPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r * 0.8, pressure: 1)
        }
    }

    /// Ghi chú trên trang PDF: gạch chân, khoanh tròn, vài dòng chữ bên lề.
    private static func annotations(pageSize s: CGSize, rng: inout SampleRNG) -> [Stroke] {
        var out: [Stroke] = []
        for k in 0..<3 {
            let y = 120 + CGFloat(k) * 160 + rng.range(0, 40)
            out.append(Stroke(kind: .highlighter, color: RGBA.highlighterPalette[k % RGBA.highlighterPalette.count], width: 14,
                              points: [InkPoint(x: 60, y: y, pressure: 1), InkPoint(x: s.width - 120, y: y, pressure: 1)]))
            out.append(Stroke(kind: .pen, color: RGBA.penPalette[2], width: 2,
                              points: circle(center: CGPoint(x: s.width - 70, y: y), radius: 26)))
        }
        out += lineOfWords(from: 70, to: s.width - 70, baseline: s.height - 60, xHeight: 9, color: RGBA.penPalette[1], rng: &rng)
        return out
    }

    // MARK: Bảng đo pan

    public static let panBenchTitle = "Bảng đo pan"

    /// Bảng trắng cho phép đo pan (`BoardPanBench`): `strokes` nét chữ viết tay giả trải trên ~14.000 × 10.000 pt
    /// quanh gốc, `photos` ảnh JPEG lớn (4032×3024, kiểu ảnh chụp điện thoại) đặt dọc đường pan, vài khung chữ.
    /// Tất định (seed cố định). Trả về id sổ.
    @discardableResult
    public static func generatePanBenchBoard(at root: URL, strokes count: Int = 25_000, photos: Int = 10) throws -> UUID {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var rng = SampleRNG(seed: 0x5EED_BA0D)
        let id = UUID()
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let assets = AssetStore(notebookFolder: dir)
        let halfW: CGFloat = 7000, halfH: CGFloat = 5000
        var strokes: [Stroke] = []
        strokes.reserveCapacity(count)
        while strokes.count < count {
            let origin = CGPoint(x: rng.range(-halfW, halfW - 900), y: rng.range(-halfH, halfH - 300))
            let width = rng.range(300, 900)
            let color = RGBA.penPalette[rng.int(RGBA.penPalette.count)]
            for l in 0..<(3 + rng.int(10)) where strokes.count < count {
                strokes += lineOfWords(from: origin.x, to: origin.x + width, baseline: origin.y + CGFloat(l) * 28,
                                       xHeight: 10, color: color, rng: &rng).prefix(count - strokes.count)
            }
            if strokes.count < count, rng.unit() < 0.3 {
                strokes.append(Stroke(kind: .highlighter, color: RGBA.highlighterPalette[rng.int(RGBA.highlighterPalette.count)],
                                      width: 14, points: [InkPoint(x: origin.x, y: origin.y - 4, pressure: 1),
                                                          InkPoint(x: origin.x + width * 0.6, y: origin.y - 4, pressure: 1)]))
            }
        }
        var elements: [PageElement] = []
        // Ảnh lớn: hai hàng dọc trục x (đường pan đi qua), lệch ngẫu nhiên.
        for i in 0..<max(photos, 0) {
            let col = i / 2, row = i % 2
            let x = -5600 + CGFloat(col) * 2600 + rng.range(-300, 300)
            let y = (row == 0 ? -2600 : 900) + rng.range(-300, 300)
            let w = rng.range(1100, 1700)
            let name = try assets.add(data: photoJPEG(width: 4032, height: 3024, seed: UInt64(i + 1)), ext: "jpg")
            elements.append(PageElement(frame: CGRect(x: x, y: y, width: w, height: w * 0.75), content: .image(asset: name)))
        }
        for i in 0..<12 {
            let tc = TextContent(string: "Ghi chú \(i + 1): " + (0..<14).map { _ in words[rng.int(words.count)] }.joined(separator: " "),
                                 fontSize: 22, color: .ink, bold: i % 3 == 0)
            let p = CGPoint(x: rng.range(-halfW, halfW - 500), y: rng.range(-halfH, halfH - 200))
            elements.append(PageElement(frame: tc.fittedFrame(CGRect(x: p.x, y: p.y, width: 460, height: 0)), content: .text(tc)))
        }
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(.dotted), strokes: strokes, elements: elements)
        let nb = Notebook(id: id, title: panBenchTitle, created: Date(), modified: Date(), pages: [page], kind: .whiteboard)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        try CameraFile.write(Camera(offset: CGPoint(x: -640, y: -400), zoom: 1), to: dir)
        return id
    }

    /// Ảnh "chụp" giả: chuyển màu + nhiều hình tròn/đường mảnh (nhiều chi tiết → JPEG nặng như ảnh thật).
    private static func photoJPEG(width: Int, height: Int, seed: UInt64) -> Data {
        var rng = SampleRNG(seed: seed &* 0x9E37_79B9)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let hue = rng.unit()
        let a = NSColor(hue: hue, saturation: 0.5, brightness: 0.9, alpha: 1).cgColor
        let b = NSColor(hue: fmod(hue + 0.3, 1), saturation: 0.7, brightness: 0.5, alpha: 1).cgColor
        let g = CGGradient(colorsSpace: cs, colors: [a, b] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: width, y: height), options: [])
        for _ in 0..<600 {
            let r = rng.range(10, 260)
            ctx.setFillColor(NSColor(hue: rng.unit(), saturation: rng.range(0.2, 0.9), brightness: rng.range(0.3, 1),
                                     alpha: rng.range(0.2, 0.8)).cgColor)
            ctx.fillEllipse(in: CGRect(x: rng.range(0, CGFloat(width)), y: rng.range(0, CGFloat(height)), width: r, height: r * rng.range(0.5, 1.5)))
        }
        ctx.setLineWidth(1.5)
        for _ in 0..<1500 {
            ctx.setStrokeColor(CGColor(gray: rng.unit(), alpha: 0.6))
            let p = CGPoint(x: rng.range(0, CGFloat(width)), y: rng.range(0, CGFloat(height)))
            ctx.move(to: p)
            ctx.addLine(to: CGPoint(x: p.x + rng.range(-120, 120), y: p.y + rng.range(-120, 120)))
            ctx.strokePath()
        }
        let data = NSMutableData()
        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    private static func gradientPNG(width: Int, height: Int, hue: CGFloat) -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let a = NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor
        let b = NSColor(hue: hue + 0.15, saturation: 0.7, brightness: 0.7, alpha: 1).cgColor
        let g = CGGradient(colorsSpace: cs, colors: [a, b] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: width, y: height), options: [])
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: width / 3, y: height / 4, width: height / 2, height: height / 2))
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    private static let words = """
    sổ tay ghi chép bài học hôm nay chúng ta tìm hiểu về giải tích hàm số đạo hàm tích phân giới hạn \
    dãy số chuỗi hội tụ phân kỳ định lý ví dụ bài tập lời giải chứng minh nhận xét kết luận phương pháp \
    xấp xỉ sai số đồ thị biến thiên cực trị điểm uốn tiệm cận miền xác định tập giá trị liên tục khả vi
    """.split(separator: " ").map(String.init)
}

/// Bộ sinh số ngẫu nhiên tất định (SplitMix64) cho dữ liệu mẫu.
struct SampleRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * unit() }
    mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
