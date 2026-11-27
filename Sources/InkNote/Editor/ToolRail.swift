import InkNoteCore
import SwiftUI

/// Thanh công cụ dọc sát mép phải canvas: mỗi bút một nút, đường kẻ, rồi các công cụ còn lại.
/// Căn giữa theo chiều cao; canvas thấp hơn thanh (+ 2 × 16 pt lề) thì thanh cuộn dọc thay vì bị cắt.
struct ToolRail: View {
    @ObservedObject var editor: NotebookEditor

    var body: some View {
        FloatingPanel(padding: EdgeInsets(top: 6, leading: 5, bottom: 6, trailing: 5)) {
            ViewThatFits(in: .vertical) {
                stack
                ScrollView(.vertical, showsIndicators: false) { stack }
            }
        }
        .padding(.vertical, 16)
    }

    private var stack: some View {
        VStack(spacing: 2) {
            ForEach(RailItem.pens, id: \.self) { button($0) }
            Divider().frame(width: 20).padding(.vertical, 4)
            ForEach(RailItem.tools, id: \.self) { button($0) }
        }
        .fixedSize()
    }

    private func button(_ item: RailItem) -> some View {
        IconButton(symbol: item.symbol, selected: editor.isSelected(item), help: item.tooltip) { editor.select(item) }
    }
}
