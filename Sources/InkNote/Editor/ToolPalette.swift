import InkNoteCore
import SwiftUI

/// Bảng nổi ở đầu canvas: chỉ viên tuỳ chọn theo ngữ cảnh, căn giữa, luôn một hàng (công cụ nằm ở `ToolRail`).
/// Công cụ không có tuỳ chọn: không hiện gì. Đổi bộ tuỳ chọn: mờ chéo bằng lò xo ngắn; Reduce Motion: đổi tức thì.
struct ToolPalette: View {
    @ObservedObject var editor: NotebookEditor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let set = ToolOptionSet(tool: editor.tool,
                                sections: ToolOptionsModel.sections(for: editor.tool, hasSelection: editor.selection != nil,
                                                                    selectionHasText: editor.selectionHasText))
        let spring: Animation? = reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.08)
        Group {
            if !set.sections.isEmpty {
                ToolOptionsCapsule(editor: editor, set: set)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, ToolbarLayout.railClearance)   // chừa chỗ cho thanh dọc ở bên trái (đối xứng để viên vẫn căn giữa)
        .animation(spring, value: set)
    }
}

private struct ToolOptionsCapsule: View {
    @ObservedObject var editor: NotebookEditor
    let set: ToolOptionSet

    static let padding = EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 10)

    var body: some View {
        FloatingPanel(padding: Self.padding) {
            // Cắt ở khung đang co giãn (ngoài view theo `id`): trong lúc lò xo chạy, nội dung mới rộng hơn không
            // tràn ra ngoài viên.
            ZStack {
                // Cửa sổ rất hẹp: không vừa thì cuộn ngang thay vì bị cắt.
                ViewThatFits(in: .horizontal) {
                    bar.fixedSize()
                    ScrollView(.horizontal, showsIndicators: false) { bar.fixedSize() }
                }
                .id(set)
                .transition(.opacity)
            }
            .clipped()
        }
    }

    private var bar: some View { ToolOptionsBar(editor: editor, tool: set.tool, sections: set.sections).frame(height: 32) }
}
