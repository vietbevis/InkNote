import Combine
import CoreGraphics

/// Kiểu chữ đang hiển thị trên thanh tuỳ chọn (theo vùng bôi đen / hộp chọn / mặc định). Chỉ thanh chữ quan sát.
@MainActor
public final class TextStyleState: ObservableObject {
    @Published public var current = MixedTextStyle(fontSize: 16, color: .ink)
    @Published public var fill: RGBA? = nil
    @Published public var align: TextAlign = .left
    @Published public var isEditing = false
    public init() {}

    public func setIfChanged(current c: MixedTextStyle, fill f: RGBA?, align a: TextAlign) {
        if current != c { current = c }
        if fill != f { fill = f }
        if align != a { align = a }
    }
}
