import InkNoteCore
import SwiftUI

/// Thanh công cụ dọc cách mép trái canvas `ToolbarLayout.railMargin`: mỗi bút một nút, đường kẻ, rồi các công cụ còn lại.
/// Căn giữa theo chiều cao; canvas thấp hơn thanh (+ 2 × 16 pt lề trên/dưới) thì thanh cuộn dọc thay vì bị cắt.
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
        Group {
            if item == .pen(.dashed) {
                // Nét đứt: vẽ một đường chéo đứt (SF Symbol không có), nhuộm theo trạng thái nút như biểu tượng khác.
                Button { editor.select(item) } label: {
                    DashedGlyph().frame(width: 32, height: 32)
                }
                .buttonStyle(IconButtonStyle(selected: editor.isSelected(item), size: 32))
                .help(item.tooltip)
                .accessibilityLabel(item.tooltip)
            } else {
                IconButton(symbol: item.symbol, selected: editor.isSelected(item), help: item.tooltip) { editor.select(item) }
            }
        }
    }
}

/// Đường chéo nét đứt, cùng cỡ/độ đậm với các biểu tượng 14 pt khác của thanh.
private struct DashedGlyph: View {
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 9, y: 23))
            p.addLine(to: CGPoint(x: 23, y: 9))
        }
        .stroke(style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [2.5, 4]))
    }
}
