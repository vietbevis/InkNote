import AppKit
import InkNoteCore
import SwiftUI

/// Thanh bên thư viện (220 pt, vật liệu mờ): logo, các mục có đếm số, chỗ lưu ở dưới cùng (mở Cài đặt).
/// Đang hiện Cài đặt: không mục nào chọn, chỗ lưu chọn; bấm một mục là rời Cài đặt.
struct LibrarySidebar: View {
    @Binding var section: LibrarySection
    let counts: [LibrarySection: Int]
    let showsSettings: Bool
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: Theme.Chrome.tabBarHeight + 12)   // phần trên nằm sau thanh tab
            Wordmark()
                .padding(.horizontal, 18)
                .padding(.bottom, 20)

            Text("THƯ VIỆN")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)

            VStack(spacing: 2) {
                ForEach(LibrarySection.browsing) { s in
                    SidebarRow(section: s, count: counts[s] ?? 0, selected: !showsSettings && s == section) { section = s }
                }
                Divider().padding(.vertical, 6)
                SidebarRow(section: .trash, count: counts[.trash] ?? 0, selected: !showsSettings && section == .trash) {
                    section = .trash
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 16)
            StorageFooter(selected: showsSettings, action: onSettings)
                .padding(10)
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .background { WindowDragArea() }
        .background { VisualEffectBackground(material: .sidebar) }
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.hairline).frame(width: 1) }
    }
}

/// Logo chữ: ô vuông bo tròn màu chàm với ngòi bút + "InkNote".
struct Wordmark: View {
    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LinearGradient(colors: [Color(nsColor: Theme.NS.hex(0x6366F1)), Color(nsColor: Theme.NS.hex(0x4338CA))],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 26, height: 26)
                .overlay(Image(systemName: "pencil.tip").font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
                .themeShadow(.soft)
            Text("InkNote")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("InkNote")
    }
}

private struct SidebarRow: View {
    let section: LibrarySection
    let count: Int
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : Theme.textPrimary)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(Theme.Fonts.number)
                    .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(selected ? Theme.accentSoft : (hovering ? Theme.hover : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(section.title), \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// "Lưu trên máy này" · "Cài đặt": mở Cài đặt trong vùng chính (thư mục lưu sổ, bút và chữ mặc định…).
private struct StorageFooter: View {
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Theme.accent : Theme.textTertiary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lưu trên máy này")
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                    Text("Cài đặt")
                        .font(.system(size: 10))
                        .foregroundStyle(selected ? Theme.accent.opacity(0.8) : Theme.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .fill(selected ? Theme.accentSoft : (hovering ? Theme.hover : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Cài đặt (⌘,)")
        .accessibilityLabel("Lưu trên máy này, Cài đặt")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
