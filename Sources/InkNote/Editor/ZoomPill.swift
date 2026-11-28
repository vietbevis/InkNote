import InkNoteCore
import SwiftUI

/// Viên thu phóng nổi ở góc phải dưới: − │ 100% (menu vừa khung / 100%) │ +.
/// Chỉ quan sát `ViewportState` (đổi theo từng bước pinch), không quan sát cả editor.
struct ZoomPill: View {
    let editor: NotebookEditor
    @ObservedObject var viewport: ViewportState
    let board: Bool

    private var percent: Int { Int((viewport.zoom * 100).rounded()) }

    var body: some View {
        FloatingPanel(padding: EdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)) {
            HStack(spacing: 0) {
                IconButton(symbol: "minus", size: 28, help: "Thu nhỏ (⌘−)") { editor.commands.send(.zoomOut) }
                Menu {
                    Button(board ? "Vừa nội dung" : "Vừa chiều rộng") { editor.commands.send(.fitWidth) }
                    Button("Kích thước thật (100%)") { editor.commands.send(.actualSize) }
                    Divider()
                    Button("Phóng to") { editor.commands.send(.zoomIn) }
                    Button("Thu nhỏ") { editor.commands.send(.zoomOut) }
                } label: {
                    Text("\(percent)%")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tint(Theme.textPrimary)
                .font(Theme.Fonts.number)
                .frame(width: 52)
                .accessibilityLabel("Thu phóng, hiện tại \(percent)%")
                .help(board ? "Thu phóng · ⌘0 vừa nội dung · ⌘1 100%" : "Thu phóng · ⌘0 vừa chiều rộng · ⌘1 100%")
                IconButton(symbol: "plus", size: 28, help: "Phóng to (⌘=)") { editor.commands.send(.zoomIn) }
                if board {
                    PanelDivider(height: 18)
                    IconButton(symbol: "arrow.up.left.and.arrow.down.right", size: 28, help: "Vừa nội dung (⌘0)") {
                        editor.commands.send(.fitWidth)
                    }
                }
            }
        }
    }
}

/// Viên số trang nổi ở giữa dưới (sổ tay): ‹ 3 / 12 ›.
/// Quan sát `PageCursor`; số trang do cha truyền vào (đổi khi thêm/xoá trang).
struct PagePill: View {
    let editor: NotebookEditor
    @ObservedObject var cursor: PageCursor
    let count: Int
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    /// Bề ngang vùng số trang: đủ cho số trang lớn nhất, để viên không đổi kích thước khi gõ.
    private var numberWidth: CGFloat { CGFloat(max(String(count).count, 2)) * 9 + 4 }

    private func commit() {
        if let target = PageNumberInput.target(from: text, pageCount: count) { editor.goToPage(target) }
        endEditing()
    }

    /// Hết soạn: ô chữ biến mất rồi trả tiêu điểm cho canvas để phím tắt công cụ dùng được ngay.
    private func endEditing() {
        editing = false
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .inkNoteFocusCanvasRequest, object: editor)
        }
    }

    var body: some View {
        let index = cursor.index
        FloatingPanel(padding: EdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)) {
            HStack(spacing: 0) {
                IconButton(symbol: "chevron.up", size: 28, help: "Trang trước") { editor.goToPage(index - 1) }
                    .disabled(index <= 0)
                HStack(spacing: 4) {
                    Group {
                        if editing {
                            TextField("", text: $text)
                                .textFieldStyle(.plain)
                                .multilineTextAlignment(.trailing)
                                .focused($focused)
                                .onChange(of: text) { _, new in
                                    let clean = PageNumberInput.sanitized(new)
                                    if clean != new { text = clean }
                                }
                                .onSubmit { commit() }
                                .onExitCommand { endEditing() }
                                .onChange(of: focused) { _, now in if !now, editing { endEditing() } }
                        } else {
                            Text("\(index + 1)")
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    text = "\(index + 1)"
                                    editing = true
                                    focused = true
                                    DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                                }
                                .help("Bấm để tới trang…")
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                    .frame(width: numberWidth)
                    Text("/ \(count)")
                }
                .font(Theme.Fonts.number)
                .foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 56)
                .padding(.horizontal, 4)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Trang \(index + 1) trên \(count)")
                IconButton(symbol: "chevron.down", size: 28, help: "Trang sau") { editor.goToPage(index + 1) }
                    .disabled(index >= count - 1)
            }
        }
    }
}
