import CoreGraphics
import Foundation

/// Giao diện tối thiểu mà `NotebookEditor` cần từ view hiển thị một trang (để tách khỏi AppKit).
@MainActor
public protocol PageCanvasHost: AnyObject {
    var pageID: UUID { get }
    /// Yêu cầu vẽ lại `rect` (toạ độ trang); nil = vẽ lại cả trang.
    func setNeedsRedraw(_ rect: CGRect?)
    func commitTextEditing()
    func toolChanged()
}

final class WeakHost {
    weak var host: PageCanvasHost?
    init(_ h: PageCanvasHost) { host = h }
}
