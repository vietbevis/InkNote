import CoreGraphics
import Foundation

/// Lưới đều (ô 256 pt) ánh xạ ô → chỉ số các nét trong mảng `strokes` của trang.
/// Dùng để vẽ/tẩy/lasso chỉ xét các nét ở gần thay vì quét cả trang.
/// Kiểu giá trị (copy-on-write): một bản sao có thể truy vấn từ nhiều luồng trong khi chủ sở hữu cập nhật bản của mình.
public struct SpatialGrid: Sendable {
    public static let defaultCellSize: CGFloat = 256
    /// Nét phủ quá nhiều ô được xếp vào danh sách riêng (luôn là ứng viên) để tránh bùng nổ bộ nhớ.
    private static let maxCellsPerItem = 1024

    private struct Cell: Hashable { var x: Int32; var y: Int32 }

    public let cellSize: CGFloat
    private var cells: [Cell: [Int32]] = [:]
    private var oversize: [Int32] = []
    /// Số phần tử đã đăng ký (kể cả nét rỗng/không có bounds): khớp với `strokes.count`.
    public private(set) var count = 0

    public init(cellSize: CGFloat = SpatialGrid.defaultCellSize) {
        self.cellSize = cellSize
    }

    public mutating func build(from strokes: [Stroke]) {
        cells.removeAll(keepingCapacity: true)
        oversize.removeAll()
        count = 0
        cells.reserveCapacity(max(16, strokes.count / 4))
        for s in strokes { append(index: count, bounds: s.bounds) }
    }

    /// Đăng ký phần tử tiếp theo (chỉ số phải đúng bằng `count`, tức nét vừa thêm cuối mảng).
    public mutating func append(index: Int, bounds: CGRect) {
        precondition(index == count, "SpatialGrid.append phải theo thứ tự chỉ số")
        count += 1
        guard !bounds.isNull, !bounds.isInfinite, bounds.width.isFinite, bounds.height.isFinite else { return }
        let (x0, y0, x1, y1) = range(of: bounds)
        let nx = Int(x1) - Int(x0) + 1, ny = Int(y1) - Int(y0) + 1
        if nx * ny > Self.maxCellsPerItem {
            oversize.append(Int32(index))
            return
        }
        let i32 = Int32(index)
        for cy in y0...y1 {
            for cx in x0...x1 { cells[Cell(x: cx, y: cy), default: []].append(i32) }
        }
    }

    private func clampCell(_ v: CGFloat) -> Int32 {
        let c = (v / cellSize).rounded(.down)
        return Int32(max(-1_000_000, min(1_000_000, c)))
    }

    private func range(of r: CGRect) -> (Int32, Int32, Int32, Int32) {
        (clampCell(r.minX), clampCell(r.minY), clampCell(r.maxX), clampCell(r.maxY))
    }

    /// Chỉ số các nét có bounds có thể giao với `rect`, tăng dần, không trùng.
    /// (Ứng viên: người gọi vẫn nên kiểm tra giao thực sự nếu cần chính xác.)
    public func query(_ rect: CGRect) -> [Int] {
        guard !rect.isNull, count > 0 else { return [] }
        if rect.isInfinite { return Array(0..<count) }
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return [] }
        var out: [Int] = []
        for i in oversize { out.append(Int(i)) }
        let (x0, y0, x1, y1) = range(of: rect)
        let nx = Int(x1) - Int(x0) + 1, ny = Int(y1) - Int(y0) + 1
        if nx * ny > cells.count {
            // Vùng truy vấn lớn hơn số ô đang có → duyệt các ô có dữ liệu.
            for (cell, list) in cells where cell.x >= x0 && cell.x <= x1 && cell.y >= y0 && cell.y <= y1 {
                for i in list { out.append(Int(i)) }
            }
        } else {
            for cy in y0...y1 {
                for cx in x0...x1 {
                    if let list = cells[Cell(x: cx, y: cy)] {
                        for i in list { out.append(Int(i)) }
                    }
                }
            }
        }
        // Một nét có thể nằm ở nhiều ô: sắp xếp rồi bỏ phần tử trùng liền kề (không dùng trạng thái dùng chung → query thuần).
        out.sort()
        var w = 0
        for r in 0..<out.count where w == 0 || out[w - 1] != out[r] {
            out[w] = out[r]
            w += 1
        }
        out.removeLast(out.count - w)
        return out
    }
}
