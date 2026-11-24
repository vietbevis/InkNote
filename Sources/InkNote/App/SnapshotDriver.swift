#if DEBUG
import AppKit
import InkNoteCore
import SwiftUI

/// Chỉ trong bản debug: tự chụp cửa sổ của chính app để kiểm tra giao diện (không cần quyền Ghi màn hình).
/// `INKNOTE_SNAPSHOT_DIR=<thư mục>` (+ `INKNOTE_LIBRARY_ROOT`, `INKNOTE_SNAPSHOT_APPEARANCE=dark|light`):
/// chụp thư viện → mở sổ tay đầu tiên → mở bảng trắng đầu tiên → thoát.
@MainActor
enum SnapshotDriver {
    static let dirVariable = "INKNOTE_SNAPSHOT_DIR"
    private static var started = false
    private static weak var window: NSWindow?

    static var directory: URL? {
        guard let raw = ProcessInfo.processInfo.environment[dirVariable], !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Gọi sớm (applicationDidFinishLaunching): ép giao diện sáng/tối nếu được yêu cầu.
    static func applyAppearance() {
        guard directory != nil else { return }   // không có SNAPSHOT_DIR thì không đụng tới giao diện
        switch ProcessInfo.processInfo.environment["INKNOTE_SNAPSHOT_APPEARANCE"]?.lowercased() {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    static func runIfRequested(state: AppState, library: LibraryStore) {
        guard let dir = directory, !started else { return }
        // Tuyệt đối không chạy trên thư viện thật (~/Library/Application Support/InkNote): mở/đóng sổ sẽ ghi đè mtime, ảnh bìa.
        let root = ProcessInfo.processInfo.environment[LibraryStore.libraryRootVariable] ?? ""
        // (Biến đặt nhưng không dùng được → LibraryStore lùi về thư viện mặc định: cũng từ chối.)
        let usingRealLibrary = library.root.standardizedFileURL.path.contains("/Library/Application Support/InkNote")
        guard !root.trimmingCharacters(in: .whitespaces).isEmpty, !usingRealLibrary else {
            NSLog("snapshot: bỏ qua vì thiếu \(LibraryStore.libraryRootVariable) (không chụp trên thư viện thật)")
            return
        }
        started = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            let window = await waitForWindow()
            Self.window = window
            window?.setContentSize(NSSize(width: 1280, height: 800))
            window?.center()
            // Thư viện nạp đồng bộ trong init; chờ thêm cho ảnh bìa (đọc nền) và bố cục ổn định.
            try? await Task.sleep(for: .seconds(1.5))
            capture("library.png", dir: dir)
            state.showNewNotebookSheet = true
            try? await Task.sleep(for: .seconds(1))
            if let sheet = window?.attachedSheet { capture("sheet.png", dir: dir, window: sheet) }
            state.showNewNotebookSheet = false
            try? await Task.sleep(for: .seconds(0.6))
            if let nb = library.notebooks.first(where: { $0.kind == .notebook }) {
                state.open(nb.id, library: library)
                try? await Task.sleep(for: .seconds(3))
                capture("notebook.png", dir: dir)
                // Thanh tuỳ chọn của từng công cụ (chỉ phần trên cùng là đáng xem).
                if let e = state.editor {
                    for t in [Tool.highlighter, .eraser, .lasso, .text, .hand] {
                        e.tool = t
                        try? await Task.sleep(for: .seconds(0.5))
                        capture("tool-\(t.rawValue).png", dir: dir)
                    }
                    e.tool = .pen
                }
            }
            if let wb = library.notebooks.first(where: { $0.kind == .whiteboard }) {
                state.open(wb.id, library: library)
                try? await Task.sleep(for: .seconds(4))
                capture("whiteboard.png", dir: dir)
            }
            state.closeEditor(library: library)
            try? await Task.sleep(for: .seconds(0.8))
            capture("library-after.png", dir: dir)
            NSApp.terminate(nil)
        }
    }

    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 }
    }

