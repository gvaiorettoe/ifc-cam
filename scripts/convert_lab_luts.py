#!/usr/bin/env python3
"""一次性转换脚本（2026-10-21）：把「0.1.0 lut/」的 16 个 .cube 转入
ios program/IFC Cam/IFC Cam/Resources/Films/，文件名改为原创卷 id。

处理规则（与 IFC Cam LUTParser 的校验契约对齐）：
- 65 尺寸的三维 LUT 重采样为 64（三线性），解析器支持上限为 64；
- 数值截断到 [0, 1]（管线输出本就 clip，截断仅影响 LUT 表内越界格点）；
- 输出 6 位小数，文件头保留来源注释（解析器跳过 # 行）。
"""
import os

SRC = "/Users/vaiorettoe/Downloads/科研/djb相册 工程文件/0.1.0 lut"
DST = "/Users/vaiorettoe/Downloads/科研/djb相册 工程文件/ios program/IFC Cam/IFC Cam/Resources/Films"

# 原文件名 → 新 id（原创卷名见 FilmStock.swift；不用真实商标/真实卷名）
MAPPING = {
    "02Gallery富士中.cube": "qingfeng400",
    "10Gallery富士电影II型.cube": "yinmu250",
    "15-复古人像.cube": "jiushiguang200",
    "4-海边人像.cube": "haian100",
    "7-晚霞风光.cube": "wanxia100",
    "林馆长3513蓝709.cube": "lenglan400",
    "林馆长FAKE胶片复古709.cube": "fanggu400",
    "林馆长coolstyle清新-709.cube": "qingxin200",
    "林馆长lightwarm暖调709.cube": "qiannuan200",
    "林馆长odd街头709.cube": "jietou800",
    "林馆长动漫肤色优化.cube": "manyan100",
    "林馆长复古vintage-709.cube": "liunian400",
    "林馆长富士3513-709.cube": "qingshan400",
    "林馆长柯达2383-709.cube": "yingyuan250",
    "林馆长柯达5213-709.cube": "wusi500",
    "林馆长电影暖调709.cube": "nuanmu250",
}


def parse_cube(path):
    size = None
    vals = []
    with open(path, encoding="utf-8-sig") as f:
        text = f.read()
    for raw in text.split("\n"):
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith("TITLE"):
            continue
        if line.startswith(("LUT_1D_SIZE", "LUT_2D_SIZE")):
            raise ValueError("1D/2D LUT 不支持")
        if line.startswith(("DOMAIN_MIN", "DOMAIN_MAX")):
            continue
        if line.startswith("LUT_3D_SIZE"):
            size = int(line.split()[1])
            continue
        parts = line.split()
        if len(parts) == 3:
            vals.extend(float(x) for x in parts)
    assert size is not None and len(vals) == size ** 3 * 3, f"{path} 条目数不符"
    return size, vals


def at(data, n, b, g, r, c):
    return data[((b * n + g) * n + r) * 3 + c]


def resample(size, data, target):
    """三线性重采样 size → target（索引约定 [b,g,r]，R 最快）。"""
    n = size
    m = target
    scale = n - 1
    out = [0.0] * (m * m * m * 3)
    for b in range(m):
        fb = b / (m - 1) * scale
        b0 = min(max(int(fb), 0), n - 2)
        db = fb - b0
        for g in range(m):
            fg = g / (m - 1) * scale
            g0 = min(max(int(fg), 0), n - 2)
            dg = fg - g0
            for r in range(m):
                fr = r / (m - 1) * scale
                r0 = min(max(int(fr), 0), n - 2)
                dr = fr - r0
                base = ((b * m + g) * m + r) * 3
                for c in range(3):
                    c000 = at(data, n, b0, g0, r0, c)
                    c001 = at(data, n, b0, g0, r0 + 1, c)
                    c010 = at(data, n, b0, g0 + 1, r0, c)
                    c011 = at(data, n, b0, g0 + 1, r0 + 1, c)
                    c100 = at(data, n, b0 + 1, g0, r0, c)
                    c101 = at(data, n, b0 + 1, g0, r0 + 1, c)
                    c110 = at(data, n, b0 + 1, g0 + 1, r0, c)
                    c111 = at(data, n, b0 + 1, g0 + 1, r0 + 1, c)
                    c00 = c000 * (1 - dr) + c001 * dr
                    c01 = c010 * (1 - dr) + c011 * dr
                    c10 = c100 * (1 - dr) + c101 * dr
                    c11 = c110 * (1 - dr) + c111 * dr
                    c0 = c00 * (1 - dg) + c01 * dg
                    c1 = c10 * (1 - dg) + c11 * dg
                    out[base + c] = c0 * (1 - db) + c1 * db
    return out


def write_cube(path, size, data, source_name):
    lines = [f"# IFC Cam 内置卷；来源素材：{source_name}（已按解析契约转换）",
             f"LUT_3D_SIZE {size}"]
    for i in range(0, len(data), 3):
        lines.append("%.6f %.6f %.6f" % (data[i], data[i + 1], data[i + 2]))
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main():
    for src_name, new_id in MAPPING.items():
        src = os.path.join(SRC, src_name)
        size, data = parse_cube(src)
        mn, mx = min(data), max(data)
        actions = []
        if size > 64:
            data = resample(size, data, 64)
            actions.append(f"resample {size}->64")
            size = 64
        if mn < 0.0 or mx > 1.0:
            data = [min(max(v, 0.0), 1.0) for v in data]
            actions.append(f"clamp [{mn:.4f},{mx:.4f}]->[0,1]")
        dst = os.path.join(DST, f"{new_id}.cube")
        write_cube(dst, size, data, src_name)
        print(f"{src_name} -> {new_id}.cube  size={size}  {'; '.join(actions) or 'verbatim'}")


if __name__ == "__main__":
    main()
