import CoreGraphics
import Foundation

/// Dàn các trang theo chiều dọc (căn giữa) + phép tìm trang theo vùng nhìn bằng tìm kiếm nhị phân,
/// để canvas chỉ dựng view cho các trang đang thấy (ảo hoá).
public struct PageLayout: Sendable {
    public let margin: CGFloat
    public let gap: CGFloat
    public let frames: [CGRect]
    public let documentSize: CGSize

    public init(sizes: [CGSize], margin: CGFloat = 40, gap: CGFloat = 24) {
        self.margin = margin
        self.gap = gap
        let maxW = sizes.map(\.width).max() ?? 595
        let docW = maxW + margin * 2
        var y = margin
        var out: [CGRect] = []
        out.reserveCapacity(sizes.count)
        for s in sizes {
            out.append(CGRect(x: ((docW - s.width) / 2).rounded(), y: y, width: s.width, height: s.height))
            y += s.height + gap
        }
        frames = out
        documentSize = CGSize(width: docW, height: sizes.isEmpty ? margin * 2 : y - gap + margin)
    }

    /// Trang hiện tại theo toạ độ y: trang cuối cùng có `minY - gap <= y` (0 nếu y ở trên cùng).
    public func pageIndex(atY y: CGFloat) -> Int {
        var lo = 0, hi = frames.count   // tìm số lượng trang có minY - gap <= y
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].minY - gap <= y { lo = mid + 1 } else { hi = mid }
        }
        return max(0, lo - 1)
    }

    /// Các trang giao với `rect` theo chiều dọc (các trang xếp chồng nên khoảng liên tục).
    public func indices(intersecting rect: CGRect) -> Range<Int> {
        var lo = 0, hi = frames.count   // trang đầu tiên có maxY > rect.minY
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].maxY > rect.minY { hi = mid } else { lo = mid + 1 }
        }
        let first = lo
        var end = first
        while end < frames.count && frames[end].minY < rect.maxY { end += 1 }
        return first..<end
    }

    /// Tập chỉ số trang cần giữ view: các trang thấy được + các trang đang bận (soạn chữ, đang kéo) — không bao giờ thu hồi trang bận.
    public func viewsToKeep(visible: Range<Int>, busy: Set<Int>) -> Set<Int> {
        var keep = Set(visible)
        for b in busy where frames.indices.contains(b) { keep.insert(b) }
        return keep
    }
}
