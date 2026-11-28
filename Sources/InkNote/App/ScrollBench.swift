#if DEBUG || INKNOTE_PROBE
import AppKit
import InkNoteCore
import QuartzCore

/// Chỉ trong bản debug (hoặc build với `-Xswiftc -DINKNOTE_PROBE`): đo độ mượt khi cuộn sổ PDF.
/// `INKNOTE_SCROLL_BENCH=<tệp kết quả .json>` + `INKNOTE_LIBRARY_ROOT=<thư viện thử>`: mở sổ nhiều trang nhất,
/// cuộn bằng display link theo kịch bản cố định (xuống, dừng, lên lại, xuống nhanh), ghi số liệu rồi thoát.
/// Số liệu: thời gian `PageCanvasView.draw` / `PagesContainerView.draw`, số lần vẽ mỗi lần trang xuất hiện,
/// số khung hình có trang thấy được mà chưa có bitmap (trắng) / chỉ có ảnh xem trước / chưa đủ nét,
/// khung hình trễ (hitch), và thời gian chờ + render của từng yêu cầu PDF.
@MainActor
enum ScrollBench {
    static let variable = "INKNOTE_SCROLL_BENCH"
    private static var started = false
    fileprivate(set) static var active = false

    // Ghi từ các hàm draw.
    private static var pageDrawMs: [Double] = []
    private static var containerDrawMs: [Double] = []
    private static var pageDraws = 0
    /// Bitmap nền mà lần vẽ gần nhất của trang đã dùng (0 = không có bitmap). Không có khoá = chưa vẽ lần nào.
    private static var lastBackground: [UUID: CGFloat] = [:]

    private static var dirtyFractions: [Double] = []
    fileprivate static var backgroundSwaps = 0

    static func pageDrew(_ id: UUID, ms: Double, background: CGFloat?, dirtyFraction: Double) {
        let previous = lastBackground[id]
        lastBackground[id] = background ?? 0
        guard active else { return }
        pageDrawMs.append(ms); pageDraws += 1; dirtyFractions.append(dirtyFraction)
        // Đổi bitmap nền giữa hai lần vẽ của cùng một view (trắng → xem trước → nét…) = một lần "nháy" thấy được.
        if let previous, abs(previous - (background ?? 0)) > 0.001 { backgroundSwaps += 1 }
    }

    static func pageViewRecycled(_ id: UUID) { lastBackground[id] = nil }

    static func containerDrew(ms: Double) {
        guard active else { return }
        containerDrawMs.append(ms)
    }

    struct Phase { let name: String; let direction: CGFloat; let speed: CGFloat; let duration: Double }
    static let phases: [Phase] = [
        Phase(name: "down 2500pt/s", direction: 1, speed: 2500, duration: 8),
        Phase(name: "pause", direction: 0, speed: 0, duration: 1),
        Phase(name: "back up 2500pt/s", direction: -1, speed: 2500, duration: 4),
        Phase(name: "pause", direction: 0, speed: 0, duration: 1),
        Phase(name: "down fast 6000pt/s", direction: 1, speed: 6000, duration: 4),
        Phase(name: "settle", direction: 0, speed: 0, duration: 1.5),
    ]

