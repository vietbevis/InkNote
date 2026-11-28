#if DEBUG || INKNOTE_PROBE
import AppKit
import InkNoteCore
import QuartzCore

/// Chỉ trong bản debug (hoặc build với `-Xswiftc -DINKNOTE_PROBE`): đo độ mượt khi kéo (pan) bảng trắng.
/// `INKNOTE_BOARD_BENCH=<tệp kết quả .json>` + `INKNOTE_LIBRARY_ROOT=<thư viện thử>` (không bao giờ thư viện thật):
/// mở bảng "Bảng đo pan" (chưa có thì sinh vào thư viện thử: ~25k nét, 10 ảnh JPEG 12 MP, chữ), pan bằng display link
/// theo kịch bản cố định (nhiều hướng, 1500 / 4000 pt/s, dừng, đổi độ phóng), ghi số liệu rồi thoát.
/// `INKNOTE_BOARD_BENCH_SIZE=WxH`: cỡ vùng nội dung cửa sổ (mặc định 1600x1000).
/// Mỗi khung hình: phân loại các ô tile phủ khung nhìn — tile (mới/cũ), chỉ có ảnh thay thế, trống (chỉ giấy;
/// "trống có nội dung" = nháy trắng thật sự) — cùng thời gian `WhiteboardView.draw` và khung hình trễ.
@MainActor
enum BoardPanBench {
    static let variable = "INKNOTE_BOARD_BENCH"
    private static var started = false
    fileprivate static var active = false
    fileprivate static var drawMs: [Double] = []
    fileprivate static var drawFractions: [Double] = []

    fileprivate static var updateMs: [Double] = []
    static func updatedTiles(ms: Double) {
        guard active else { return }
        updateMs.append(ms)
    }

    static func drew(ms: Double, fraction: Double) {
        guard active else { return }
        drawMs.append(ms); drawFractions.append(fraction)
    }

    struct Phase {
        let name: String
        /// Hướng di chuyển của khung nhìn trong thế giới (đã chuẩn hoá); (0,0) = đứng yên.
        let direction: CGVector
        /// pt màn hình / giây.
        let speed: CGFloat
        let duration: Double
        /// Đổi độ phóng ở đầu pha (nhảy một lần).
        var zoom: CGFloat? = nil
        /// Phóng/thu dần tới mức này trong suốt pha (như pinch), quanh giữa khung nhìn.
        var pinchTo: CGFloat? = nil
    }

