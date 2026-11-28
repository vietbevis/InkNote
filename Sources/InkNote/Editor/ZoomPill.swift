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

    /// Mẫu rộng nhất ("88 / 12"): viên giữ một bề ngang cố định, không đổi kích thước khi đổi trang hay khi gõ.
    private var widestLabel: String { "\(String(repeating: "8", count: String(count).count)) / \(count)" }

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
                // Cụm "N / M" luôn căn giữa trong khung rộng bằng mẫu rộng nhất, nên số không lệch sang một bên.
                ZStack {
                    Text(widestLabel).hidden()
                    HStack(spacing: 4) {
                        if editing {
                            // Ô nhập ôm vừa số đang gõ (đo bằng Text ẩn) để cụm vẫn ở giữa.
                            Text(text.isEmpty ? "0" : text)
                                .hidden()
                                .padding(.horizontal, 2)
                                .overlay {
                                    TextField("", text: $text)
                                        .textFieldStyle(.plain)
                                        .multilineTextAlignment(.center)
                                        .focused($focused)
                                        .onChange(of: text) { _, new in
                                            let clean = PageNumberInput.sanitized(new)
                                            if clean != new { text = clean }
                                        }
                                        .onSubmit { commit() }
                                        .onExitCommand { endEditing() }
                                        .onChange(of: focused) { _, now in if !now, editing { endEditing() } }
                                }
                        } else {
                            Text("\(index + 1)")
                                .padding(.horizontal, 2)
                        }
                        Text("/ \(count)")
                    }
                }
                // Cả nhãn là vùng bấm (không chỉ con số) để dễ trúng.
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !editing else { return }
                    text = "\(index + 1)"
                    editing = true
                    focused = true
                    DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                }
                .help(editing ? "" : "Bấm để tới trang…")
                .accessibilityAddTraits(.isButton)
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
