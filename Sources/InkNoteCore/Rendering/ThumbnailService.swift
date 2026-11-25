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
    private struct Flight {
        let id: Int
        let task: Task<CGImage?, Never>
        var waiters: Int
    }
    private struct State {
        var inflight: [String: Flight] = [:]
        var nextID = 0
        var rendered = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let pdf: PDFRenderService

    public init(pdf: PDFRenderService = .shared) { self.pdf = pdf }

    /// Số lần render thật (test hook).
    public var renderCount: Int { state.withLock { $0.rendered } }

    /// Ảnh rộng `width * 2` pixel (retina). `revision` đổi → render lại.
    /// Huỷ task của người gọi (ô thanh bên cuộn khỏi màn hình) → trả nil; khi không còn ai chờ, việc render
    /// (kể cả yêu cầu PDF `.thumbnail` đang xếp hàng) bị huỷ và không có gì vào cache.
    public func thumbnail(for page: Page, revision: Int, assets: AssetStore, width: CGFloat) async -> CGImage? {
        let key = "\(page.id)-\(revision)-\(Int(width))"
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        if Task.isCancelled { return nil }
        let (id, task): (Int, Task<CGImage?, Never>) = state.withLock { st in
            if var f = st.inflight[key] {
                f.waiters += 1
                st.inflight[key] = f
                return (f.id, f.task)
            }
            st.nextID += 1
            let id = st.nextID
            let t = Task.detached(priority: .utility) { [self] in
                let img = await render(page, assets: assets, width: width)
                let cancelled = Task.isCancelled
                if let img, !cancelled { cache.setObject(CGImageBox(img), forKey: key as NSString, cost: img.bytesPerRow * img.height) }
                state.withLock { st in if st.inflight[key]?.id == id { st.inflight[key] = nil } }
                return cancelled ? nil : img
            }
            st.inflight[key] = Flight(id: id, task: t, waiters: 1)
            return (id, t)
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            let orphan: Task<CGImage?, Never>? = state.withLock { st in
                guard var f = st.inflight[key], f.id == id else { return nil }
                f.waiters -= 1
                if f.waiters > 0 { st.inflight[key] = f; return nil }
                st.inflight[key] = nil   // người gọi mới sẽ bắt đầu việc mới
                return f.task
            }
            orphan?.cancel()
        }
    }

    private func render(_ page: Page, assets: AssetStore, width: CGFloat) async -> CGImage? {
        let scale = width * 2 / max(page.size.width, 1)
        var bitmap: CGImage?
        if case .pdf(let asset, let index) = page.background {
            let key = PDFPageKey(folder: assets.folder, asset: asset, index: index)
            let pending = PendingRender()
            bitmap = await withTaskCancellationHandler {
                await withCheckedContinuation { cont in
                    let token = pdf.request(key, pageSize: page.size, assets: assets, density: scale, priority: .thumbnail) { img, _ in
                        cont.resume(returning: img)
                    }
                    if pending.set(token) { pdf.cancel(token) }   // huỷ tới trước khi có token
                }
            } onCancel: {
                if let token = pending.cancel() { pdf.cancel(token) }   // completion nhận nil → continuation tiếp tục
            }
        }
        if Task.isCancelled { return nil }
        state.withLock { $0.rendered += 1 }
        return PageRenderer.renderImage(page, assets: assets, scale: scale, allowSynchronousPDF: false, pdfBitmap: bitmap)
    }
}

/// Token của một yêu cầu PDF đang chờ, cho phép huỷ từ handler huỷ của task (chạy ở bất kỳ luồng nào).
private final class PendingRender: @unchecked Sendable {
    private let lock = NSLock()
    private var token: RenderToken?
    private var cancelled = false

    /// Ghi token; trả true nếu task đã bị huỷ trước đó (người gọi phải tự huỷ token).
    func set(_ t: RenderToken) -> Bool {
        lock.lock(); defer { lock.unlock() }
        token = t
        return cancelled
    }

    /// Đánh dấu đã huỷ; trả token nếu đã có.
    func cancel() -> RenderToken? {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        return token
    }
}
