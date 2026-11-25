import InkNoteCore
import SwiftUI

/// Bảng công cụ nổi ở đầu canvas: viên công cụ + viên tuỳ chọn theo ngữ cảnh.
///
/// - Một hàng (`ToolbarRows.one`): hai viên nằm cạnh nhau trong một khe cố định, căn giữa canvas, rộng bằng viên
///   công cụ + bộ tuỳ chọn rộng nhất của mọi công cụ. Viên công cụ đứng yên ở đầu khe; viên tuỳ chọn co giãn sang
///   phải bằng lò xo ngắn, nội dung mờ chéo.
/// - Hai hàng (`.two`, cửa sổ hẹp): viên công cụ ở giữa, viên tuỳ chọn ngay bên dưới (cách 8 pt).
///
/// Một hay hai hàng do `EditorView` quyết định chỉ theo bề rộng canvas (`ToolbarLayout`), nên đổi công cụ không
/// bao giờ đổi số hàng. Reduce Motion: đổi tức thì.
struct ToolPalette: View {
    @ObservedObject var editor: NotebookEditor
    let rows: ToolbarRows
    @ObservedObject var metrics: ToolbarMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let set = ToolOptionSet(tool: editor.tool,
                                sections: ToolOptionsModel.sections(for: editor.tool, hasSelection: editor.selection != nil,
                                                                    selectionHasText: editor.selectionHasText))
        let layout = rows == .one
            ? AnyLayout(HStackLayout(alignment: .top, spacing: ToolbarLayout.spacing))
            : AnyLayout(VStackLayout(spacing: ToolbarLayout.spacing))
        let spring: Animation? = reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.08)
        layout {
            ToolButtonsCapsule(editor: editor)
                .background(WidthReader<ToolsWidthKey>())
            if !set.sections.isEmpty {
                ToolOptionsCapsule(editor: editor, set: set)
                    .background(WidthReader<LiveOptionsWidthKey>())
                    .transition(.opacity)
            }
        }
        // Một hàng: khe cố định (công cụ + tuỳ chọn rộng nhất), căn trái trong khe → viên công cụ không xê dịch.
        .frame(width: rows == .one ? metrics.tools + ToolbarLayout.spacing + metrics.widestOptions : nil,
               alignment: rows == .one ? .leading : .center)
        .padding(.horizontal, ToolbarLayout.sideMargin)   // không chạm mép cửa sổ hẹp
        .background {
            // Đo một lần mỗi phiên: bản ẩn của mọi bộ tuỳ chọn → bề rộng lớn nhất.
            if !metrics.isMeasured { OptionsMeasurer(editor: editor) }
        }
        .onPreferenceChange(ToolsWidthKey.self) { w in metrics.update(tools: w) }
        .onPreferenceChange(WidestOptionsKey.self) { w in metrics.update(widestOptions: w) }
        .onPreferenceChange(LiveOptionsWidthKey.self) { w in metrics.noteLiveOptions(w) }
        .animation(spring, value: set)
        .animation(spring, value: rows)
    }
}

/// Bề rộng đo được của thanh công cụ (pt), dùng chung cho mọi cửa sổ trong phiên.
@MainActor
final class ToolbarMetrics: ObservableObject {
    static let shared = ToolbarMetrics()
    @Published private(set) var tools: CGFloat = 0
    @Published private(set) var widestOptions: CGFloat = 0
    var isMeasured: Bool { tools > 0 && widestOptions > 0 }

    func update(tools t: CGFloat) {
        if t > 0, abs(t - tools) > 0.5 { tools = t }
    }

    func update(widestOptions w: CGFloat) {
        if w > 0, abs(w - widestOptions) > 0.5 { widestOptions = w }
    }

    /// Viên tuỳ chọn đang hiện rộng hơn số đã đo (không nên xảy ra): nới số đo để khe một hàng luôn chứa được.
    func noteLiveOptions(_ w: CGFloat) {
        if isMeasured, w > widestOptions + 0.5 { widestOptions = w }
    }
}

private struct ToolsWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct WidestOptionsKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct LiveOptionsWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct WidthReader<Key: PreferenceKey>: View where Key.Value == CGFloat {
    var body: some View {
        GeometryReader { g in Color.clear.preference(key: Key.self, value: g.size.width) }
    }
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
    let set: ToolOptionSet

    static let padding = EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 10)

    var body: some View {
        FloatingPanel(padding: Self.padding) {
            // Cắt ở khung đang co giãn (ngoài view theo `id`): trong lúc lò xo chạy, nội dung mới rộng hơn không
            // tràn ra ngoài viên.
            ZStack {
                // Hai hàng trong cửa sổ rất hẹp: không vừa thì cuộn ngang thay vì bị cắt.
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

/// Bản ẩn (không vẽ, không nhận chuột, không có trong trợ năng) của mọi bộ tuỳ chọn, chỉ để đo bề rộng.
private struct OptionsMeasurer: View {
    let editor: NotebookEditor

    var body: some View {
        ZStack {
            ForEach(ToolOptionsModel.allOptionSets, id: \.self) { set in
                ToolOptionsBar(editor: editor, tool: set.tool, sections: set.sections)
                    .frame(height: 32)
                    .fixedSize()
                    .padding(ToolOptionsCapsule.padding)
                    .fixedSize()
                    .background(WidthReader<WidestOptionsKey>())
            }
        }
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
