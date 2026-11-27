import InkNoteCore
import SwiftUI

/// Hành động trên một thẻ ở "Đã xoá gần đây" (dùng chung cho menu chuột phải và nút "…").
struct TrashCardActions {
    let restore: () -> Void
    let purge: () -> Void
    /// Thư viện đang bận: khôi phục / xoá vĩnh viễn bị khoá.
    let isLibraryBusy: Bool
}

struct TrashMenuItems: View {
    let actions: TrashCardActions
    var body: some View {
        Button("Khôi phục", action: actions.restore).disabled(actions.isLibraryBusy)
        Divider()
        Button("Xoá vĩnh viễn", role: .destructive, action: actions.purge).disabled(actions.isLibraryBusy)
    }
}

/// Thẻ sổ đã xoá: bìa mờ, huy hiệu "còn N ngày". Không mở được (sổ trong thùng rác); nhấp đúp = khôi phục.
struct TrashCard: View {
    let item: TrashedNotebook
    let thumbnailURL: URL
    let version: Int
    let now: Date
    let actions: TrashCardActions

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isBoard: Bool { item.meta.kind == .whiteboard }
    private var daysLeftText: String { "còn \(item.daysLeft(now: now)) ngày" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            cover
                .offset(y: hovering && !reduceMotion ? -2 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.meta.title.isEmpty ? TabModel.untitled : item.meta.title)
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(isBoard ? "Bảng trắng" : "\(item.meta.pageCount) trang")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { if !actions.isLibraryBusy { actions.restore() } }
        .contextMenu { TrashMenuItems(actions: actions) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Khôi phục") { if !actions.isLibraryBusy { actions.restore() } }
        .accessibilityAction(named: "Xoá vĩnh viễn") { if !actions.isLibraryBusy { actions.purge() } }
    }

    private var cover: some View {
        CardCover(meta: item.meta, thumbnailURL: thumbnailURL, version: version, lifted: hovering)
            .opacity(0.55)
            .saturation(0.3)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(daysLeftText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(Theme.surfaceElevated))   // sáng hơn nền bảng trắng tối nên vẫn thấy rõ
                        .hairlineBorder(Capsule())
                    if isBoard { BoardBadge() }
                }
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    TrashMenuItems(actions: actions)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(width: 26, height: 26)
                .background(Circle().fill(.regularMaterial))
                .hairlineBorder(Circle())
                .help("Thao tác khác")
                .accessibilityLabel("Thao tác với sổ đã xoá")
                .padding(8)
                .opacity(hovering ? 1 : 0)
            }
    }
}