    static let phases: [Phase] = {
        let d = 1 / CGFloat(2).squareRoot()
        return [
            Phase(name: "right 1500", direction: CGVector(dx: 1, dy: 0), speed: 1500, duration: 3),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "down 1500", direction: CGVector(dx: 0, dy: 1), speed: 1500, duration: 2),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "left 4000", direction: CGVector(dx: -1, dy: 0), speed: 4000, duration: 2),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "up 4000", direction: CGVector(dx: 0, dy: -1), speed: 4000, duration: 1.5),
            Phase(name: "diag 4000", direction: CGVector(dx: d, dy: d), speed: 4000, duration: 1.5),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "flick left 8000", direction: CGVector(dx: -1, dy: 0), speed: 8000, duration: 0.8),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "flick right 8000", direction: CGVector(dx: 1, dy: 0), speed: 8000, duration: 0.8),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "zoom 1.7 settle", direction: .zero, speed: 0, duration: 1.5, zoom: 1.7),
            Phase(name: "right 1500 z1.7", direction: CGVector(dx: 1, dy: 0), speed: 1500, duration: 2),
            Phase(name: "left 4000 z1.7", direction: CGVector(dx: -1, dy: 0), speed: 4000, duration: 2),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "pinch out to 0.4", direction: .zero, speed: 0, duration: 1.2, pinchTo: 0.4),
            Phase(name: "right 2500 z0.4", direction: CGVector(dx: 1, dy: 0), speed: 2500, duration: 1),
            Phase(name: "pinch in to 1.0", direction: .zero, speed: 0, duration: 0.8, pinchTo: 1.0),
            Phase(name: "pause", direction: .zero, speed: 0, duration: 0.8),
            Phase(name: "zoom jump 0.45", direction: .zero, speed: 0, duration: 1.5, zoom: 0.45),
            Phase(name: "left 2500 z0.45", direction: CGVector(dx: -1, dy: 0), speed: 2500, duration: 1.5),
            Phase(name: "up 2500 z0.45", direction: CGVector(dx: 0, dy: -1), speed: 2500, duration: 1),
            Phase(name: "settle", direction: .zero, speed: 0, duration: 1),
        ]
    }()

    /// Chạy trên tab đang chọn của cửa sổ đầu tiên.
    static func runIfRequested(manager: WindowManager) {
        guard let raw = ProcessInfo.processInfo.environment[variable], !raw.isEmpty, !started else { return }
        let library = manager.library   // sau khi biết có chạy: khởi động nền (đăng nhập máy) không nạp thư viện
        let root = ProcessInfo.processInfo.environment[LibraryStore.libraryRootVariable] ?? ""
        let usingRealLibrary = library.root.standardizedFileURL.path.contains("/Library/Application Support/InkNote")
        guard !root.trimmingCharacters(in: .whitespaces).isEmpty, !usingRealLibrary else {
            NSLog("board bench: bỏ qua vì thiếu \(LibraryStore.libraryRootVariable) (không chạy trên thư viện thật)")
            return
        }
        started = true
        let out = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        var size = NSSize(width: 1600, height: 1000)
        if let s = ProcessInfo.processInfo.environment["INKNOTE_BOARD_BENCH_SIZE"]?.split(separator: "x"),
           s.count == 2, let w = Double(s[0]), let h = Double(s[1]) { size = NSSize(width: w, height: h) }
        Task { @MainActor in await run(manager: manager, out: out, size: size) }
    }

    private static func run(manager: WindowManager, out: URL, size: NSSize) async {
        let library = manager.library
        do {
            var window: NSWindow?
            for _ in 0..<100 {
                window = manager.windows.first?.window
                if window != nil { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let window else { NSLog("board bench: không có cửa sổ"); NSApp.terminate(nil); return }
            window.setContentSize(size)
            window.center()
            if !library.notebooks.contains(where: { $0.kind == .whiteboard && $0.title == SampleLibrary.panBenchTitle }) {
                do { try SampleLibrary.generatePanBenchBoard(at: library.root) } catch {
                    NSLog("board bench: sinh bảng thất bại \(error)"); NSApp.terminate(nil); return
                }
                library.reload()
            }
            guard let nb = library.notebooks.first(where: { $0.kind == .whiteboard && $0.title == SampleLibrary.panBenchTitle }) else {
                NSLog("board bench: không có bảng"); NSApp.terminate(nil); return
            }
            try? await Task.sleep(for: .seconds(1))
            guard let tab = manager.windows.first?.selectedTab else {
                NSLog("board bench: không có tab"); NSApp.terminate(nil); return
            }
            manager.open(nb.id, in: tab)
            var wb: WhiteboardView?
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                wb = find(in: manager.windows.first?.selectedContentView)
                if wb != nil { break }
            }
            guard let wb, let editor = tab.editor else { NSLog("board bench: không thấy bảng trắng"); NSApp.terminate(nil); return }
            // Camera cố định (lần chạy trước có thể đã lưu camera khác): zoom 1, gốc thế giới ở giữa khung nhìn.
            wb.debugCenter(.zero, zoom: 1)
            try? await Task.sleep(for: .seconds(4))   // tile ban đầu render xong
            let runner = Runner(view: wb, editor: editor, out: out, title: nb.title)
            Self.runner = runner
            runner.start()
        }
    }
    private static var runner: Runner?

    private static func find(in v: NSView?) -> WhiteboardView? {
        guard let v else { return nil }
        if let w = v as? WhiteboardView { return w }
        for s in v.subviews { if let f = find(in: s) { return f } }
        return nil
    }

    fileprivate static func drainDraws() -> (ms: [Double], fractions: [Double]) {
        defer { drawMs = []; drawFractions = [] }
        return (drawMs, drawFractions)
    }

    @MainActor
    private final class Runner: NSObject {
        let view: WhiteboardView, editor: NotebookEditor, out: URL, title: String
        var link: CADisplayLink?
        var phase = 0
        var phaseStart: CFTimeInterval = 0
        var last: CFTimeInterval = 0
        var phaseTimes: [Double] = []

        final class Stats {
            var frames = 0, hitches = 0, dropped = 0
            var framesWithBlank = 0, framesWithBlankContent = 0, framesWithPlaceholder = 0
            var slotFrames = 0, freshSlots = 0, staleSlots = 0, placeholderSlots = 0, blankSlots = 0, blankContentSlots = 0
            var frameMs: [Double] = []
            var drawMs: [Double] = []
            var drawFractions: [Double] = []
        }
        var perPhase: [Stats] = (0..<BoardPanBench.phases.count).map { _ in Stats() }
        let total = Stats()
        /// Thời gian chính bench dùng để phân loại ô mỗi khung (chi phí đo, không phải của app).
        var coverageMs: [Double] = []
        /// Khoảng thời gian main thread không trả về runloop (khung trễ) — ghi kèm pha để định vị.
        var stalls: [[String: Any]] = []

        init(view: WhiteboardView, editor: NotebookEditor, out: URL, title: String) {
            self.view = view; self.editor = editor; self.out = out; self.title = title
        }

        func start() {
            _ = TileProbe.drain()
            TileProbe.enabled = true
            _ = BoardPanBench.drainDraws()
            BoardPanBench.active = true
            let l = view.displayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }

        @objc func tick(_ l: CADisplayLink) {
            let now = l.timestamp
            if last == 0 {
                last = now; phaseStart = now; phaseTimes.append(RenderProbe.now())
                beginPhase(0)
                return
            }
            let dt = now - last
            last = now
            let period = max(l.targetTimestamp - l.timestamp, 1.0 / 240)
            // Khung vừa hiển thị thuộc pha hiện tại.
            record(dt: dt, period: period, into: perPhase[phase])
            record(dt: dt, period: period, into: total, countDraws: false)

            var p = BoardPanBench.phases[phase]
            if now - phaseStart >= p.duration {
                phase += 1
                phaseStart = now
                phaseTimes.append(RenderProbe.now())
                if phase >= BoardPanBench.phases.count { finish(); return }
                beginPhase(phase)
                p = BoardPanBench.phases[phase]
            }
            if let target = p.pinchTo {
                let f = min(1, (now - phaseStart) / p.duration)
                view.debugZoom(to: pinchStart * pow(target / pinchStart, CGFloat(f)))
            }
            guard p.speed > 0 else { return }
            let s = p.speed * CGFloat(dt)
            // Khung nhìn đi theo `direction` → nội dung trôi ngược lại.
            view.debugPan(by: CGSize(width: -p.direction.dx * s, height: -p.direction.dy * s))
        }

        var pinchStart: CGFloat = 1

        private func beginPhase(_ i: Int) {
            pinchStart = view.debugCamera.zoom
            if let z = BoardPanBench.phases[i].zoom {
                NSLog("board bench: phase \(BoardPanBench.phases[i].name)")
                view.debugZoom(to: z)
            }
        }

        private func record(dt: Double, period: Double, into st: Stats, countDraws: Bool = true) {
            st.frames += 1
            st.frameMs.append(dt * 1000)
            if dt > period * 1.5 {
                st.hitches += 1; st.dropped += max(0, Int((dt / period).rounded()) - 1)
                if countDraws { stalls.append(["phase": BoardPanBench.phases[phase].name, "ms": (dt * 10000).rounded() / 10]) }
            }
            let c0 = RenderProbe.now()
            let c = view.debugTileCoverage()
            coverageMs.append(RenderProbe.now() - c0)
            st.slotFrames += c.fresh + c.stale + c.placeholder + c.blank
            st.freshSlots += c.fresh; st.staleSlots += c.stale
            st.placeholderSlots += c.placeholder; st.blankSlots += c.blank; st.blankContentSlots += c.blankWithContent
            if c.blank > 0 { st.framesWithBlank += 1 }
            if c.blankWithContent > 0 { st.framesWithBlankContent += 1 }
            if c.placeholder > 0 { st.framesWithPlaceholder += 1 }
            if countDraws {
                let d = BoardPanBench.drainDraws()
                st.drawMs += d.ms; st.drawFractions += d.fractions
                total.drawMs += d.ms; total.drawFractions += d.fractions
            }
        }

        private func finish() {
            link?.invalidate(); link = nil
            BoardPanBench.active = false
            TileProbe.enabled = false
            let probe = TileProbe.drain()
            func pct(_ a: [Double], _ p: Double) -> Double {
                guard !a.isEmpty else { return 0 }
                let s = a.sorted(); return s[min(s.count - 1, Int((Double(s.count - 1) * p).rounded()))]
            }
            func r(_ x: Double) -> Double { (x * 100).rounded() / 100 }
            func summary(_ st: Stats) -> [String: Any] {
                [
                    "frames": st.frames, "hitches": st.hitches, "droppedFrames": st.dropped,
                    "frameMsP50": r(pct(st.frameMs, 0.5)), "frameMsP95": r(pct(st.frameMs, 0.95)), "frameMsMax": r(st.frameMs.max() ?? 0),
                    "framesWithBlank": st.framesWithBlank, "framesWithBlankContent": st.framesWithBlankContent,
                    "framesWithPlaceholder": st.framesWithPlaceholder,
                    "slotFrames": st.slotFrames, "freshSlots": st.freshSlots, "staleSlots": st.staleSlots,
                    "placeholderSlots": st.placeholderSlots, "blankSlots": st.blankSlots, "blankContentSlots": st.blankContentSlots,
                    "draws": st.drawMs.count,
                    "drawMsP50": r(pct(st.drawMs, 0.5)), "drawMsP95": r(pct(st.drawMs, 0.95)), "drawMsMax": r(st.drawMs.max() ?? 0),
                    "drawDirtyFractionMean": r(st.drawFractions.isEmpty ? 0 : st.drawFractions.reduce(0, +) / Double(st.drawFractions.count)),
                ]
            }
            var phasesOut: [[String: Any]] = []
            for (i, ph) in BoardPanBench.phases.enumerated() where i + 1 < phaseTimes.count {
                var s = summary(perPhase[i])
                s["phase"] = ph.name
                let ev = probe.events.filter { $0.at >= phaseTimes[i] && $0.at < phaseTimes[i + 1] }
                s["tileRenders"] = ev.count
                s["tileWaitMsP95"] = r(pct(ev.map(\.waitMs), 0.95))
                phasesOut.append(s)
            }
            // Tile có ảnh (khung ảnh giao tile) vs không.
            let imageFrames = editor.notebook.pages.first?.elements.compactMap { el -> CGRect? in
                if case .image = el.content { return el.frame }; return nil
            } ?? []
            let withImage = probe.events.filter { e in imageFrames.contains { $0.intersects(TileMath.worldRect(of: e.key)) } }
            let noImage = probe.events.filter { e in !imageFrames.contains { $0.intersects(TileMath.worldRect(of: e.key)) } }
            var levels: [String: Int] = [:]
            for e in probe.events { levels["\(e.key.level)", default: 0] += 1 }
            var result: [String: Any] = summary(total)
            result["board"] = title
            result["backingScale"] = Double(view.window?.backingScaleFactor ?? 0)
            result["viewSize"] = "\(Int(view.bounds.width))x\(Int(view.bounds.height))"
            result["cpuCount"] = ProcessInfo.processInfo.activeProcessorCount
            result["updateTilesCalls"] = BoardPanBench.updateMs.count
            result["updateTilesMsP50"] = r(pct(BoardPanBench.updateMs, 0.5))
            result["updateTilesMsP95"] = r(pct(BoardPanBench.updateMs, 0.95))
            result["updateTilesMsMax"] = r(BoardPanBench.updateMs.max() ?? 0)
            result["benchCoverageMsP95"] = r(pct(coverageMs, 0.95))
            result["benchCoverageMsMax"] = r(coverageMs.max() ?? 0)
            result["stalls"] = stalls
            result["tileRenders"] = probe.events.count
            result["tileCancels"] = probe.cancels
            result["tileRenderMsP50"] = r(pct(probe.events.map(\.renderMs), 0.5))
            result["tileRenderMsP95"] = r(pct(probe.events.map(\.renderMs), 0.95))
            result["tileRenderMsMax"] = r(probe.events.map(\.renderMs).max() ?? 0)
            result["tileWaitMsP50"] = r(pct(probe.events.map(\.waitMs), 0.5))
            result["tileWaitMsP95"] = r(pct(probe.events.map(\.waitMs), 0.95))
            result["imageTileRenders"] = withImage.count
            result["imageTileRenderMsP50"] = r(pct(withImage.map(\.renderMs), 0.5))
            result["imageTileRenderMsP95"] = r(pct(withImage.map(\.renderMs), 0.95))
            result["imageTileRenderMsMax"] = r(withImage.map(\.renderMs).max() ?? 0)
            result["plainTileRenderMsP50"] = r(pct(noImage.map(\.renderMs), 0.5))
            result["plainTileRenderMsP95"] = r(pct(noImage.map(\.renderMs), 0.95))
            result["tileRendersByLevel"] = levels
            result["phases"] = phasesOut
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: out)
            }
            NSLog("board bench: xong → \(out.path)")
            NSApp.terminate(nil)
        }
    }
}

#endif
