# -*- coding: utf-8 -*-
"""IFC Cam / 即影柜 App 图标生成器 v2(参数化 + 多配色变体)
构图:底色 + 135 胶卷罐(正面,带标签带)+ 层板(柜)+ 出片口接出片头
所有几何/颜色均为参数,改参数重跑即可迭代。
"""
import math
import os
from PIL import Image, ImageDraw

# ---------------- 参数区 ----------------
S = 1024                     # 输出尺寸
SS = 4                       # 超采样倍数(抗锯齿)
W = S * SS

# 几何参数(以 S=1024 为基准)
BODY_CX    = 470        # 罐体中心 x
BODY_W     = 300
BODY_H     = 430
BODY_TOP   = 300
BODY_R     = 56

CAP_W      = 348        # 罐盖
CAP_H      = 68
CAP_TOP    = 268
CAP_R      = 30

SPINDLE_W  = 52         # 顶部轴芯
SPINDLE_H  = 38
SPINDLE_R  = 16

LABEL_TOP_OFF = 70      # 标签带距罐身顶部
LABEL_H    = 62         # 标签带高度
LABEL_INSET = 0         # 标签带相对罐身边缘内缩(0=通宽)
LABEL_R    = 14

SHELF_W    = 560        # 层板(柜)
SHELF_H    = 46
SHELF_TOP  = 736
SHELF_R    = 23

LEAD_ROOT  = (608, 520) # 片头根部(出片口)
LEAD_ANG   = 12         # 上扬角(度)
LEAD_LEN   = 268
LEAD_W     = 108
HOLE_HALF  = 20
HOLE_POS   = (0.45, 0.75)

SLOT_W     = 28         # 出片口槽
SLOT_H     = 122
SLOT_R     = 12

SHADOW_RX  = 170
SHADOW_RY  = 16

# 配色变体:(底, 罐身, 强调色[盖/轴/层板/片头/标签带], 镂空色[出片口/齿孔], 阴影)
VARIANTS = {
    "dark":  dict(bg=(33, 26, 20, 255),  body=(243, 229, 201, 255),
                  accent=(228, 100, 47, 255), hole=(33, 26, 20, 255),
                  shadow=(0, 0, 0, 70)),
    "light": dict(bg=(243, 229, 201, 255), body=(33, 26, 20, 255),
                  accent=(228, 100, 47, 255), hole=(243, 229, 201, 255),
                  shadow=(0, 0, 0, 40)),
    "orange": dict(bg=(228, 100, 47, 255), body=(243, 229, 201, 255),
                  accent=(33, 26, 20, 255), hole=(228, 100, 47, 255),
                  shadow=(0, 0, 0, 60)),
}

OUT_DIR = os.path.dirname(os.path.abspath(__file__))
# ----------------------------------------


def sc(v):
    return v * SS


def leader_geometry():
    a = math.radians(LEAD_ANG)
    dx, dy = math.cos(a), -math.sin(a)
    px, py = math.sin(a), math.cos(a)
    rx, ry = LEAD_ROOT
    tip = (rx + dx * LEAD_LEN, ry + dy * LEAD_LEN)
    hw = LEAD_W / 2
    poly = [
        (sc(rx - px * hw), sc(ry - py * hw)),
        (sc(tip[0] - px * hw), sc(tip[1] - py * hw)),
        (sc(tip[0] + px * hw), sc(tip[1] + py * hw)),
        (sc(rx + px * hw), sc(ry + py * hw)),
    ]
    holes = []
    for t in HOLE_POS:
        cx = rx + dx * LEAD_LEN * t
        cy = ry + dy * LEAD_LEN * t
        corners = []
        for sx in (-1, 1):
            for sy in (-1, 1):
                corners.append((
                    sc(cx + dx * HOLE_HALF * sx + px * HOLE_HALF * sy),
                    sc(cy + dy * HOLE_HALF * sx + py * HOLE_HALF * sy),
                ))
        corners.sort(key=lambda p: math.atan2(p[1] - sc(cy), p[0] - sc(cx)))
        holes.append(corners)
    return poly, tip, holes


