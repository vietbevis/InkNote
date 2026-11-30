import InkNoteCore
import SwiftUI

/// Nút "Độ dày tuỳ chọn…" cạnh các chấm độ dày yêu thích; mở bảng chọn độ dày tự do (mô phỏng `CustomColorButton`).
struct CustomWidthButton: View {
    let width: CGFloat
    let color: Color
    /// Độ dày hiện tại không trùng ô yêu thích nào → viền nhấn.
    let isCustom: Bool
    let slot: WidthSlot
    let style: PenStyle
    let inkColor: RGBA
    /// Gọi liên tục khi kéo thanh trượt.
    let onChange: (CGFloat) -> Void
    /// `nil` → ẩn phần "Độ dày hay dùng" (Cài đặt).
    var onSaveFavourite: ((Int) -> Void)? = nil
    /// Đọc 3 độ dày yêu thích hiện tại của ô (đọc lại sau mỗi lần lưu để các ô cập nhật ngay).
    var favourites: () -> [CGFloat] = { [] }
    /// `false` (Cài đặt): chỉ gọi `onChange` khi thả thanh trượt / nhấn Return, không gọi mỗi bước kéo.
    var live = true
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            ZStack {
                Circle().strokeBorder(Theme.textSecondary, lineWidth: 1).frame(width: 20, height: 20)
                Circle().fill(color).frame(width: WidthDot.diameter(forWidth: width), height: WidthDot.diameter(forWidth: width))
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .hairlineBorder(Circle(), isCustom ? Theme.accent : .clear, width: 2)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Độ dày tuỳ chọn…")
        .accessibilityLabel("Độ dày tuỳ chọn")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            WidthPickerPopover(initial: width, slot: slot, style: style, inkColor: inkColor, dotColor: color,
                               favourites: favourites, live: live, onChange: onChange, onSaveFavourite: onSaveFavourite)
                .id(slot.storageID)
        }
    }
}

/// Bảng chọn độ dày: hàng tiêu đề + ô nhập số, nét xem trước trên nền giấy, thanh trượt thang log và
/// (chỉ thanh tuỳ chọn) 3 ô "Độ dày hay dùng" để chọn nhanh hoặc ghim độ dày đang chọn vào.
struct WidthPickerPopover: View {
    let slot: WidthSlot
    let style: PenStyle
    let inkColor: RGBA
    /// Màu chấm của các ô yêu thích (giống chấm trên thanh tuỳ chọn).
    let dotColor: Color
    let loadFavourites: () -> [CGFloat]
    let live: Bool
    let onChange: (CGFloat) -> Void
    let onSaveFavourite: ((Int) -> Void)?
    @State private var width: CGFloat
    @State private var committed: CGFloat
    @State private var text: String
    @State private var favs: [CGFloat]
    @Environment(\.displayScale) private var displayScale

    static let contentWidth: CGFloat = 232

    init(initial: CGFloat, slot: WidthSlot, style: PenStyle, inkColor: RGBA, dotColor: Color,
         favourites: @escaping () -> [CGFloat] = { [] }, live: Bool = true,
         onChange: @escaping (CGFloat) -> Void, onSaveFavourite: ((Int) -> Void)?) {
        let w = slot.normalized(initial)
        self.slot = slot; self.style = style; self.inkColor = inkColor; self.dotColor = dotColor
        self.loadFavourites = favourites; self.live = live
        self.onChange = onChange; self.onSaveFavourite = onSaveFavourite
        _width = State(initialValue: w)
        _committed = State(initialValue: w)
        _text = State(initialValue: WidthSlot.display(w))
        _favs = State(initialValue: onSaveFavourite == nil ? [] : favourites())
    }

    /// Vị trí thanh trượt theo thang log: w = lo * (hi/lo)^t.
    private var position: Binding<Double> {
        Binding(
            get: {
                let lo = Double(slot.range.lowerBound), hi = Double(slot.range.upperBound)
                return min(max(log(Double(width) / lo) / log(hi / lo), 0), 1)
            },
            set: { t in
                let lo = Double(slot.range.lowerBound), hi = Double(slot.range.upperBound)
                apply(CGFloat(lo * pow(hi / lo, t)))
            })
    }

    private func apply(_ raw: CGFloat) {
        let w = slot.normalized(raw)
        width = w
        text = WidthSlot.display(w)
        if live { onChange(w); committed = w }
    }

    /// Chế độ không trực tiếp: đẩy độ dày đang chọn ra ngoài một lần.
    private func commit() {
        guard !live, width != committed else { return }
        committed = width
        onChange(width)
    }

    private func submit() {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        if let v = Double(cleaned), v.isFinite { apply(CGFloat(v)); commit() } else { text = WidthSlot.display(width) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            titleRow
            preview
            slider
            if let save = onSaveFavourite {
                Rectangle().fill(Theme.hairline).frame(height: 1).padding(.vertical, 2)
                favouritesSection(save)
            }
        }
        .padding(14)
        .frame(width: Self.contentWidth + 28)
        .tint(Theme.accent)
        .onDisappear { commit() }
    }

    // MARK: Tiêu đề + ô nhập

