import CoreGraphics
import Foundation

/// Thumbnail trang render ngoài main thread, cache theo (id trang, revision, độ rộng).
/// Nền PDF dùng bitmap của `PDFRenderService` (không render PDF đồng bộ).
public final class ThumbnailService: @unchecked Sendable {
    public static let shared = ThumbnailService()

    private let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.totalCostLimit = 96 << 20
        return c
    }()
    private let lock = NSLock()
    private var inflight: [String: Task<CGImage?, Never>] = [:]
    private var rendered = 0
    private let pdf: PDFRenderService

    public init(pdf: PDFRenderService = .shared) { self.pdf = pdf }

    /// Số lần render thật (test hook).
    public var renderCount: Int { lock.lock(); defer { lock.unlock() }; return rendered }

    /// Ảnh rộng `width * 2` pixel (retina). `revision` đổi → render lại.
    public func thumbnail(for page: Page, revision: Int, assets: AssetStore, width: CGFloat) async -> CGImage? {
        let key = "\(page.id)-\(revision)-\(Int(width))"
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        lock.lock()
        let task: Task<CGImage?, Never>
        if let t = inflight[key] {
            task = t
        } else {
            task = Task.detached(priority: .utility) { [self] in
                let img = await render(page, assets: assets, width: width)
                if let img { cache.setObject(CGImageBox(img), forKey: key as NSString, cost: img.bytesPerRow * img.height) }
                lock.lock(); inflight[key] = nil; lock.unlock()
                return img
            }
            inflight[key] = task
        }
        lock.unlock()
        return await task.value
    }

    private func render(_ page: Page, assets: AssetStore, width: CGFloat) async -> CGImage? {
        let scale = width * 2 / max(page.size.width, 1)
        var bitmap: CGImage?
        if case .pdf(let asset, let index) = page.background {
            let key = PDFPageKey(folder: assets.folder, asset: asset, index: index)
            bitmap = await withCheckedContinuation { cont in
                pdf.requestResult(key, pageSize: page.size, assets: assets, density: scale, priority: .thumbnail) { img, _ in
                    cont.resume(returning: img)
                }
            }
        }
        lock.lock(); rendered += 1; lock.unlock()
        return PageRenderer.renderImage(page, assets: assets, scale: scale, allowSynchronousPDF: false, pdfBitmap: bitmap)
    }
}