    private static func waitForWindow() async -> NSWindow? {
        for _ in 0..<100 {
            if let w = mainWindow() { return w }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private static func capture(_ name: String, dir: URL, window explicit: NSWindow? = nil) {
        guard let window = explicit ?? Self.window ?? mainWindow() else { NSLog("Snapshot: không tìm thấy cửa sổ"); return }
        window.displayIfNeeded()
        logHitTest(window)
        let lights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        NSLog("Snapshot window: \(type(of: window)) #\(window.windowNumber) '\(window.title)' \(window.frame) styleMask=\(window.styleMask.rawValue) all=\(NSApp.windows.map { "\(type(of: $0))#\($0.windowNumber)" })")
        NSLog("Snapshot lights: \(lights.map { "\($0.frame.origin) in \($0.superview?.frame ?? .zero)" }) container \(lights.first?.superview?.superview?.frame ?? .zero)")
        let url = dir.appendingPathComponent(name)
        var image = WindowImage.capture(windowNumber: window.windowNumber)
        if let img = image, WindowImage.isBlank(img) { image = nil; NSLog("Snapshot: CGWindowListCreateImage trả ảnh trống") }
        else if image == nil { NSLog("Snapshot: CGWindowListCreateImage trả nil") }
        // Khung cửa sổ (theme frame) để ảnh có cả ba nút đèn giao thông.
        if image == nil, let view = window.contentView?.superview ?? window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            // cacheDisplay không cắt theo khung các view có clipsToBounds = false (mặc định từ SDK 14) → tạm bật
            // cắt cho các view cuộn/canvas trong lúc chụp, rồi trả lại như cũ (chỉ ảnh hưởng ảnh chụp).
            let clipped = clipCandidates(in: view).filter { !$0.clipsToBounds }
            clipped.forEach { $0.clipsToBounds = true }
            view.cacheDisplay(in: view.bounds, to: rep)
            clipped.forEach { $0.clipsToBounds = false }
            image = rep.cgImage
            NSLog("Snapshot: dùng cacheDisplay cho \(name)")
        }
        guard let cg = image,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            NSLog("Snapshot: chụp \(name) thất bại"); return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        NSLog("Snapshot: đã lưu \(url.path)")
    }

    private static func clipCandidates(in root: NSView) -> [NSView] {
        var out: [NSView] = []
        func walk(_ v: NSView) {
            if v is NSClipView || v is NSScrollView || v is WhiteboardView { out.append(v) }
            v.subviews.forEach(walk)
        }
        walk(root)
        return out
    }

    /// Kiểm tra nhanh: điểm giữa thanh trên cùng có tới được nội dung SwiftUI không (không bị thanh tiêu đề chặn).
    private static func logHitTest(_ window: NSWindow) {
        guard let frameView = window.contentView?.superview else { return }
        for x in [200.0, 640.0, 1200.0] {
            let p = NSPoint(x: x, y: window.frame.height - 24)
            let hit = frameView.hitTest(p)
            NSLog("Snapshot hitTest (\(Int(x)), top bar): \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
        }
    }
}

/// Chụp ảnh một cửa sổ của chính app. `CGWindowListCreateImage` bị đánh dấu không dùng được trong SDK mới,
/// nên gọi qua dlsym (app tự chụp cửa sổ của mình không cần quyền Ghi màn hình).
enum WindowImage {
    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func capture(windowNumber: Int) -> CGImage? {
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: CreateImage.self)
        let optionIncludingWindow: UInt32 = 1 << 3
        let boundsIgnoreFraming: UInt32 = 1 << 0
        let bestResolution: UInt32 = 1 << 3
        return fn(.null, optionIncludingWindow, UInt32(windowNumber), boundsIgnoreFraming | bestResolution)?.takeRetainedValue()
    }

    /// Ảnh trống (một màu hoặc trong suốt) → coi như thất bại.
    static func isBlank(_ image: CGImage) -> Bool {
        let w = 16, h = 16
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let first = Array(px[0..<4])
        return stride(from: 0, to: px.count, by: 4).allSatisfy { Array(px[$0..<$0 + 4]) == first }
    }
}
#endif
