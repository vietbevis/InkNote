import SwiftUI

/// Hình tab đang chọn: bo hai góc trên, hai chân loe lõm ở đáy (rộng hơn `rect` mỗi bên `flare`) để tab trông như
/// mọc liền từ dải nội dung bên dưới.
struct SelectedTabShape: Shape {
    var radius: CGFloat = 8
    var flare: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let r = max(0, min(radius, rect.width / 2, rect.height - flare))
        var p = Path()
        if flare > 0 {
            p.move(to: CGPoint(x: rect.minX - flare, y: rect.maxY))
            p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                     tangent2End: CGPoint(x: rect.minX, y: rect.maxY - flare), radius: flare)
        } else {
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                 tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                 tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        if flare > 0 {
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - flare))
            p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                     tangent2End: CGPoint(x: rect.maxX + flare, y: rect.maxY), radius: flare)
        } else {
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// Nền chìm của thanh tab: tô `Theme.tabBar` trên cả dải, khoét đúng hình tab đang chọn để lộ nền nội dung bên dưới
/// (nội dung kéo dài lên sau thanh tab), vạch mảnh ở đáy trừ dưới tab đang chọn.
/// `selectedRect` và `viewport` (khoảng x nhìn thấy của dải tab) tính theo toạ độ của thanh. Chỗ khoét bị cắt theo
/// `viewport`; chân loe chỉ vẽ khi tab nằm trọn trong đó. Vị trí x và bề rộng của chỗ khoét nội suy được, cùng hoạt
/// ảnh với tab của nó (thả tab đang kéo, tab mọc / co, tab trượt nhường chỗ).
struct TabBarBackground: View, Animatable {
    var selectedRect: CGRect?
    let viewport: ClosedRange<CGFloat>

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(selectedRect?.minX ?? 0, selectedRect?.width ?? 0) }
        set {
            selectedRect?.origin.x = newValue.first
            selectedRect?.size.width = newValue.second
        }
    }

    var body: some View {
        let cutout = self.cutout
        ZStack {
            Fill(hole: cutout?.path).fill(Theme.tabBar, style: FillStyle(eoFill: true))
            Hairline(gap: cutout?.gap).fill(Theme.hairline)
        }
        .allowsHitTesting(false)
    }

    /// Hình khoét và khoảng x không có vạch đáy.
    private var cutout: (path: Path, gap: ClosedRange<CGFloat>)? {
        guard let rect = selectedRect else { return nil }
        let lo = viewport.lowerBound, hi = viewport.upperBound
        if rect.minX >= lo && rect.maxX <= hi {
            let shape = SelectedTabShape()
            return (shape.path(in: rect), (rect.minX - shape.flare)...(rect.maxX + shape.flare))
        }
        let visibleMin = max(rect.minX, lo), visibleMax = min(rect.maxX, hi)
        guard visibleMax > visibleMin else { return nil }
        let clip = Path(CGRect(x: lo, y: rect.minY - 1, width: hi - lo, height: rect.height + 2))
        return (SelectedTabShape(flare: 0).path(in: rect).intersection(clip), visibleMin...visibleMax)
    }

    private struct Fill: Shape {
        let hole: Path?

        func path(in rect: CGRect) -> Path {
            var p = Path(rect)
            if let hole { p.addPath(hole) }
            return p
        }
    }

    private struct Hairline: Shape {
        let gap: ClosedRange<CGFloat>?

        func path(in rect: CGRect) -> Path {
            let y = rect.maxY - 1
            guard let gap else { return Path(CGRect(x: rect.minX, y: y, width: rect.width, height: 1)) }
            var p = Path()
            if gap.lowerBound > rect.minX {
                p.addRect(CGRect(x: rect.minX, y: y, width: gap.lowerBound - rect.minX, height: 1))
            }
            if gap.upperBound < rect.maxX {
                p.addRect(CGRect(x: gap.upperBound, y: y, width: rect.maxX - gap.upperBound, height: 1))
            }
            return p
        }
    }
}
