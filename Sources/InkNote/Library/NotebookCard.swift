import AppKit
import InkNoteCore
import SwiftUI

/// Hành động trên một thẻ (dùng chung cho menu chuột phải và nút "…").
struct CardActions {
    let open: () -> Void
    let openInNewTab: () -> Void
    let openInNewWindow: () -> Void
    let rename: () -> Void
    let duplicate: () -> Void
    let delete: () -> Void
    /// Sổ đã mở ở một tab nào đó: "Mở…" chỉ chuyển tới tab đó.
    let isOpenElsewhere: Bool
    /// Thư viện đang bận: đổi tên / nhân bản / xoá bị khoá (mở sổ vẫn dùng được).
    let isLibraryBusy: Bool
}

/// Thẻ sổ tay / bảng trắng: bìa (ảnh trang đầu hoặc bảng trên nền chấm), tên, dòng phụ "12 trang · 2 giờ trước".
/// Hover: nhấc lên 2 pt, bóng đậm hơn, hiện nút "…". Ảnh bìa đọc ngoài main thread.
struct NotebookCard: View {
    let meta: NotebookMeta
    let thumbnailURL: URL
    let version: Int
    let actions: CardActions

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isBoard: Bool { meta.kind == .whiteboard }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            cover
                .offset(y: hovering && !reduceMotion ? -2 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)

            VStack(alignment: .leading, spacing: 3) {
                Text(meta.title.isEmpty ? "Không tên" : meta.title)
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            // ⌘-click: mở ở tab mới.
            if NSEvent.modifierFlags.contains(.command) { actions.openInNewTab() } else { actions.open() }
        }
        .contextMenu { CardMenuItems(actions: actions) }
        .help(actions.isOpenElsewhere ? CardMenuItems.openHint : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Mở", actions.open)
        .accessibilityAction(named: "Nhân bản", actions.duplicate)
        .accessibilityAction(named: "Đổi tên") { if !actions.isOpenElsewhere { actions.rename() } }
        .accessibilityAction(named: "Xoá") { if !actions.isOpenElsewhere { actions.delete() } }
    }

    private var subtitle: String {
        let kind = isBoard ? "Bảng trắng" : "\(meta.pageCount) trang"
        return "\(kind) · \(RelativeDate.string(meta.modified))"
    }

    private var cover: some View {
        CardCover(meta: meta, thumbnailURL: thumbnailURL, version: version, lifted: hovering)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if actions.isOpenElsewhere { OpenBadge() }
                    if isBoard { BoardBadge() }
                }
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                CardMoreButton(actions: actions)
                    .padding(8)
                    .opacity(hovering ? 1 : 0)
            }
    }
}

/// Bìa thẻ: khung cố định, ảnh trang đầu (đọc ngoài main thread) hoặc bảng trên nền chấm. Dùng chung cho thẻ sổ và thẻ thùng rác.
struct CardCover: View {
    let meta: NotebookMeta
    let thumbnailURL: URL
    let version: Int
    let lifted: Bool

    @State private var thumb: NSImage?

    private var isBoard: Bool { meta.kind == .whiteboard }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
        // Khung cố định (tỉ lệ 0.78) cho mọi thẻ để các hàng thẳng nhau; nội dung nằm trong overlay nên không làm khung phình ra.
        Color.clear
            .aspectRatio(0.78, contentMode: .fit)
            .overlay {
                if isBoard { boardCover } else { notebookCover }
            }
            .clipShape(shape)
            .hairlineBorder(shape)
            .themeShadow(lifted ? .lifted : .soft)
            .task(id: "\(meta.id)-\(version)") {
                // Đọc thumb.png ngoài main thread, không đọc đĩa trong body.
                let url = thumbnailURL
                let img = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
                if !Task.isCancelled { thumb = img }
            }
    }

    private var notebookCover: some View {
        ZStack(alignment: .leading) {
            Color.white
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
            } else {
                Image(systemName: "book.closed")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Color.black.opacity(0.18))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Gáy sổ: dải tối mờ dần ở mép trái + một đường sáng mảnh.
            HStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(0.16), Color.black.opacity(0.03), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 14)
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1)
            }
            .allowsHitTesting(false)
        }
    }

    private var boardCover: some View {
        ZStack {
            DotGrid()
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .themeShadow(.soft)
                    .padding(.horizontal, 16)
                    .padding(.top, 36)
                    .padding(.bottom, 16)
            } else {
                Image(systemName: "scribble.variable")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

/// Nền chấm của thẻ bảng trắng (vector, rẻ).
private struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 12
            var path = Path()
            var y = step / 2
            while y < size.height {
                var x = step / 2
                while x < size.width {
                    path.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                    x += step
                }
                y += step
            }
            ctx.fill(path, with: .color(Theme.textTertiary.opacity(0.45)))
        }
        .background(Theme.surfaceElevated)
    }
}

struct BoardBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "scribble.variable").font(.system(size: 9, weight: .bold))
            Text("Bảng trắng").font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(Theme.surface))
        .hairlineBorder(Capsule(), Theme.accent.opacity(0.25))
    }
}

/// Capsule "Đang mở" ở góc trên trái bìa của sổ đang mở ở một tab.
struct OpenBadge: View {
    var body: some View {
        Text("Đang mở")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(Theme.surface).overlay(Capsule().fill(Theme.accentSoft)))
    }
}

struct CardMenuItems: View {
    static let openHint = "Đang mở — đóng sổ trước"
    let actions: CardActions
    var body: some View {
        Button("Mở", action: actions.open)
        Button("Mở trong tab mới", action: actions.openInNewTab)
        Button("Mở trong cửa sổ mới", action: actions.openInNewWindow)
        Divider()
        if actions.isOpenElsewhere {
            Button(Self.openHint) {}.disabled(true)
        }
        Button("Đổi tên…", action: actions.rename).disabled(actions.isLibraryBusy || actions.isOpenElsewhere)
        Button("Nhân bản", action: actions.duplicate).disabled(actions.isLibraryBusy)
        Divider()
        Button("Xoá", role: .destructive, action: actions.delete).disabled(actions.isLibraryBusy || actions.isOpenElsewhere)
    }
}

private struct CardMoreButton: View {
    let actions: CardActions
    var body: some View {
        Menu {
            CardMenuItems(actions: actions)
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
        .accessibilityLabel("Thao tác với sổ")
    }
}
