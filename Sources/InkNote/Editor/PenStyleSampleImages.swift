import AppKit
import InkNoteCore

/// Ảnh minh hoạ kiểu nét cho menu "Kiểu nét": template (menu tự nhuộm theo sáng/tối và hàng được chọn), dựng một lần.
@MainActor
enum PenStyleSampleImages {
    private static var cache: [PenStyle: NSImage] = [:]

    static func image(for style: PenStyle) -> NSImage {
        if let hit = cache[style] { return hit }
        let scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
        let img: NSImage
        if let cg = PenStyleSample.image(for: style, scale: scale) {
            img = NSImage(cgImage: cg, size: PenStyleSample.size)
        } else {
            img = NSImage(size: PenStyleSample.size)
        }
        img.isTemplate = true
        cache[style] = img
        return img
    }

    private struct PresetKey: Hashable { let style: PenStyle; let color: RGBA; let width: CGFloat }
    private static var presetCache: [PresetKey: NSImage] = [:]

    /// Ảnh bút yêu thích (có màu, không template), cache theo màu / độ dày / kiểu.
    static func image(for preset: PenPreset) -> NSImage {
        let key = PresetKey(style: preset.style, color: preset.color, width: preset.width)
        if let hit = presetCache[key] { return hit }
        let scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
        let img: NSImage
        if let cg = PenStyleSample.presetImage(style: preset.style, color: preset.color, width: preset.width, scale: scale) {
            img = NSImage(cgImage: cg, size: PenStyleSample.presetSize)
        } else {
            img = NSImage(size: PenStyleSample.presetSize)
        }
        img.isTemplate = false
        presetCache[key] = img
        return img
    }
}
