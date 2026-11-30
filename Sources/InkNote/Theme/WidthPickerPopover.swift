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
    /// `nil` → ẩn các nút "Lưu vào ô" (Cài đặt).
    var onSaveFavourite: ((Int) -> Void)? = nil
    /// Độ dày 3 ô yêu thích hiện tại (để chú thích "Hiện là…" luôn mới).
    var favourites: [CGFloat] = []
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
            WidthPickerPopover(initial: width, slot: slot, style: style, inkColor: inkColor,
                               favourites: favourites, live: live, onChange: onChange, onSaveFavourite: onSaveFavourite)
                .id(slot.storageID)
        }
    }
}

struct WidthPickerPopover: View {
    let slot: WidthSlot
    let style: PenStyle
    let inkColor: RGBA
    let favourites: [CGFloat]
    let live: Bool
    let onChange: (CGFloat) -> Void
    let onSaveFavourite: ((Int) -> Void)?
    @State private var width: CGFloat
    @State private var committed: CGFloat
    @State private var text: String
    @Environment(\.displayScale) private var displayScale

    init(initial: CGFloat, slot: WidthSlot, style: PenStyle, inkColor: RGBA, favourites: [CGFloat], live: Bool = true,
         onChange: @escaping (CGFloat) -> Void, onSaveFavourite: ((Int) -> Void)?) {
        let w = slot.normalized(initial)
        self.slot = slot; self.style = style; self.inkColor = inkColor; self.favourites = favourites; self.live = live
        self.onChange = onChange; self.onSaveFavourite = onSaveFavourite
        _width = State(initialValue: w)
        _committed = State(initialValue: w)
        _text = State(initialValue: Self.format(w))
    }

    private static func format(_ w: CGFloat) -> String { String(format: "%g", Double(w)) }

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
        text = Self.format(w)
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
        if let v = Double(cleaned), v.isFinite { apply(CGFloat(v)); commit() } else { text = Self.format(width) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            preview
            Slider(value: position, in: 0...1, onEditingChanged: { editing in if !editing { commit() } })
                .accessibilityLabel("Độ dày")
            HStack(spacing: 6) {
                TextField("", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 64)
                    .onSubmit(submit)
                    .accessibilityLabel("Độ dày (pt)")
                Text("pt").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            if let save = onSaveFavourite {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Button("Lưu vào ô \(i + 1)") { save(i) }
                            .controlSize(.small)
                            .help(i < favourites.count ? "Hiện là \(Self.format(favourites[i])) pt" : "Lưu độ dày này")
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 228)
        .onDisappear { commit() }
    }

    @ViewBuilder private var preview: some View {
        let isHL = slot == .highlighter
        let scale = max(2, displayScale)
        let size = PenStyleSample.previewSize(for: slot)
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
        .accessibilityHidden(true)
    }
}
