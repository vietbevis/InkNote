import AppKit
import InkNoteCore
import SwiftUI

/// Danh sách trang (180 pt): ảnh thu nhỏ bo góc + số trang; trang hiện tại có vòng accent và nền accent nhạt;
/// hover hiện nút "…"; ô nét đứt "Thêm trang" ở cuối. Ảnh thu nhỏ render nền (ThumbnailService), không trong body.
struct PageSidebar: View {
    @ObservedObject var editor: NotebookEditor   // chỉ đổi khi tiêu đề/danh sách trang đổi, không theo từng nét
    @ObservedObject var cursor: PageCursor

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(editor.notebook.pages.enumerated()), id: \.element.id) { index, page in
                        PageThumb(editor: editor, pageID: page.id, index: index, selected: index == cursor.index)
                            .id(page.id)
                    }
                    AddPageTile { editor.addPage(after: editor.notebook.pages.count - 1) }
                        .padding(.top, 6)
                }
                .padding(.vertical, 14)
            }
            .scrollIndicators(.automatic)
            .onChange(of: cursor.index) { _, newValue in
                guard editor.notebook.pages.indices.contains(newValue) else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(editor.notebook.pages[newValue].id, anchor: .center)
                }
            }
        }
        .frame(width: 180)
        .background(Theme.chrome)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.hairline).frame(width: 1) }
    }
}

/// Menu thao tác trên một trang (dùng chung cho chuột phải và nút "…").
struct PageMenuItems: View {
    let editor: NotebookEditor
    let page: Page
    let index: Int

    var body: some View {
        Button("Thêm trang sau") { editor.addPage(after: index) }
        Button("Nhân bản") { editor.duplicatePage(at: index) }
        Button("Chuyển lên") { editor.movePage(from: index, by: -1) }
            .disabled(index == 0)
        Button("Chuyển xuống") { editor.movePage(from: index, by: 1) }
            .disabled(index == editor.notebook.pages.count - 1)
        if case .paper = page.background {
            Menu("Đổi mẫu giấy") {
                ForEach(PaperStyle.allCases) { s in
                    Button(s.title) { editor.setPaper(s, at: index) }
                }
            }
        }
        Divider()
        Button("Xoá trang", role: .destructive) { editor.deletePage(at: index) }
    }
}

/// Không quan sát editor: chỉ nghe revision của đúng trang này (`revisionChanges`) nên một nét vẽ
/// chỉ làm lại thumbnail của trang đó, không phải N body.
struct PageThumb: View {
    let editor: NotebookEditor
    let pageID: UUID
    let index: Int
    let selected: Bool

    @State private var image: CGImage?
    @State private var hovering = false
    @State private var revision = 0

    var body: some View {
        if let page = editor.page(pageID) { content(page) }
    }

    private func content(_ page: Page) -> some View {
        VStack(spacing: 6) {
            thumbnail
                .aspectRatio(page.size, contentMode: .fit)
                .frame(width: 124)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .hairlineBorder(RoundedRectangle(cornerRadius: 6, style: .continuous), Color.black.opacity(0.08))
                .themeShadow(.soft)
                .padding(3)
                .hairlineBorder(RoundedRectangle(cornerRadius: 8, style: .continuous), selected ? Theme.accent : .clear, width: 2)
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        Menu { PageMenuItems(editor: editor, page: page, index: index) } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(.regularMaterial))
                        .hairlineBorder(Circle())
                        .padding(8)
                        .help("Thao tác trang")
                        .accessibilityLabel("Thao tác trang \(index + 1)")
                    }
                }
            Text("\(index + 1)")
                .font(Theme.Fonts.number)
                .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
        }
        .padding(.vertical, 8)
        .frame(width: 156)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? Theme.accentSoft : (hovering ? Theme.hover : .clear)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { editor.goToPage(index) }
        .contextMenu { PageMenuItems(editor: editor, page: page, index: index) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trang \(index + 1)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.goToPage(index) }
        // Render nền, không bao giờ trong body; id đổi khi nội dung trang đổi (revision) → tải lại.
        .onReceive(editor.revisionChanges.filter { $0 == pageID }) { _ in revision = editor.revision(of: pageID) }
        .task(id: "\(pageID)-\(revision)") {
            // Làm mới thumbnail: gộp các thay đổi dồn dập (kéo tẩy → mỗi mẫu một revision) — chỉ render khi yên ~0,25 s.
            if image != nil {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            guard let page = editor.page(pageID) else { return }
            let rev = editor.revision(of: pageID)
            let img = await ThumbnailService.shared.thumbnail(for: page, revision: rev, assets: editor.assets, width: 124)
            if !Task.isCancelled, let img { image = img }
        }
    }

    @ViewBuilder private var thumbnail: some View {
        if let image {
            Image(decorative: image, scale: 2).resizable()
        } else {
            Rectangle().fill(Color.white)   // placeholder
        }
    }
}

/// Ô nét đứt "+ Thêm trang" ở cuối danh sách.
private struct AddPageTile: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 16, weight: .medium))
                Text("Thêm trang").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(hovering ? Theme.accent : Theme.textSecondary)
            .frame(width: 124, height: 88)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.accentSoft : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(hovering ? Theme.accent : Theme.textTertiary.opacity(0.6),
                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Thêm trang mới (⇧⌘N)")
    }
}