    private var titleRow: some View {
        HStack(spacing: 6) {
            Text("Độ dày").font(Theme.Fonts.headline).foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .font(Theme.Fonts.number)
                .frame(width: 56)
                .onSubmit(submit)
                .accessibilityLabel("Độ dày (pt)")
            Text("pt").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: Xem trước

    @ViewBuilder private var preview: some View {
        let isHL = slot == .highlighter
        let scale = max(2, displayScale)
        let size = PenStyleSample.previewSize(for: slot)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
        ZStack {
            if let cg = PenStyleSample.preview(for: isHL ? .ballpoint : style, color: inkColor.withAlpha(1),
                                               width: width, slot: slot, scale: scale) {
                // 1:1 (không co giãn) để độ dày hiển thị đúng thật.
                Image(decorative: cg, scale: scale)
                    .opacity(isHL ? Double(PageRenderer.highlighterOpacity) : 1)
            }
        }
        .frame(width: size.width, height: size.height)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        // Nền giấy (như dải xem trước trong Cài đặt): nét đậm không nằm thẳng trên nền popover.
        .background(Color(white: 0.985), in: shape)
        .hairlineBorder(shape, Theme.swatchBorder)
        .accessibilityHidden(true)
    }

    // MARK: Thanh trượt

    private var slider: some View {
        HStack(spacing: 8) {
            Text(WidthSlot.display(slot.range.lowerBound)).font(Theme.Fonts.caption).foregroundStyle(Theme.textSecondary)
            // Thanh tự vẽ (như thanh sắc độ của bảng chọn màu): NSSlider tô màu nhấn tối đi, nhất là ở giao diện tối.
            AccentTrack(value: position, onEnded: commit)
                .accessibilityRepresentation {
                    Slider(value: position, in: 0...1, onEditingChanged: { editing in if !editing { commit() } })
                        .accessibilityLabel("Độ dày")
                        .accessibilityValue("\(WidthSlot.display(width)) pt")
                }
            Text(WidthSlot.display(slot.range.upperBound)).font(Theme.Fonts.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: Độ dày hay dùng

    private func favouritesSection(_ save: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Độ dày hay dùng").font(Theme.Fonts.caption).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 6) {
                ForEach(Array(favs.enumerated()), id: \.offset) { i, w in
                    FavouriteWidthChip(width: w, dotColor: dotColor,
                                       selected: WidthSlot.isFavourite(width, in: [w]),
                                       current: width,
                                       onPick: { apply(w) },
                                       onPin: {
                                           save(i)
                                           favs = loadFavourites()
                                       })
                    // Ba ô bằng nhau, cố định: hàng không bao giờ rộng quá bảng.
                    .frame(width: (Self.contentWidth - 12) / 3)
                }
            }
        }
    }
}

/// Thanh trượt 0...1 tự vẽ: rãnh mảnh, phần đã chọn màu `Theme.accent`, núm trắng viền mảnh như bảng chọn màu.
/// Kéo/bấm ở bất kỳ đâu trên thanh; `onEnded` khi nhả chuột.
private struct AccentTrack: View {
    @Binding var value: Double
    let onEnded: () -> Void
    private static let knob: CGFloat = 16
    private static let track: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, k = Self.knob
            let x = k / 2 + CGFloat(min(max(value, 0), 1)) * max(w - k, 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.swatchBorder).frame(height: Self.track)
                Capsule().fill(Theme.accent).frame(width: x, height: Self.track)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5)
                    .frame(width: k, height: k)
                    .offset(x: x - k / 2)
            }
            .frame(width: w, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in value = Double(min(max((g.location.x - k / 2) / max(w - k, 1), 0), 1)) }
                .onEnded { _ in onEnded() })
        }
        .frame(height: 20)
    }
}

/// Một ô "Độ dày hay dùng": bấm để dùng độ dày đó; nút ghim ở cuối thay ô bằng độ dày đang chọn.
private struct FavouriteWidthChip: View {
    let width: CGFloat
    let dotColor: Color
    /// Ô trùng độ dày đang chọn: tô accent, ẩn nút ghim.
    let selected: Bool
    let current: CGFloat
    let onPick: () -> Void
    let onPin: () -> Void
    @State private var hovering = false
    @State private var pinHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
        Button(action: onPick) {
            HStack(spacing: 4) {
                // Chấm đúng cỡ chấm trên thanh tuỳ chọn (≤ 15 pt với bút, ~16 pt với dạ quang 40).
                Circle().fill(dotColor)
                    .frame(width: WidthDot.diameter(forWidth: width), height: WidthDot.diameter(forWidth: width))
                    .frame(width: 16, height: 16)
                Text(WidthSlot.display(width))
                    .font(Theme.Fonts.number)
                    .foregroundStyle(selected ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6)
            .padding(.trailing, 18)   // chỗ cho nút ghim (đặt chồng lên ở overlay)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(shape.fill(selected ? Theme.accentSoft : (hovering ? Theme.hover : .clear)))
            .hairlineBorder(shape, selected ? Theme.accent.opacity(0.6) : Theme.hairline)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Dùng độ dày \(WidthSlot.display(width)) pt")
        .accessibilityLabel("Độ dày \(WidthSlot.display(width)) pt")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if !selected {
                let tip = "Thay ô này bằng \(WidthSlot.display(current)) pt"
                Button(action: onPin) {
                    Image(systemName: "pin")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(pinHovering ? Theme.accent : Theme.textSecondary)
                        .frame(width: 18, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { pinHovering = $0 }
                .padding(.trailing, 2)
                .help(tip)
                .accessibilityLabel(tip)
            }
        }
    }
}