def build_icon(c):
    """c = 配色 dict"""
    img = Image.new("RGBA", (W, W), c["bg"])
    d = ImageDraw.Draw(img)

    # 层板接触影
    sh_cx, sh_cy = sc(BODY_CX), sc(SHELF_TOP + 2)
    d.ellipse([sh_cx - sc(SHADOW_RX), sh_cy - sc(SHADOW_RY),
               sh_cx + sc(SHADOW_RX), sh_cy + sc(SHADOW_RY)], fill=c["shadow"])

    # 层板(柜)
    d.rounded_rectangle(
        [sc(512 - SHELF_W / 2), sc(SHELF_TOP), sc(512 + SHELF_W / 2), sc(SHELF_TOP + SHELF_H)],
        radius=sc(SHELF_R), fill=c["accent"])

    # 片头(根部压在罐身下)
    poly, tip, holes = leader_geometry()
    d.polygon(poly, fill=c["accent"])
    d.ellipse([sc(tip[0] - LEAD_W / 2), sc(tip[1] - LEAD_W / 2),
               sc(tip[0] + LEAD_W / 2), sc(tip[1] + LEAD_W / 2)], fill=c["accent"])

    # 罐身
    d.rounded_rectangle(
        [sc(BODY_CX - BODY_W / 2), sc(BODY_TOP),
         sc(BODY_CX + BODY_W / 2), sc(BODY_TOP + BODY_H)],
        radius=sc(BODY_R), fill=c["body"])

    # 罐身标签带(呼应真实胶卷罐的标签区)
    d.rounded_rectangle(
        [sc(BODY_CX - BODY_W / 2 + LABEL_INSET), sc(BODY_TOP + LABEL_TOP_OFF),
         sc(BODY_CX + BODY_W / 2 - LABEL_INSET), sc(BODY_TOP + LABEL_TOP_OFF + LABEL_H)],
        radius=sc(LABEL_R), fill=c["accent"])

    # 罐盖
    d.rounded_rectangle(
        [sc(BODY_CX - CAP_W / 2), sc(CAP_TOP),
         sc(BODY_CX + CAP_W / 2), sc(CAP_TOP + CAP_H)],
        radius=sc(CAP_R), fill=c["accent"])

    # 轴芯
    d.rounded_rectangle(
        [sc(BODY_CX - SPINDLE_W / 2), sc(CAP_TOP - SPINDLE_H),
         sc(BODY_CX + SPINDLE_W / 2), sc(CAP_TOP)],
        radius=sc(SPINDLE_R), fill=c["accent"])

    # 出片口槽
    d.rounded_rectangle(
        [sc(LEAD_ROOT[0] - SLOT_W / 2), sc(LEAD_ROOT[1] - SLOT_H / 2),
         sc(LEAD_ROOT[0] + SLOT_W / 2), sc(LEAD_ROOT[1] + SLOT_H / 2)],
        radius=sc(SLOT_R), fill=c["hole"])

    # 片头齿孔
    for corners in holes:
        d.polygon(corners, fill=c["hole"])

    return img.resize((S, S), Image.LANCZOS)


def squircle_mask(size, radius_ratio=0.2237):
    m = Image.new("L", (size, size), 0)
    md = ImageDraw.Draw(m)
    md.rounded_rectangle([0, 0, size, size], radius=int(size * radius_ratio), fill=255)
    return m


def build_sheet(icons):
    """对比图:每个变体 360 + 120 两档尺寸,竖排三行"""
    pw, row_h = 900, 440
    ph = row_h * len(icons)
    sheet = Image.new("RGB", (pw, ph), (245, 243, 240))
    for i, (name, ic) in enumerate(icons.items()):
        y = i * row_h + row_h // 2
        for x, sz in [(60, 360), (500, 120)]:
            thumb = ic.resize((sz, sz), Image.LANCZOS)
            sheet.paste(thumb, (x, y - sz // 2), squircle_mask(sz))
    return sheet


def main():
    icons = {}
    for name, c in VARIANTS.items():
        icon = build_icon(c)
        p = os.path.join(OUT_DIR, f"ifc_cam_icon_{name}_1024.png")
        icon.save(p)
        icons[name] = icon
        print("saved:", p)
    p_sheet = os.path.join(OUT_DIR, "ifc_cam_icon_variants.png")
    build_sheet(icons).save(p_sheet)
    print("saved:", p_sheet)


if __name__ == "__main__":
    main()
