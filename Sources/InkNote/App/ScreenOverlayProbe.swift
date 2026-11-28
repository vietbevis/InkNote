#if DEBUG
import AppKit
import InkNoteCore

/// Chỉ trong bản debug: `INKNOTE_OVERLAY_PROBE=<tệp kết quả .json>` + `INKNOTE_LIBRARY_ROOT=<thư viện thử>` (không bao
/// giờ thư viện thật): bật lớp vẽ màn hình, vẽ một nét bằng sự kiện chuột giả, đổi Vẽ ↔ Dùng máy, hoàn tác qua panel,
/// tắt rồi bật lại; ghi `tên kiểm tra: true/false` theo thứ tự rồi thoát. Thiếu thư viện thử → `{"refused":true}`.
@MainActor
enum ScreenOverlayProbe {
    static let variable = "INKNOTE_OVERLAY_PROBE"

    static func runIfRequested(manager: WindowManager) {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env[variable], !raw.isEmpty else { return }
        let out = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        let rootEnv = env[LibraryStore.libraryRootVariable] ?? ""
        guard !rootEnv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !LibraryStore.isUserLibrary(manager.library.root) else {
            write("{\"refused\":true}", to: out)
            NSApp.terminate(nil)
            return
        }
        ScreenOverlayController.suppressAlerts = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            var results: [(String, Bool)] = []
            await run(into: &results, shots: out.deletingLastPathComponent().appendingPathComponent("toolbar-shots"))
            let body = results.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",")
            write("{\(body)}", to: out)
            ScreenOverlayController.shared.request(.off)
            try? await Task.sleep(for: .milliseconds(200))
            NSApp.terminate(nil)
        }
    }

    private static func run(into results: inout [(String, Bool)], shots: URL) async {
        let c = ScreenOverlayController.shared

        // Bật: Vẽ, một panel hiện cho mỗi màn hình, panel nhận chuột.
        c.toggle()
        await c.openTask?.value
        try? await Task.sleep(for: .milliseconds(400))
        guard let editor = c.editor, let panel = c.panels.first else {
            results.append(("turnsOnInDraw", false))
            if let e = c.lastError { NSLog("ScreenOverlayProbe: \(e)") }
            return
        }
        results.append(("turnsOnInDraw", c.mode == .draw && c.panels.count == NSScreen.screens.count
            && c.panels.allSatisfy { $0.isVisible && !$0.ignoresMouseEvents }))

        // Vẽ một nét Bút bi bằng sự kiện chuột giả trên panel đầu tiên.
        editor.select(.pen(.ballpoint))
        let start = NSPoint(x: 240, y: 240)
        let step = CGVector(dx: 14, dy: 9)
        func event(_ type: NSEvent.EventType, _ i: Int) -> NSEvent? {
            NSEvent.mouseEvent(with: type,
                               location: NSPoint(x: start.x + step.dx * CGFloat(i), y: start.y + step.dy * CGFloat(i)),
                               modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: i,
                               clickCount: 1, pressure: 1)
        }
        if let down = event(.leftMouseDown, 0) { panel.canvas.mouseDown(with: down) }
        for i in 1...10 { if let drag = event(.leftMouseDragged, i) { panel.canvas.mouseDragged(with: drag) } }
        if let up = event(.leftMouseUp, 10) { panel.canvas.mouseUp(with: up) }
        panel.canvas.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(400))
        let strokes = { editor.page(panel.pageID)?.strokes.count ?? -1 }
        results.append(("drawsStroke", strokes() == 1 && notBlank(panel, around: start, step: step)))

        // ⌃⌥D: Dùng máy — Cuộn, chuột xuyên qua mọi panel, không panel nào là key.
        c.toggle()
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("useComputerPassesThrough", c.mode == .useComputer && editor.tool == .hand
            && c.panels.allSatisfy { $0.ignoresMouseEvents && !$0.isKeyWindow }))

        // ⌃⌥D lần nữa: về Vẽ với đúng Bút bi.
        c.toggle()
        try? await Task.sleep(for: .milliseconds(200))
        results.append(("toolRestored", c.mode == .draw && editor.tool == .pen && editor.penStyle == .ballpoint))

        // Chọn Cuộn trên thanh công cụ = Dùng máy; chọn công cụ khác = Vẽ.
        editor.select(.tool(.hand))
        let afterHand = c.mode
        editor.select(.tool(.lasso))
        results.append(("railSelectSwitchesMode", afterHand == .useComputer && c.mode == .draw))

        // Thanh công cụ nổi: hiện khi bật; ở Dùng máy vẫn nhận chuột và ngắn hơn; ở Vẽ có thanh công cụ của editor,
        // một hàng ngang.
        var toolbarVisibleWhenOn = false
        let bar = c.toolbarPanel
        try? await Task.sleep(for: .milliseconds(200))
        let drawWidth = bar?.frame.width ?? 0
        let drawVisible = bar?.isVisible == true
        let railWidth: CGFloat = 10 * 32
        var shown = false
        if let bar {
            bar.displayIfNeeded()
            if let img = WindowImage.capture(windowNumber: bar.windowNumber) { shown = !WindowImage.isBlank(img) }
        }
        results.append(("toolbarShowsEditorRail", shown && drawWidth >= railWidth
            && (bar?.frame.height ?? .infinity) <= ScreenOverlayToolbar.rowHeight + 1))

        // Đổi qua từng công cụ (trừ Cuộn): góc trên-trái và chiều cao thanh không đổi; chỉ chiều rộng co giãn.
        var stable = bar != nil
        if let bar {
            let topLeft = NSPoint(x: bar.frame.minX, y: bar.frame.maxY)
            let height = bar.frame.height
            try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
            for (i, item) in (RailItem.pens + RailItem.tools).enumerated() where item != .tool(.hand) {
                editor.select(item)
                try? await Task.sleep(for: .milliseconds(250))
                bar.displayIfNeeded()
                if let img = WindowImage.capture(windowNumber: bar.windowNumber) {
                    savePNG(img, to: shots.appendingPathComponent("toolbar-\(i).png"))
                }
                let tl = NSPoint(x: bar.frame.minX, y: bar.frame.maxY)
                if abs(tl.x - topLeft.x) > 0.5 || abs(tl.y - topLeft.y) > 0.5 || abs(bar.frame.height - height) > 0.5 {
                    NSLog("ScreenOverlayProbe: toolbar moved at \(item): \(bar.frame)")
                    stable = false
                }
            }
            editor.select(.tool(.lasso))
            try? await Task.sleep(for: .milliseconds(200))
        }
        results.append(("toolbarStableAcrossTools", stable))

        // Trong lúc chuyển (chụp liên tục ngay sau khi chọn): phần đầu thanh không được xê dịch dù chỉ một khung hình.
        var still = bar != nil
        if let bar {
            let scale = bar.backingScaleFactor
            let crop = CGRect(x: 0, y: 0, width: 120 * scale, height: bar.frame.height * scale)
            bar.displayIfNeeded()
            let reference = WindowImage.capture(windowNumber: bar.windowNumber).flatMap { $0.cropping(to: crop) }
            let order: [RailItem] = [.tool(.eraser), .tool(.text), .tool(.eraser), .pen(.ballpoint), .tool(.text),
                                     .tool(.lasso), .tool(.shape), .tool(.text), .pen(.fountain)]
            for item in order {
                editor.select(item)
                for frame in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(4))
                    guard let ref = reference, let img = WindowImage.capture(windowNumber: bar.windowNumber),
                          let part = img.cropping(to: crop) else { continue }
                    if differs(ref, part) {
                        NSLog("ScreenOverlayProbe: header moved switching to \(item) at frame \(frame), window \(bar.frame)")
                        savePNG(img, to: shots.appendingPathComponent("jump-\(item)-\(frame).png"))
                        still = false
                    }
                }
            }
            editor.select(.tool(.lasso))
            try? await Task.sleep(for: .milliseconds(200))
        }
        results.append(("toolbarStillWhileSwitching", still))

        editor.select(.tool(.hand))
        try? await Task.sleep(for: .milliseconds(300))
        let useVisible = c.toolbarPanel?.isVisible == true
        let useWidth = c.toolbarPanel?.frame.width ?? .infinity
        results.append(("toolbarClickableInUseComputer", c.mode == .useComputer && useVisible
            && c.toolbarPanel?.ignoresMouseEvents == false && useWidth < drawWidth))
        c.request(.draw)
        try? await Task.sleep(for: .milliseconds(200))
        results.append(("headerSwitchDraws", c.mode == .draw && editor.tool == .lasso))
        toolbarVisibleWhenOn = drawVisible && useVisible

        // ⌘Z / ⇧⌘Z gửi thẳng vào panel.
        let undone = panel.performKeyEquivalent(with: key("z", mods: .command)) && strokes() == 0
        let redone = panel.performKeyEquivalent(with: key("Z", mods: [.command, .shift])) && strokes() == 1
        results.append(("undoViaPanel", undone && redone))

        // Tắt: không còn panel hiện; bật lại: nét vẫn còn.
        c.request(.off)
        try? await Task.sleep(for: .milliseconds(200))
        let hidden = c.mode == .off && !c.panels.contains { $0.isVisible }
        let barHidden = c.toolbarPanel?.isVisible == false
        c.toggle()
        await c.openTask?.value
        try? await Task.sleep(for: .milliseconds(200))
        results.append(("toolbarVisibleWhenOn", toolbarVisibleWhenOn && barHidden))
        results.append(("offKeepsDrawings", hidden && c.mode == .draw && strokes() == 1))
    }

    private static func key(_ chars: String, mods: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 6)!
    }

    /// Chụp một ô nhỏ quanh giữa nét (ô nhỏ để nét mảnh không biến mất khi thu về 16×16 trong `isBlank`).
    private static func notBlank(_ panel: ScreenOverlayPanel, around start: NSPoint, step: CGVector) -> Bool {
        let mid = NSPoint(x: start.x + step.dx * 5, y: start.y + step.dy * 5)
        let onScreen = panel.convertPoint(toScreen: mid)
        let mainHeight = NSScreen.screens.first?.frame.height ?? panel.frame.height
        let rect = CGRect(x: onScreen.x - 20, y: mainHeight - onScreen.y - 20, width: 40, height: 40)
        guard let image = WindowImage.capture(windowNumber: panel.windowNumber, rect: rect) else { return false }
        return !WindowImage.isBlank(image)
    }

    /// Hai ảnh cùng cỡ khác nhau rõ (trung bình chênh mỗi kênh > 6 / 255)?
    private static func differs(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height else { return true }
        func pixels(_ i: CGImage) -> [UInt8] {
            var px = [UInt8](repeating: 0, count: i.width * i.height * 4)
            if let ctx = CGContext(data: &px, width: i.width, height: i.height, bitsPerComponent: 8,
                                   bytesPerRow: i.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
            }
            return px
        }
        let pa = pixels(a), pb = pixels(b)
        var total = 0
        for k in 0..<pa.count { total += abs(Int(pa[k]) - Int(pb[k])) }
        return Double(total) / Double(pa.count) > 6
    }

    private static func savePNG(_ image: CGImage, to url: URL) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func write(_ json: String, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(json.utf8).write(to: url, options: .atomic)
    }
}
#endif
