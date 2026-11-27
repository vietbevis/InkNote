import AppKit
import InkNoteCore
import SwiftUI

/// Bảng chọn màu tuỳ chỉnh trong ứng dụng (thay NSColorPanel): ô Bão hoà/Độ sáng, thanh sắc độ, ô xem trước,
/// ô nhập `#RRGGBB` và các màu dùng gần đây. Màu chỉ được áp dụng (`onPick`, một lần) khi nhả chuột sau khi kéo,
/// bấm Return ở ô hex hoặc bấm một màu gần đây — không bao giờ theo từng lần di chuột.
struct ColorPickerPopover: View {
    let onPick: (NSColor) -> Void
    @State private var hue: Double
    @State private var sat: Double
    @State private var bri: Double
    @State private var hexText: String
    @State private var recents: [RGBA]
    /// Màu chọn chính xác (hex, ô gần đây): commit đúng giá trị này, không đi qua HSB. Kéo ô/thanh → nil.
    @State private var exact: RGBA?
    @FocusState private var hexFocused: Bool

    private static let squareSize = CGSize(width: 200, height: 140)
    private static let stripHeight: CGFloat = 14

    init(initial: NSColor, onPick: @escaping (NSColor) -> Void) {
        self.onPick = onPick
        let c = RGBA(nsColor: initial).withAlpha(1)
        let hsb = c.hsb
        _hue = State(initialValue: hsb.h)
        _sat = State(initialValue: hsb.s)
        _bri = State(initialValue: hsb.b)
        _hexText = State(initialValue: c.hex)
        _recents = State(initialValue: PenSettingsStore.shared.recentColors)
    }

    private var current: RGBA { RGBA(hue: hue, saturation: sat, brightness: bri) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            square
            strip
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(nsColor: current.nsColor))
                    .frame(width: 26, height: 26)
                    .hairlineBorder(Circle(), Theme.swatchBorder)
                    .accessibilityLabel("Màu đang chọn")
                TextField("#RRGGBB", text: $hexText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .focused($hexFocused)
                    .onSubmit(submitHex)
                    .frame(width: 100)
                    .accessibilityLabel("Mã màu hex")
                Spacer(minLength: 0)
            }
            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Gần đây").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 4) {
                        ForEach(recents, id: \.self) { c in
                            Button { set(c, exact: true); commit() } label: {
                                Circle().fill(Color(nsColor: c.nsColor)).frame(width: 18, height: 18)
                                    .hairlineBorder(Circle(), Theme.swatchBorder)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(c.hex)
                            .accessibilityLabel("Màu gần đây \(c.hex)")
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: Self.squareSize.width + 28)
    }

    // MARK: Ô S/B

    private var square: some View {
        let size = Self.squareSize
        return ZStack {
            Rectangle().fill(Color(nsColor: RGBA(hue: hue, saturation: 1, brightness: 1).nsColor))
            Rectangle().fill(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
            Rectangle().fill(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom))
            Circle()
                .strokeBorder(Color.white, lineWidth: 2)
                .background(Circle().fill(Color(nsColor: current.nsColor)))
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1).padding(-1))
                .frame(width: 14, height: 14)
                .position(x: sat * size.width, y: (1 - bri) * size.height)
                .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .hairlineBorder(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                sat = min(max(v.location.x / size.width, 0), 1)
                bri = 1 - min(max(v.location.y / size.height, 0), 1)
                exact = nil
                hexText = current.hex
            }
            .onEnded { _ in commit() })
        .accessibilityLabel("Bão hoà và độ sáng")
    }

    // MARK: Thanh sắc độ

    private var strip: some View {
        let w = Self.squareSize.width
        let stops = (0...6).map { Color(nsColor: RGBA(hue: Double($0) / 6, saturation: 1, brightness: 1).nsColor) }
        return ZStack {
            RoundedRectangle(cornerRadius: Self.stripHeight / 2)
                .fill(LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing))
            Circle()
                .strokeBorder(Color.white, lineWidth: 2)
                .background(Circle().fill(Color(nsColor: RGBA(hue: hue, saturation: 1, brightness: 1).nsColor)))
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1).padding(-1))
                .frame(width: 16, height: 16)
                .position(x: hue * w, y: Self.stripHeight / 2)
                .allowsHitTesting(false)
        }
        .frame(width: w, height: Self.stripHeight)
        .hairlineBorder(RoundedRectangle(cornerRadius: Self.stripHeight / 2))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                hue = min(max(v.location.x / w, 0), 0.9999)
                exact = nil
                hexText = current.hex
            }
            .onEnded { _ in commit() })
        .accessibilityLabel("Sắc độ")
    }

    // MARK: Áp dụng

    private func set(_ c: RGBA, exact isExact: Bool = false) {
        exact = isExact ? c.withAlpha(1) : nil
        let hsb = c.hsb
        // Màu xám/đen không có sắc độ: giữ thanh sắc độ ở chỗ cũ thay vì nhảy về 0.
        if hsb.s > 0 && hsb.b > 0 { hue = hsb.h }
        sat = hsb.s; bri = hsb.b
        hexText = c.hex
    }

    private func submitHex() {
        guard let c = RGBA(hex: hexText) else { hexText = current.hex; return }
        set(c, exact: true)
        commit()
    }

    private func commit() {
        let c = exact ?? current.quantized
        PenSettingsStore.shared.noteRecentColor(c)
        recents = PenSettingsStore.shared.recentColors
        onPick(c.nsColor)
    }
}
