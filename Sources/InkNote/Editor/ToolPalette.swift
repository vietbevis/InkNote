import InkNoteCore
import SwiftUI

/// Bảng công cụ nổi hai tầng ở giữa, ngay dưới thanh trên cùng:
/// 1. viên công cụ — cố định, luôn ở giữa, không bao giờ xê dịch khi đổi công cụ;
/// 2. viên tuỳ chọn theo ngữ cảnh ngay bên dưới (cách 8 pt) — đổi nội dung bằng lò xo ngắn (rộng co giãn,
///    nội dung mờ dần chéo nhau), trượt/mờ vào-ra khi công cụ không có tuỳ chọn. Reduce Motion: đổi tức thì.
struct ToolPalette: View {
    @ObservedObject var editor: NotebookEditor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Khoảng cách giữa hai tầng; `Theme.paletteInset` tính theo giá trị này.
    static let tierSpacing: CGFloat = 8

    var body: some View {
        let sections = ToolOptionsModel.sections(for: editor.tool, hasSelection: editor.selection != nil,
                                                 selectionHasText: !editor.selectedTextElements().isEmpty)
        VStack(spacing: Self.tierSpacing) {
            ToolButtonsCapsule(editor: editor)
            if !sections.isEmpty {
                ToolOptionsCapsule(editor: editor, contentID: OptionsKey(tool: editor.tool, sections: sections))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)   // viên tuỳ chọn không chạm mép cửa sổ hẹp
        .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.08), value: OptionsKey(tool: editor.tool, sections: sections))
    }
}

/// Định danh nội dung của viên tuỳ chọn: đổi công cụ hoặc đổi nhóm (vd. lasso chọn được hộp chữ) → mờ chéo.
struct OptionsKey: Hashable {
    let tool: Tool
    let sections: [ToolOptionSection]
}

private struct ToolButtonsCapsule: View {
    @ObservedObject var editor: NotebookEditor

    var body: some View {
        FloatingPanel(padding: EdgeInsets(top: 5, leading: 6, bottom: 5, trailing: 6)) {
            HStack(spacing: 2) {
                ForEach(Tool.allCases) { t in
                    IconButton(symbol: t.symbol, selected: editor.tool == t,
                               help: "\(t.title) (\(t.key.uppercased()))") { editor.tool = t }
                }
            }
            .fixedSize()
        }
    }
}

private struct ToolOptionsCapsule: View {
    @ObservedObject var editor: NotebookEditor
    let contentID: OptionsKey

    var body: some View {
        FloatingPanel(padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 10)) {
            // Cửa sổ hẹp (vd. 1024 pt + danh sách trang): không vừa thì cuộn ngang thay vì bị cắt.
            ViewThatFits(in: .horizontal) {
                bar.fixedSize()
                ScrollView(.horizontal, showsIndicators: false) { bar.fixedSize() }
            }
            .id(contentID)
            .transition(.opacity)
        }
    }

    private var bar: some View { ToolOptionsBar(editor: editor).frame(height: 32) }
}
