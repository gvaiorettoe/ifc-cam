# -*- coding: utf-8 -*-
"""IFC Cam / 即影柜 App 图标概念稿 v3(三个方向,提高工艺)
A: 3/4 视角胶卷罐(椭圆顶盖 + 柱面渐变 + 弯曲片头)
B: 卷轴侧视极简符号(圆圈卷 + 展开的片条)
C: 柜架上的三只胶卷(即影柜本义,透视层板)
统一深暖底;全部 4x 超采样 + 高斯软阴影。
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter

S = 1024
SS = 4
W = S * SS
OUT_DIR = os.path.dirname(os.path.abspath(__file__))

BG     = (33, 26, 20, 255)
CREAM  = (243, 229, 201, 255)
ORANGE = (228, 100, 47, 255)


def sc(v):
    return v * SS


def darken(c, f):
    return (int(c[0] * f), int(c[1] * f), int(c[2] * f), c[3])


def lighten(c, f):
    return (min(255, int(c[0] * f)), min(255, int(c[1] * f)), min(255, int(c[2] * f)), c[3])


def soft_ellipse(img, box, color, blur):
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse(box, fill=color)
    img.alpha_composite(layer.filter(ImageFilter.GaussianBlur(blur)))


def shaded_cylinder(img, cx, top, w, h, base, hl=0.38, edge=0.66, ry_ratio=0.075):
    """带横向柱面渐变的圆柱身(底部带椭圆弧度)"""
    w_s, h_s = sc(w), sc(h)
    grad = Image.new("RGBA", (w_s, h_s))
    px = grad.load()
    for x in range(w_s):
        f = edge + (1.10 - edge) * max(0.0, math.cos(math.pi * (x / (w_s - 1) - hl)))
        col = (min(255, int(base[0] * f)), min(255, int(base[1] * f)),
               min(255, int(base[2] * f)), 255)
        for y in range(h_s):
            px[x, y] = col
    ey = sc(w * ry_ratio)
    mask = Image.new("L", (w_s, h_s), 0)
    md = ImageDraw.Draw(mask)
    md.rectangle([0, 0, w_s, h_s - ey], fill=255)
    md.ellipse([0, h_s - 2 * ey, w_s, h_s], fill=255)
    img.paste(grad, (int(sc(cx - w / 2)), int(sc(top))), mask)


def cap_ellipse(d, cx, cy, rx, ry, outer, inner_f=0.82):
    """顶盖:外椭圆 + 内凹椭圆"""
    d.ellipse([sc(cx - rx), sc(cy - ry), sc(cx + rx), sc(cy + ry)], fill=outer)
    d.ellipse([sc(cx - rx * 0.80), sc(cy - ry * 0.72), sc(cx + rx * 0.80), sc(cy + ry * 0.72)],
              fill=darken(outer, inner_f))


def bez(p0, p1, p2, p3, n=80):
    pts = []
    for i in range(n + 1):
        t = i / n
        mt = 1 - t
        x = mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0]
        y = mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]
        pts.append((x, y))
    return pts


def film_ribbon(d, pts, width, fill, hole_color, hole_pitch=36, hole_w=16, hole_h=12,
                hole_margin=16, t_range=(0.12, 0.92)):
    """沿路径的片条:多边形条带 + 两排齿孔"""
    hw = width / 2
    left, right = [], []
    for i, (x, y) in enumerate(pts):
        i0, i1 = max(0, i - 1), min(len(pts) - 1, i + 1)
        tx = pts[i1][0] - pts[i0][0]
        ty = pts[i1][1] - pts[i0][1]
        L = math.hypot(tx, ty) or 1
        nx, ny = -ty / L, tx / L
        left.append((sc(x + nx * hw), sc(y + ny * hw)))
        right.append((sc(x - nx * hw), sc(y - ny * hw)))
    d.polygon(left + right[::-1], fill=fill)

    # 弧长采样放齿孔
    seg = [0.0]
    for i in range(1, len(pts)):
        seg.append(seg[-1] + math.dist(pts[i - 1], pts[i]))
    total = seg[-1]
    dist = total * t_range[0]
    while dist < total * t_range[1]:
        # 找 dist 对应的点
        i = 0
        while i < len(seg) - 1 and seg[i + 1] < dist:
            i += 1
        t = (dist - seg[i]) / (seg[i + 1] - seg[i] or 1)
        x = pts[i][0] + (pts[i + 1][0] - pts[i][0]) * t
        y = pts[i][1] + (pts[i + 1][1] - pts[i][1]) * t
        tx = pts[i + 1][0] - pts[i][0]
        ty = pts[i + 1][1] - pts[i][1]
        L = math.hypot(tx, ty) or 1
        tx, ty = tx / L, ty / L
        nx, ny = -ty, tx
        for side in (-1, 1):
            hx = x + nx * side * (hw - hole_margin)
            hy = y + ny * side * (hw - hole_margin)
            corners = []
            for sx in (-1, 1):
                for sy in (-1, 1):
                    corners.append((
                        sc(hx + tx * hole_w / 2 * sx + nx * hole_h / 2 * sy),
                        sc(hy + ty * hole_w / 2 * sx + ny * hole_h / 2 * sy)))
            corners.sort(key=lambda p: math.atan2(p[1] - sc(hy), p[0] - sc(hx)))
            d.polygon(corners, fill=hole_color)
        dist += hole_pitch


def plank(img, d, x0, x1, top, top_h=14, front_h=32, base=ORANGE):
    """层板:顶面 + 正面 + 板下软影"""
    d.rectangle([sc(x0), sc(top), sc(x1), sc(top + top_h)], fill=lighten(base, 1.12))
    d.rounded_rectangle([sc(x0), sc(top + top_h), sc(x1), sc(top + top_h + front_h)],
                        radius=sc(10), fill=darken(base, 0.80))
    soft_ellipse(img, [sc(x0 + 30), sc(top + top_h + front_h - 4),
                       sc(x1 - 30), sc(top + top_h + front_h + 30)],
                 (0, 0, 0, 60), sc(14))


# ---------------- 概念 A:3/4 胶卷罐 ----------------
def concept_a():
    img = Image.new("RGBA", (W, W), BG)
    d = ImageDraw.Draw(img)
    cx, top, w, h = 430, 310, 330, 400

    plank(img, d, 220, 812, 712)

    # 片头(画在罐身之前,根部被罐身盖住)
    pts = bez((596, 540), (700, 430), (770, 560), (884, 468))
    film_ribbon(d, pts, 92, ORANGE, BG)

    shaded_cylinder(img, cx, top, w, h, CREAM)
    # 罐底椭圆暗部
    d.ellipse([sc(cx - w / 2), sc(top + h - w * 0.075 * 2 - 6), sc(cx + w / 2), sc(top + h + 6)],
              fill=None)
    cap_ellipse(d, cx, top, 178, 46, ORANGE)
    # 标签带(柱面渐变橙)
    shaded_cylinder(img, cx, top + 74, w, 58, ORANGE, hl=0.38, edge=0.72, ry_ratio=0.0)
    # 顶部轴芯
    d.rectangle([sc(cx - 26), sc(top - 78), sc(cx + 26), sc(top - 40)], fill=darken(ORANGE, 0.9))
    cap_ellipse(d, cx, top - 78, 26, 12, ORANGE, 0.9)
    # 出片口(右侧竖槽)
    d.rounded_rectangle([sc(572), sc(468), sc(600), sc(590)], radius=sc(13), fill=BG)

    soft_ellipse(img, [sc(cx - 190), sc(700), sc(cx + 190), sc(738)], (0, 0, 0, 80), sc(12))
    return img.resize((S, S), Image.LANCZOS)


# ---------------- 概念 B:卷轴侧视 ----------------
def concept_b():
    img = Image.new("RGBA", (W, W), BG)
    d = ImageDraw.Draw(img)
    cx, cy, R = 448, 472, 288

    # 展开的片条
    p0 = (cx + R * math.cos(math.radians(52)), cy + R * math.sin(math.radians(52)))
    pts = bez(p0, (760, 700), (800, 520), (892, 556))
    film_ribbon(d, pts, 108, ORANGE, BG)

    # 卷本体:外圆 + 层圈 + 轴芯
    soft_ellipse(img, [sc(cx - R - 20), sc(cy + R - 40), sc(cx + R + 20), sc(cy + R + 30)],
                 (0, 0, 0, 90), sc(18))
    d.ellipse([sc(cx - R), sc(cy - R), sc(cx + R), sc(cy + R)], fill=CREAM)
    for rr, f in [(R * 0.86, 0.90), (R * 0.70, 0.86), (R * 0.54, 0.90)]:
        d.ellipse([sc(cx - rr), sc(cy - rr), sc(cx + rr), sc(cy + rr)],
                  outline=darken(CREAM, f), width=sc(7))
    d.ellipse([sc(cx - 66), sc(cy - 66), sc(cx + 66), sc(cy + 66)], fill=ORANGE)
    d.ellipse([sc(cx - 26), sc(cy - 26), sc(cx + 26), sc(cy + 26)], fill=BG)
    return img.resize((S, S), Image.LANCZOS)


# ---------------- 概念 C:柜架上的三只胶卷 ----------------
def concept_c():
    img = Image.new("RGBA", (W, W), BG)
    d = ImageDraw.Draw(img)

    plank(img, d, 236, 788, 660)

    rolls = [(352, 372, 150, 300), (512, 330, 168, 342), (672, 384, 150, 288)]
    # 中间卷的片头(先画)
    pts = bez((604, 470), (688, 420), (726, 508), (806, 452))
    film_ribbon(d, pts, 66, ORANGE, BG, hole_pitch=30, hole_w=12, hole_h=9, hole_margin=12)

    for cx, top, w, h in rolls:
        soft_ellipse(img, [sc(cx - w / 2 - 14), sc(top + h - 14), sc(cx + w / 2 + 14), sc(top + h + 16)],
                     (0, 0, 0, 70), sc(10))
        shaded_cylinder(img, cx, top, w, h, CREAM)
        cap_ellipse(d, cx, top, w / 2 + 10, w * 0.17, ORANGE)
        # 标签带
        shaded_cylinder(img, cx, top + w * 0.34, w, 44, ORANGE, hl=0.38, edge=0.72, ry_ratio=0.0)
        # 轴芯
        d.rectangle([sc(cx - 17), sc(top - 46), sc(cx + 17), sc(top - 22)], fill=darken(ORANGE, 0.9))
        cap_ellipse(d, cx, top - 46, 17, 8, ORANGE, 0.9)
    # 中间卷出片口
    d.rounded_rectangle([sc(588), sc(430), sc(608), sc(512)], radius=sc(9), fill=BG)
    return img.resize((S, S), Image.LANCZOS)


def squircle_mask(size, radius_ratio=0.2237):
    m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size, size], radius=int(size * radius_ratio), fill=255)
    return m


def build_sheet(icons):
    pw, row_h = 900, 440
    sheet = Image.new("RGB", (pw, row_h * len(icons)), (245, 243, 240))
    for i, ic in enumerate(icons):
        y = i * row_h + row_h // 2
        for x, sz in [(60, 360), (500, 120)]:
            thumb = ic.resize((sz, sz), Image.LANCZOS)
            sheet.paste(thumb, (x, y - sz // 2), squircle_mask(sz))
    return sheet


def main():
    icons = {"concept_a": concept_a(), "concept_b": concept_b(), "concept_c": concept_c()}
    for name, ic in icons.items():
        p = os.path.join(OUT_DIR, f"ifc_cam_{name}_1024.png")
        ic.save(p)
        print("saved:", p)
    p = os.path.join(OUT_DIR, "ifc_cam_concepts.png")
    build_sheet(list(icons.values())).save(p)
    print("saved:", p)


if __name__ == "__main__":
    main()