    /// Chạy trên tab đang chọn của cửa sổ đầu tiên.
    static func runIfRequested(manager: WindowManager) {
        guard let raw = ProcessInfo.processInfo.environment[variable], !raw.isEmpty, !started else { return }
        let library = manager.library   // sau khi biết có chạy: khởi động nền (đăng nhập máy) không nạp thư viện
        let root = ProcessInfo.processInfo.environment[LibraryStore.libraryRootVariable] ?? ""
        let usingRealLibrary = library.root.standardizedFileURL.path.contains("/Library/Application Support/InkNote")
        guard !root.trimmingCharacters(in: .whitespaces).isEmpty, !usingRealLibrary else {
            NSLog("scroll bench: bỏ qua vì thiếu \(LibraryStore.libraryRootVariable) (không chạy trên thư viện thật)")
            return
        }
        started = true
        let out = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        Task { @MainActor in
            var window: NSWindow?
            for _ in 0..<100 {
                window = manager.windows.first?.window
                if window != nil { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let window else { NSLog("scroll bench: không có cửa sổ"); NSApp.terminate(nil); return }
            window.setContentSize(NSSize(width: 1280, height: 800))
            window.center()
            try? await Task.sleep(for: .seconds(1))
            guard let nb = library.notebooks.filter({ $0.kind == .notebook }).max(by: { $0.pageCount < $1.pageCount }) else {
                NSLog("scroll bench: không có sổ"); NSApp.terminate(nil); return
            }
            guard let tab = manager.windows.first?.selectedTab else {
                NSLog("scroll bench: không có tab"); NSApp.terminate(nil); return
            }
            manager.open(nb.id, in: tab)
            try? await Task.sleep(for: .seconds(4))
            guard let editor = tab.editor, let sv = findScrollView(in: manager.windows.first?.selectedContentView),
                  let container = sv.documentView as? PagesContainerView else {
                NSLog("scroll bench: không tìm thấy canvas"); NSApp.terminate(nil); return
            }
            let runner = Runner(scrollView: sv, container: container, editor: editor, out: out, title: nb.title)
            runner.start()
            Self.runner = runner
        }
    }
    private static var runner: Runner?

    private static func findScrollView(in v: NSView?) -> NSScrollView? {
        guard let v else { return nil }
        if let sv = v as? NSScrollView, sv.documentView is PagesContainerView { return sv }
        for s in v.subviews { if let f = findScrollView(in: s) { return f } }
        return nil
    }

    fileprivate static func drainDraws() -> (page: [Double], container: [Double], draws: Int) {
        defer { pageDrawMs = []; containerDrawMs = []; pageDraws = 0; dirtyFractions = []; backgroundSwaps = 0 }
        return (pageDrawMs, containerDrawMs, pageDraws)
    }
    fileprivate static func background(of id: UUID) -> CGFloat? { lastBackground[id] }

    @MainActor
    private final class Runner: NSObject {
        let sv: NSScrollView, container: PagesContainerView, editor: NotebookEditor, out: URL, title: String
        var link: CADisplayLink?
        var phase = 0
        var phaseStart: CFTimeInterval = 0
        var last: CFTimeInterval = 0
        var y: CGFloat = 0
        let wheel = ProcessInfo.processInfo.environment["INKNOTE_SCROLL_BENCH_MODE"] == "wheel"
        var wheelSign: Int32 = -1
        var wheelSignChecked = false
        var t0 = 0.0
        var phaseTimes: [Double] = []
        // Số liệu theo khung hình
        var frames = 0, hitches = 0, dropped = 0
        var blankFrames = 0, previewFrames = 0, softFrames = 0
        var appearances = 0
        var visiblePrev = Set<Int>()
        var notSharpSince: [Int: Int] = [:]
        var framesToSharp: [Int] = []
        var frameMs: [Double] = []

        init(scrollView: NSScrollView, container: PagesContainerView, editor: NotebookEditor, out: URL, title: String) {
            sv = scrollView; self.container = container; self.editor = editor; self.out = out; self.title = title
        }

        func start() {
            y = sv.contentView.bounds.origin.y
            _ = RenderProbe.drain()
            RenderProbe.enabled = true
            _ = ScrollBench.drainDraws()
            ScrollBench.active = true
            t0 = RenderProbe.now()
            let l = sv.displayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }

        @objc func tick(_ l: CADisplayLink) {
            let now = l.timestamp
            if last == 0 { last = now; phaseStart = now; phaseTimes.append(RenderProbe.now()); return }
            let dt = now - last
            last = now
            let period = max(l.targetTimestamp - l.timestamp, 1.0 / 240)
            frames += 1
            frameMs.append(dt * 1000)
            if dt > period * 1.5 { hitches += 1; dropped += max(0, Int((dt / period).rounded()) - 1) }
            classifyVisible()

            var p = ScrollBench.phases[phase]
            if now - phaseStart >= p.duration {
                phase += 1
                phaseStart = now
                phaseTimes.append(RenderProbe.now())
                if phase >= ScrollBench.phases.count { zoomCheck(); return }
                p = ScrollBench.phases[phase]
            }
            guard p.direction != 0 else { return }
            let clip = sv.contentView
            if wheel {
                // Sự kiện cuộn thật (đơn vị pixel) qua NSScrollView.scrollWheel, như bàn di chuột.
                let before = clip.bounds.origin.y
                let delta = Int32((p.speed * CGFloat(dt)).rounded()) * wheelSign * Int32(p.direction)
                if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0),
                   let ev = NSEvent(cgEvent: cg) {
                    sv.scrollWheel(with: ev)
                }
                let moved = clip.bounds.origin.y - before
                if !wheelSignChecked, moved != 0 { wheelSignChecked = true; if (moved > 0) != (p.direction > 0) { wheelSign = -wheelSign } }
                return
            }
            let mag = max(sv.magnification, 0.01)
            y += p.direction * p.speed * CGFloat(dt) / mag
            let maxY = max(0, container.frame.height - clip.bounds.height)
            y = min(max(y, 0), maxY)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            sv.reflectScrolledClipView(clip)
        }

        /// Trạng thái hiển thị của khung vừa vẽ (gọi TRƯỚC khi cuộn tiếp).
        private func classifyVisible() {
            let visible = sv.contentView.bounds
            let needed = max(sv.magnification, 0.01) * (sv.window?.backingScaleFactor ?? 2)
            let pages = editor.notebook.pages
            var now = Set<Int>()
            var blank = false, preview = false, soft = false
            for (i, f) in container.pageFrames.enumerated() where f.intersects(visible) {
                guard f.intersection(visible).height > 20, pages.indices.contains(i) else { continue }
                now.insert(i)
                if !visiblePrev.contains(i) { notSharpSince[i] = frames }
                guard case .pdf = pages[i].background else { continue }
                var sharp = false
                switch ScrollBench.background(of: pages[i].id) {
                case nil, 0: blank = true
                case let s? where s <= 0.26: preview = true
                case let s? where s < needed * 0.8: soft = true
                default: sharp = true
                }
                if sharp, let since = notSharpSince.removeValue(forKey: i) { framesToSharp.append(frames - since) }
            }
            // Trang ra khỏi khung nhìn khi chưa kịp nét: tính số khung nó đã hiện (giá trị bị chặn dưới).
            for i in visiblePrev.subtracting(now) { if let since = notSharpSince.removeValue(forKey: i) { framesToSharp.append(frames - since) } }
            appearances += now.subtracting(visiblePrev).count
            visiblePrev = now
            if blank { blankFrames += 1 } else if preview { previewFrames += 1 } else if soft { softFrames += 1 }
        }

        /// Sau khi cuộn: phóng to hai nấc (×1.25²) rồi chờ yên; ghi mật độ bitmap kém nhất đang hiện so với mức cần.
        private var zoomResult: (needed: Double, shown: Double)?
        private func zoomCheck() {
            link?.invalidate(); link = nil
            editor.commands.send(.zoomIn)
            editor.commands.send(.zoomIn)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                let visible = sv.contentView.bounds
                let needed = Double(max(sv.magnification, 0.01) * (sv.window?.backingScaleFactor ?? 2))
                var shown = Double.greatestFiniteMagnitude
                let pages = editor.notebook.pages
                for (i, f) in container.pageFrames.enumerated() where f.intersects(visible) && pages.indices.contains(i) {
                    guard case .pdf = pages[i].background else { continue }
                    shown = min(shown, Double(ScrollBench.background(of: pages[i].id) ?? 0))
                }
                zoomResult = (needed, shown == .greatestFiniteMagnitude ? 0 : shown)
                finish()
            }
        }

        private func finish() {
            link?.invalidate(); link = nil
            ScrollBench.active = false
            RenderProbe.enabled = false
            let dirty = ScrollBench.dirtyFractions
            let swaps = ScrollBench.backgroundSwaps
            let draws = ScrollBench.drainDraws()
            let events = RenderProbe.drain()
            func pct(_ a: [Double], _ p: Double) -> Double {
                guard !a.isEmpty else { return 0 }
                let s = a.sorted(); return s[min(s.count - 1, Int((Double(s.count - 1) * p).rounded()))]
            }
            func r(_ x: Double) -> Double { (x * 100).rounded() / 100 }
            var perPhase: [[String: Any]] = []
            for (i, ph) in ScrollBench.phases.enumerated() where i + 1 < phaseTimes.count {
                let ev = events.filter { $0.at >= phaseTimes[i] && $0.at < phaseTimes[i + 1] }
                perPhase.append(["phase": ph.name,
                                 "renders": ev.filter { $0.bucket > 0.25 && $0.priority != .thumbnail }.count,
                                 "previewRenders": ev.filter { $0.bucket <= 0.25 }.count,
                                 "thumbnailRenders": ev.filter { $0.priority == .thumbnail }.count])
            }
            let vis = events.filter { $0.priority == .visible && $0.bucket > 0.25 }
            let pre = events.filter { $0.priority == .prefetch && $0.bucket > 0.25 }
            var buckets: [String: Int] = [:]
            for e in events where e.priority != .thumbnail { buckets["\(e.bucket)", default: 0] += 1 }
            let result: [String: Any] = [
                "notebook": title, "mode": wheel ? "wheel" : "clip",
                "pages": editor.notebook.pages.count,
                "magnification": r(Double(sv.magnification)),
                "backingScale": Double(sv.window?.backingScaleFactor ?? 0),
                "frames": frames, "hitches": hitches, "droppedFrames": dropped,
                "frameMsP50": r(pct(frameMs, 0.5)), "frameMsP95": r(pct(frameMs, 0.95)), "frameMsMax": r(frameMs.max() ?? 0),
                "framesBlankVisiblePage": blankFrames, "framesPreviewOnly": previewFrames, "framesSoft": softFrames,
                "pageAppearances": appearances, "pageDraws": draws.draws,
                "backgroundSwaps": swaps,
                "swapsPerAppearance": appearances > 0 ? r(Double(swaps) / Double(appearances)) : 0,
                "framesToSharpP50": r(pct(framesToSharp.map(Double.init), 0.5)),
                "framesToSharpP95": r(pct(framesToSharp.map(Double.init), 0.95)),
                "framesToSharpMax": framesToSharp.max() ?? 0,
                "appearancesSharpImmediately": framesToSharp.filter { $0 == 0 }.count,
                "drawsPerAppearance": appearances > 0 ? r(Double(draws.draws) / Double(appearances)) : 0,
                "pageDrawMsP50": r(pct(draws.page, 0.5)), "pageDrawMsP95": r(pct(draws.page, 0.95)),
                "pageDrawMsMax": r(draws.page.max() ?? 0), "pageDrawMsTotal": r(draws.page.reduce(0, +)),
                "pageDrawDirtyFractionMean": r(dirty.isEmpty ? 0 : dirty.reduce(0, +) / Double(dirty.count)),
                "containerDraws": draws.container.count, "containerDrawMsP95": r(pct(draws.container, 0.95)),
                "containerDrawMsMax": r(draws.container.max() ?? 0),
                "visibleRenders": vis.count, "visibleWaitMsP50": r(pct(vis.map(\.waitMs), 0.5)),
                "visibleWaitMsP95": r(pct(vis.map(\.waitMs), 0.95)),
                "prefetchRenders": pre.count,
                "renderMsP50": r(pct((vis + pre).map(\.renderMs), 0.5)), "renderMsP95": r(pct((vis + pre).map(\.renderMs), 0.95)),
                "bucketsRendered": buckets,
                "zoomRestNeeded": r(zoomResult?.needed ?? 0), "zoomRestShown": r(zoomResult?.shown ?? 0),
                "phases": perPhase,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: out)
            }
            NSLog("scroll bench: xong → \(out.path)")
            NSApp.terminate(nil)
        }
    }
}
#endif
