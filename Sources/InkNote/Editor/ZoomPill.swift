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

    var body: some View {
        let index = cursor.index
        FloatingPanel(padding: EdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)) {
            HStack(spacing: 0) {
                IconButton(symbol: "chevron.up", size: 28, help: "Trang trước") { editor.goToPage(index - 1) }
                    .disabled(index <= 0)
                Text("\(index + 1) / \(count)")
                    .font(Theme.Fonts.number)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(minWidth: 56)
                    .accessibilityLabel("Trang \(index + 1) trên \(count)")
                IconButton(symbol: "chevron.down", size: 28, help: "Trang sau") { editor.goToPage(index + 1) }
                    .disabled(index >= count - 1)
            }
        }
    }
}
