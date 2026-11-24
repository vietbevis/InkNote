import InkNoteCore
import SwiftUI

/// Viên thu phóng nổi ở góc phải dưới: − │ 100% (menu vừa khung / 100%) │ +.
struct ZoomPill: View {
    @ObservedObject var editor: NotebookEditor

    private var board: Bool { editor.notebook.isWhiteboard }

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
                    Text("\(Int((editor.zoom * 100).rounded()))%")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tint(Theme.textPrimary)
                .font(Theme.Fonts.number)
                .frame(width: 52)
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
struct PagePill: View {
    @ObservedObject var editor: NotebookEditor

    var body: some View {
        let count = editor.notebook.pages.count
        let index = editor.currentPageIndex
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
