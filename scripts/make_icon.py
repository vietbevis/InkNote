#!/usr/bin/env python3
"""Vẽ icon InkNote (1024x1024) và xuất AppIcon.png + AppIcon.icns.

Chạy: python3 scripts/make_icon.py   (cần Pillow: pip install pillow)
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter

S = 4          # vẽ ở 4x rồi thu nhỏ cho mịn
W = 1024 * S
OUT = os.path.join(os.path.dirname(__file__), "..", "Resources")


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def rotate_pts(pts, cx, cy, deg):
    r = math.radians(deg)
    c, s = math.cos(r), math.sin(r)
    return [(cx + (x - cx) * c - (y - cy) * s, cy + (x - cx) * s + (y - cy) * c) for x, y in pts]


def main():
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))

    # --- Thân icon: squircle 824/1024 theo template macOS, có bóng đổ ---
    m = 100 * S
    body = (m, m, W - m, W - m)
    radius = int(185 * S)

    shadow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((m, m + 14 * S, W - m, W - m + 14 * S), radius, fill=(0, 0, 0, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18 * S))
    img.alpha_composite(shadow)

    # Gradient chéo: chàm đậm → xanh tím
    grad = Image.new("RGBA", (W, W))
    top, bottom = (49, 46, 129), (99, 102, 241)
    gd = ImageDraw.Draw(grad)
    for y in range(0, W, S):
        t = y / W
        gd.rectangle((0, y, W, y + S), fill=lerp(top, bottom, t) + (255,))
    # vầng sáng góc trên trái
    glow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse((-W * 0.2, -W * 0.25, W * 0.75, W * 0.6), fill=(165, 180, 252, 90))
    glow = glow.filter(ImageFilter.GaussianBlur(120 * S))
    grad.alpha_composite(glow)

    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(body, radius, fill=255)
    img.paste(grad, (0, 0), mask)

    # --- Trang giấy nghiêng ---
    cx, cy = W * 0.47, W * 0.50
    pw, ph = 470 * S, 590 * S
    page_pts = [(cx - pw / 2, cy - ph / 2), (cx + pw / 2, cy - ph / 2),
                (cx + pw / 2, cy + ph / 2), (cx - pw / 2, cy + ph / 2)]
    angle = -7

    page_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    pd = ImageDraw.Draw(page_layer)
    # bóng trang
    sh = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(sh).polygon(rotate_pts([(x + 10 * S, y + 22 * S) for x, y in page_pts], cx, cy, angle),
                               fill=(20, 18, 70, 120))
    sh = sh.filter(ImageFilter.GaussianBlur(22 * S))
    img.alpha_composite(sh)

    # nền trang bo góc: vẽ thẳng rồi xoay cả layer
    flat = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    fd = ImageDraw.Draw(flat)
    x0, y0, x1, y1 = page_pts[0][0], page_pts[0][1], page_pts[2][0], page_pts[2][1]
    fd.rounded_rectangle((x0, y0, x1, y1), 34 * S, fill=(255, 255, 255, 255))

    # dòng kẻ
    line_col = (147, 197, 253, 255)
    y = y0 + 120 * S
    while y < y1 - 50 * S:
        fd.line((x0 + 36 * S, y, x1 - 36 * S, y), fill=line_col, width=5 * S)
        y += 62 * S
    # lề đỏ
    fd.line((x0 + 92 * S, y0 + 30 * S, x0 + 92 * S, y1 - 30 * S), fill=(252, 165, 165, 255), width=5 * S)

    # vệt dạ quang vàng trên dòng 2
    hl_y = y0 + 120 * S + 62 * S - 26 * S
    fd.rounded_rectangle((x0 + 112 * S, hl_y, x1 - 70 * S, hl_y + 46 * S), 10 * S, fill=(254, 236, 90, 255))

    # nét chữ viết tay (sóng) trên các dòng
    ink = (30, 27, 75, 255)

    def scribble(yb, x_start, x_end, amp, freq, width):
        pts = []
        steps = 220
        for i in range(steps + 1):
            t = i / steps
            x = x_start + (x_end - x_start) * t
            yy = yb - amp * (0.55 + 0.45 * math.sin(t * freq * 1.7)) * abs(math.sin(t * freq * math.pi))
            pts.append((x, yy))
        fd.line(pts, fill=ink, width=width, joint="curve")

    base = y0 + 120 * S
    scribble(base - 8 * S, x0 + 118 * S, x1 - 120 * S, 30 * S, 7, 9 * S)
    scribble(base + 62 * S - 8 * S, x0 + 118 * S, x1 - 80 * S, 28 * S, 8, 9 * S)
    scribble(base + 124 * S - 8 * S, x0 + 118 * S, x0 + 300 * S, 26 * S, 4, 9 * S)

    # vòng tròn + mũi tên kiểu ghi chú bằng mực xanh
    blue = (37, 99, 235, 255)
    bx, by = x0 + 120 * S, base + 210 * S
    fd.ellipse((bx, by, bx + 70 * S, by + 70 * S), outline=blue, width=9 * S)
    fd.line((bx + 100 * S, by + 35 * S, x1 - 110 * S, by + 35 * S), fill=blue, width=9 * S)
    fd.line((x1 - 140 * S, by + 10 * S, x1 - 108 * S, by + 35 * S), fill=blue, width=9 * S)
    fd.line((x1 - 140 * S, by + 60 * S, x1 - 108 * S, by + 35 * S), fill=blue, width=9 * S)

    flat = flat.rotate(-angle, resample=Image.BICUBIC, center=(cx, cy))
    img.alpha_composite(flat)

    # --- Cây bút chéo góc phải ---
    pen = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    pdw = ImageDraw.Draw(pen)
    pcx, pcy = W * 0.66, W * 0.60
    L, R = 560 * S, 46 * S        # chiều dài thân, bán kính thân
    # thân bút dọc theo trục x rồi xoay
    tip_x = pcx - L / 2
    body_pts = [(tip_x + 120 * S, pcy - R), (pcx + L / 2, pcy - R), (pcx + L / 2, pcy + R), (tip_x + 120 * S, pcy + R)]
    nib_pts = [(tip_x, pcy), (tip_x + 120 * S, pcy - R), (tip_x + 120 * S, pcy + R)]
    cap_pts = [(pcx + L / 2 - 150 * S, pcy - R), (pcx + L / 2, pcy - R), (pcx + L / 2, pcy + R), (pcx + L / 2 - 150 * S, pcy + R)]
    band_pts = [(tip_x + 120 * S, pcy - R), (tip_x + 150 * S, pcy - R), (tip_x + 150 * S, pcy + R), (tip_x + 120 * S, pcy + R)]
    rot = 40   # độ, đầu bút hướng xuống trái
    # bóng bút
    psh = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(psh).polygon(rotate_pts([(x + 14 * S, y + 26 * S) for x, y in body_pts + nib_pts[:1]], pcx, pcy, rot),
                                fill=(15, 12, 50, 130))
    psh = psh.filter(ImageFilter.GaussianBlur(20 * S))
    img.alpha_composite(psh)

    pdw.polygon(rotate_pts(body_pts, pcx, pcy, rot), fill=(244, 114, 182, 255))      # thân hồng
    pdw.polygon(rotate_pts(cap_pts, pcx, pcy, rot), fill=(219, 39, 119, 255))        # đuôi đậm
    pdw.polygon(rotate_pts(nib_pts, pcx, pcy, rot), fill=(253, 230, 138, 255))       # ngòi vàng nhạt
    pdw.polygon(rotate_pts(band_pts, pcx, pcy, rot), fill=(250, 204, 21, 255))       # vòng kim loại
    # đầu ngòi mực
    tip = rotate_pts([(tip_x, pcy)], pcx, pcy, rot)[0]
    k = 0.28
    tri = [(tip_x, pcy), (tip_x + 120 * S * k, pcy - R * k), (tip_x + 120 * S * k, pcy + R * k)]
    pdw.polygon(rotate_pts(tri, pcx, pcy, rot), fill=ink)
    # highlight dọc thân
    hl = [(tip_x + 160 * S, pcy - R * 0.55), (pcx + L / 2 - 160 * S, pcy - R * 0.55),
          (pcx + L / 2 - 160 * S, pcy - R * 0.25), (tip_x + 160 * S, pcy - R * 0.25)]
    pdw.polygon(rotate_pts(hl, pcx, pcy, rot), fill=(255, 255, 255, 90))
    img.alpha_composite(pen)
    _ = tip

    # cắt mọi thứ trong squircle (bút có thể tràn nhẹ ra ngoài? không — giữ gọn trong thân)
    clipped = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    clipped.paste(img, (0, 0), Image.composite(Image.new("L", (W, W), 255), Image.new("L", (W, W), 0), mask))
    # giữ bóng đổ ngoài thân
    final = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    final.alpha_composite(shadow)
    final.alpha_composite(clipped)

    final = final.resize((1024, 1024), Image.LANCZOS)
    os.makedirs(OUT, exist_ok=True)
    png_path = os.path.join(OUT, "AppIcon.png")
    final.save(png_path)
    final.save(os.path.join(OUT, "AppIcon.icns"),
               sizes=[(16, 16), (32, 32), (64, 64), (128, 128), (256, 256), (512, 512), (1024, 1024)])
    print("Wrote", png_path)


if __name__ == "__main__":
    main()
