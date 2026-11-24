import CoreGraphics
import Foundation
import os

/// Thumbnail trang render ngoài main thread, cache theo (id trang, revision, độ rộng).
/// Nền PDF dùng bitmap của `PDFRenderService` (không render PDF đồng bộ).
public final class ThumbnailService: @unchecked Sendable {
    public static let shared = ThumbnailService()

    private let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.totalCostLimit = 96 << 20
        return c
    }()
    private struct State {
        var inflight: [String: Task<CGImage?, Never>] = [:]
        var rendered = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let pdf: PDFRenderService

    public init(pdf: PDFRenderService = .shared) { self.pdf = pdf }

    /// Số lần render thật (test hook).
    public var renderCount: Int { state.withLock { $0.rendered } }

    /// Ảnh rộng `width * 2` pixel (retina). `revision` đổi → render lại.
    public func thumbnail(for page: Page, revision: Int, assets: AssetStore, width: CGFloat) async -> CGImage? {
        let key = "\(page.id)-\(revision)-\(Int(width))"
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        let task: Task<CGImage?, Never> = state.withLock { st in
            if let t = st.inflight[key] { return t }
            let t = Task.detached(priority: .utility) { [self] in
                let img = await render(page, assets: assets, width: width)
                if let img { cache.setObject(CGImageBox(img), forKey: key as NSString, cost: img.bytesPerRow * img.height) }
                state.withLock { $0.inflight[key] = nil }
                return img
            }
            st.inflight[key] = t
            return t
        }
        return await task.value
    }

    private func render(_ page: Page, assets: AssetStore, width: CGFloat) async -> CGImage? {
        let scale = width * 2 / max(page.size.width, 1)
        var bitmap: CGImage?
        if case .pdf(let asset, let index) = page.background {
            let key = PDFPageKey(folder: assets.folder, asset: asset, index: index)
            bitmap = await withCheckedContinuation { cont in
                pdf.request(key, pageSize: page.size, assets: assets, density: scale, priority: .thumbnail) { img, _ in
                    cont.resume(returning: img)
                }
            }
        }
        state.withLock { $0.rendered += 1 }
        return PageRenderer.renderImage(page, assets: assets, scale: scale, allowSynchronousPDF: false, pdfBitmap: bitmap)
    }
}
