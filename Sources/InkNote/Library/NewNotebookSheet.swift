import AppKit
import InkNoteCore
import SwiftUI

/// Hộp thoại tạo sổ tay: tên, mẫu giấy (thẻ xem trước), khổ giấy, màu giấy.
struct NewNotebookSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var style: PaperStyle = .lined
    @State private var size: PageSizePreset = .a4Portrait
    @State private var paper: RGBA = .white
    @FocusState private var titleFocused: Bool
    let onCreate: (String, PaperStyle, PageSizePreset, RGBA) -> Void

    private static let paperColors: [(RGBA, String)] = [(.white, "Trắng"), (.cream, "Kem"), (.paperGray, "Xám nhạt")]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accentSoft))
                Text("Sổ tay mới").font(Theme.Fonts.title).foregroundStyle(Theme.textPrimary)
            }

            TextField("Tên sổ tay (vd: Giải tích 2)", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($titleFocused)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous).fill(Theme.surface))
                .hairlineBorder(RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous),
                                titleFocused ? Theme.accent.opacity(0.7) : Theme.hairline, width: titleFocused ? 1.5 : 1)

            field("Mẫu giấy") {
                HStack(spacing: 12) {
                    ForEach(PaperStyle.allCases) { s in
                        PaperPreview(style: s, tint: paper, selected: s == style) { style = s }
                    }
                }
            }

            HStack(alignment: .top, spacing: 28) {
                field("Khổ giấy") {
                    SegmentedPills(selection: $size, options: PageSizePreset.allCases.map { ($0, $0.title) })
                }
                field("Màu giấy") {
                    HStack(spacing: 6) {
                        ForEach(Self.paperColors, id: \.0) { c, name in
                            ColorSwatch(color: Color(nsColor: c.nsColor), selected: paper == c, help: name) { paper = c }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Spacer()
                PillButton(title: "Huỷ", kind: .plain) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                PillButton(title: "Tạo sổ tay", symbol: "plus", kind: .accent) {
                    onCreate(title, style, size, paper)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 600)
        .background(Theme.canvasBackground)
        .onAppear { titleFocused = true }
    }

    private func field<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            content()
        }
    }
}

/// Thẻ xem trước mẫu giấy (ảnh render một lần rồi cache — không render trong body).
struct PaperPreview: View {
    let style: PaperStyle
    let tint: RGBA
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(nsImage: PaperPreview.image(style))
                    .resizable()
                    .aspectRatio(595.0 / 842.0, contentMode: .fit)
                    .colorMultiply(Color(nsColor: tint.nsColor))
                    .frame(height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .hairlineBorder(RoundedRectangle(cornerRadius: 6, style: .continuous), Color.black.opacity(0.08))
                    .themeShadow(.soft)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? Theme.accentSoft : (hovering ? Theme.hover : .clear)))
                    .hairlineBorder(RoundedRectangle(cornerRadius: 10, style: .continuous),
                                    selected ? Theme.accent : .clear, width: 2)
                Text(style.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Mẫu giấy \(style.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @MainActor private static var cache: [PaperStyle: NSImage] = [:]

    /// Ảnh nhỏ (scale 0.3) của trang A4 trắng với mẫu giấy; render một lần cho mỗi kiểu.
    @MainActor static func image(_ style: PaperStyle) -> NSImage {
        if let img = cache[style] { return img }
        let page = Page(size: PageSizePreset.a4Portrait.size, background: .paper(style))
        let img: NSImage
        if let cg = PageRenderer.renderImage(page, assets: nil, scale: 0.3) {
            img = NSImage(cgImage: cg, size: NSSize(width: 178, height: 252))
        } else {
            img = NSImage(size: NSSize(width: 178, height: 252))
        }
        cache[style] = img
        return img
    }
}
