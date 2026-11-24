import InkNoteCore
import SwiftUI

/// Bảng công cụ nổi hình viên thuốc ở giữa, ngay dưới thanh trên cùng:
/// các nút công cụ │ tuỳ chọn theo ngữ cảnh của công cụ đang chọn (độ rộng đổi có hoạt ảnh).
struct ToolPalette: View {
    @ObservedObject var editor: NotebookEditor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FloatingPanel(padding: EdgeInsets(top: 5, leading: 6, bottom: 5, trailing: 10)) {
            HStack(spacing: 2) {
                ForEach(Tool.allCases) { t in
                    IconButton(symbol: t.symbol, selected: editor.tool == t,
                               help: "\(t.title) (\(t.key.uppercased()))") { editor.tool = t }
                }
                PanelDivider(height: 22)
                ToolOptionsBar(editor: editor)
                    .id(editor.tool)
                    .transition(.opacity)
            }
            .fixedSize()
        }
        .animation(Theme.animation(reduceMotion), value: editor.tool)
        .animation(Theme.animation(reduceMotion), value: editor.selection != nil)
    }
}
