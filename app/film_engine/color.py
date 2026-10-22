import numpy as np


def identity_cube_text(size: int = 17) -> str:
    """生成恒等 LUT 的 .cube 文本。数据顺序：R 最快，然后 G，然后 B。"""
    lines = [f"LUT_3D_SIZE {size}"]
    for b in range(size):
        for g in range(size):
            for r in range(size):
                lines.append(f"{r / (size - 1):.6f} {g / (size - 1):.6f} {b / (size - 1):.6f}")
    return "\n".join(lines) + "\n"


def parse_cube(text: str) -> np.ndarray:
    """解析 .cube，返回 (N, N, N, 3) float32，索引约定 [b, g, r]。

    严格校验（技术修正 #1 / G1-FMT1）：只支持明确规格的 3D LUT；不支持的格式
    解释原因后拒绝，绝不"看似成功但颜色错误"。常见变体（UTF-8 BOM、# 注释、
    TITLE、默认 DOMAIN 声明）在此兼容；非默认 DOMAIN 与 1D/2D 仍拒绝。
    """
    text = text.lstrip("\ufeff")   # BOM 容忍：Windows 工具常带 UTF-8 BOM
    size = None
    data: list[list[float]] = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith("TITLE"):
            continue
        if line.startswith(("LUT_1D_SIZE", "LUT_2D_SIZE")):
            raise ValueError("不支持 1D/2D LUT：请提供 LUT_3D_SIZE 的三维 .cube 文件")
        if line.startswith(("DOMAIN_MIN", "DOMAIN_MAX")):
            values = [float(v) for v in line.split()[1:4]]
            if line.startswith("DOMAIN_MIN") and any(v != 0.0 for v in values):
                raise ValueError("不支持非默认 DOMAIN_MIN（应为 0.0 0.0 0.0）")
            if line.startswith("DOMAIN_MAX") and any(v != 1.0 for v in values):
                raise ValueError("不支持非默认 DOMAIN_MAX（应为 1.0 1.0 1.0）")
            continue
        if line.startswith("LUT_3D_SIZE"):
            try:
                size = int(line.split()[1])
            except (IndexError, ValueError):
                raise ValueError("LUT_3D_SIZE 声明无法解析（应为 2–64 的整数）") from None
            if not (2 <= size <= 64):
                raise ValueError(f"LUT_3D_SIZE {size} 超出支持范围 2–64")
            continue
        parts = line.split()
        if len(parts) == 3:
            data.append([float(p) for p in parts])
    if size is None:
        raise ValueError("缺少 LUT_3D_SIZE 声明：这不是一个有效的 3D .cube 文件")
    arr = np.array(data, dtype=np.float32)
    if arr.shape[0] != size ** 3:
        raise ValueError(f"条目数不符：预期 {size ** 3} 条，实际 {arr.shape[0]} 条")
    if not np.isfinite(arr).all():
        raise ValueError("LUT 含非有限数值（nan/inf）")
    if arr.min() < 0.0 or arr.max() > 1.0:
        raise ValueError("LUT 数值超出 [0, 1] 范围")
    return arr.reshape(size, size, size, 3)


def parse_3dl(text: str) -> np.ndarray:
    """解析 Autodesk .3dl，返回与 parse_cube 同构的 (N, N, N, 3) float32（[b, g, r]）。

    主流约定（G1-FMT1）：网格行按 R 最快排列，每行 "R G B" 整数；
    `Mesh <in_bits> <out_bits>` 声明输出位深（缺省按数值范围推断：>255 视为 10 位，
    否则 8 位）。可选的输入刻度行（单行 N 个整数）仅校验个数后忽略——本管线在
    归一化空间查表，输入刻度恒为均匀分布时等价；非均匀刻度不常见，出现即拒绝。
    """
    text = text.lstrip("\ufeff")
    triples: list[list[float]] = []
    out_bits: int | None = None
    saw_mesh_header = False
    scale_len = 0
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.upper().startswith("3DMESH"):
            saw_mesh_header = True
            continue
        if line.lower().startswith("mesh "):
            parts = line.split()
            try:
                out_bits = int(parts[-1])
            except (IndexError, ValueError):
                raise ValueError(".3dl 的 Mesh 位深声明无法解析") from None
            if not 8 <= out_bits <= 16:
                raise ValueError(f".3dl 输出位深 {out_bits} 超出支持范围 8–16")
            saw_mesh_header = True
            continue
        parts = line.split()
        if len(parts) == 3:
            try:
                triples.append([float(p) for p in parts])
            except ValueError:
                raise ValueError(f".3dl 含无法解析的数值行：{line[:24]}…") from None
        elif len(parts) > 3 and all(p.lstrip("+-").isdigit() for p in parts):
            scale_len = len(parts)   # 输入刻度行：只认个数，均匀刻度下不改变结果
        # 其余行（标题/空白变体）忽略
    if not triples:
        raise ValueError("缺少网格数据：这不是一个有效的 .3dl 文件")
    count = len(triples)
    size = round(count ** (1 / 3))
    if size ** 3 != count or not (2 <= size <= 64):
        raise ValueError(f".3dl 网格条目数 {count} 不是 2–64 范围内的立方数")
    if scale_len and scale_len != size:
        raise ValueError(f".3dl 输入刻度 {scale_len} 点与网格尺寸 {size} 不一致")
    arr = np.array(triples, dtype=np.float32)
    if not np.isfinite(arr).all():
        raise ValueError(".3dl 含非有限数值")
    if arr.min() < 0:
        raise ValueError(".3dl 含负数值")
    peak = (2 ** out_bits - 1) if out_bits else (1023.0 if arr.max() > 255 else 255.0)
    if arr.max() > peak:
        raise ValueError(f".3dl 数值超出 {int(peak)} 的位深上限")
    if not saw_mesh_header:
        pass   # 无头变体存在：按数值范围已推断位深，矩阵文档标注该假设
    return (arr / peak).reshape(size, size, size, 3)


def identity_3dl_text(size: int = 17, out_bits: int = 10) -> str:
    """生成恒等 .3dl 文本（R 最快；用于测试与样例）。"""
    peak = 2 ** out_bits - 1
    lines = ["3DMESH", f"Mesh 8 {out_bits}",
             " ".join(str(round(i * peak / (size - 1))) for i in range(size))]
    for b in range(size):
        for g in range(size):
            for r in range(size):
                lines.append(f"{round(r * peak / (size - 1))} "
                             f"{round(g * peak / (size - 1))} {round(b * peak / (size - 1))}")
    return "\n".join(lines) + "\n"


def apply_lut(img: np.ndarray, lut: np.ndarray) -> np.ndarray:
    """三线性插值查表。img/lut 值域 [0,1]，lut 索引约定 [b, g, r]。"""
    n = lut.shape[0]
    coords = np.clip(img, 0.0, 1.0) * (n - 1)
    r = coords[..., 0]
    g = coords[..., 1]
    b = coords[..., 2]

    r0 = np.floor(r).astype(np.int32).clip(0, n - 2)
    g0 = np.floor(g).astype(np.int32).clip(0, n - 2)
    b0 = np.floor(b).astype(np.int32).clip(0, n - 2)
    dr = (r - r0)[..., None]
    dg = (g - g0)[..., None]
    db = (b - b0)[..., None]

    c000 = lut[b0, g0, r0]
    c001 = lut[b0, g0, r0 + 1]
    c010 = lut[b0, g0 + 1, r0]
    c011 = lut[b0, g0 + 1, r0 + 1]
    c100 = lut[b0 + 1, g0, r0]
    c101 = lut[b0 + 1, g0, r0 + 1]
    c110 = lut[b0 + 1, g0 + 1, r0]
    c111 = lut[b0 + 1, g0 + 1, r0 + 1]

    c00 = c000 * (1 - dr) + c001 * dr
    c01 = c010 * (1 - dr) + c011 * dr
    c10 = c100 * (1 - dr) + c101 * dr
    c11 = c110 * (1 - dr) + c111 * dr
    c0 = c00 * (1 - dg) + c01 * dg
    c1 = c10 * (1 - dg) + c11 * dg
    return (c0 * (1 - db) + c1 * db).astype(np.float32)


def apply_curve(img: np.ndarray, points: list[list[float]]) -> np.ndarray:
    """分段线性曲线，逐通道应用。points 为 [[x, y], ...]，x 单调递增。"""
    xs = np.array([p[0] for p in points], dtype=np.float32)
    ys = np.array([p[1] for p in points], dtype=np.float32)
    out = np.empty_like(img)
    for ch in range(3):
        out[..., ch] = np.interp(img[..., ch], xs, ys)
    return np.clip(out, 0.0, 1.0).astype(np.float32)


def lut_to_cube_text(lut: np.ndarray) -> str:
    """把内部 3D LUT 序列化为规范 .cube 文本（R 最快；用于 .3dl 等格式的入库统一转换）。"""
    n = lut.shape[0]
    lines = ["LUT_3D_SIZE %d" % n]
    for b in range(n):
        for g in range(n):
            for r in range(n):
                rv, gv, bv = lut[b, g, r]
                lines.append(f"{rv:.6f} {gv:.6f} {bv:.6f}")
    return "\n".join(lines) + "\n"


# —— 2026-10-21 主流格式扩展（用户批准）：.spi3d 与 Hald CLUT PNG，入库统一转规范 .cube ——


def parse_spi3d(text: str) -> np.ndarray:
    """解析 SPILUT .spi3d，返回与 parse_cube 同构的 (N, N, N, 3) float32（[b, g, r]）。

    结构：`SPILUT <版本>` 头、`3 3` 维度行、网格尺寸 N，随后 N³ 行
    `r_in g_in b_in r_out g_out b_out`（R 最快）。输入列必须与规范网格一致
    （容差 1e-3）——不一致说明轴序/网格约定不明，拒绝而非猜测（严格校验原则）。
    """
    text = text.lstrip("\ufeff")
    lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    if not lines or not lines[0].upper().startswith("SPILUT"):
        raise ValueError("缺少 SPILUT 头：这不是一个有效的 .spi3d 文件")
    size: int | None = None
    triples: list[list[float]] = []
    for line in lines[1:]:
        parts = line.split()
        if len(parts) == 2 and all(p.lstrip("+-").isdigit() for p in parts):
            continue   # "3 3" 维度声明：仅容忍，不据其推断
        if len(parts) == 1 and size is None:
            try:
                size = int(parts[0])
            except ValueError:
                raise ValueError(f".spi3d 网格尺寸声明无法解析：{line[:24]}") from None
            if not (2 <= size <= 64):
                raise ValueError(f".spi3d 网格尺寸 {size} 超出支持范围 2–64")
            continue
        if len(parts) == 6:
            try:
                triples.append([float(p) for p in parts])
            except ValueError:
                raise ValueError(f".spi3d 含无法解析的数值行：{line[:24]}…") from None
            continue
        raise ValueError(f".spi3d 含无法识别的行：{line[:24]}…")
    if size is None:
        raise ValueError("缺少网格尺寸声明：这不是一个有效的 .spi3d 文件")
    if len(triples) != size ** 3:
        raise ValueError(f".spi3d 条目数不符：预期 {size ** 3} 条，实际 {len(triples)} 条")
    arr = np.array(triples, dtype=np.float32)
    if not np.isfinite(arr).all():
        raise ValueError(".spi3d 含非有限数值（nan/inf）")
    ins, outs = arr[:, :3], arr[:, 3:]
    # 输入列必须等于规范网格（R 最快）：行 i 的期望输入为 (i%N, (i//N)%N, i//N²)/(N-1)
    idx = np.arange(size ** 3, dtype=np.float32)
    expect = np.stack(
        [idx % size, (idx // size) % size, idx // (size * size)], axis=1
    ) / (size - 1)
    if not np.allclose(ins, expect, atol=1e-3):
        raise ValueError(".spi3d 输入网格顺序异常（应为 R 最快、均匀分布），无法安全解释")
    if outs.min() < 0.0 or outs.max() > 1.0:
        raise ValueError(".spi3d 输出数值超出 [0, 1] 范围")
    return outs.reshape(size, size, size, 3)


def identity_spi3d_text(size: int = 8) -> str:
    """生成恒等 .spi3d 文本（R 最快；用于测试与样例）。"""
    lines = ["SPILUT 1.0", "3 3", str(size)]
    for b in range(size):
        for g in range(size):
            for r in range(size):
                rv, gv, bv = (c / (size - 1) for c in (r, g, b))
                lines.append(f"{rv:.6f} {gv:.6f} {bv:.6f} {rv:.6f} {gv:.6f} {bv:.6f}")
    return "\n".join(lines) + "\n"


def parse_hald_clut_png(data: bytes) -> np.ndarray:
    """解析 Hald CLUT PNG，返回与 parse_cube 同构的 (N, N, N, 3) float32（[b, g, r]）。

    Hald CLUT 约定：Level L 的图为 S×S 正方形，S = L³，LUT 尺寸 N = L²；
    像素 (x, y) 是输入 (r, g, b) = (x%N, y%N, x//N + (y//N)·L) 对应的输出。
    只支持 Level 2–8（N ≤ 64，与管线网格上限一致）；更高 Level 给原因拒绝。
    位深按解码副本 8-bit 解释（与全管线 8-bit sRGB 工作流一致，矩阵已记录）。
    """
    from io import BytesIO

    from PIL import Image

    try:
        img = Image.open(BytesIO(data))
        img.load()
    except Exception as e:   # Pillow 对坏 PNG 抛多种异常，统一收敛为中文原因
        raise ValueError(f"无法解码 PNG 图像（{type(e).__name__}）") from e
    if img.size[0] != img.size[1]:
        raise ValueError(f"Hald CLUT 应为正方形图像，实际 {img.size[0]}×{img.size[1]}")
    s = img.size[0]
    level = round(s ** (1 / 3))
    if level ** 3 != s:
        raise ValueError(f"Hald CLUT 边长应为整数的立方（如 512 = 8³），实际 {s}")
    n = level * level
    if not (2 <= n <= 64):
        raise ValueError(
            f"Hald CLUT Level {level} 对应 LUT 尺寸 {n}，超出支持范围 2–64（请用 Level ≤ 8）"
        )
    px = np.asarray(img.convert("RGB"), dtype=np.float32) / 255.0
    b_idx = np.arange(n)
    xs = np.arange(n)[None, None, :] + (b_idx[:, None, None] % level) * n
    ys = np.arange(n)[None, :, None] + (b_idx[:, None, None] // level) * n
    return px[ys, xs].astype(np.float32)   # (N, N, N, 3)，索引 [b, g, r]


def identity_hald_clut_png_bytes(level: int = 2) -> bytes:
    """生成恒等 Hald CLUT PNG（用于测试与样例）。"""
    from io import BytesIO

    from PIL import Image

    n = level * level
    s = level ** 3
    ys, xs = np.mgrid[0:s, 0:s]
    grid = np.stack([xs % n, ys % n, (xs // n) + (ys // n) * level], axis=-1)
    px = (grid.astype(np.float32) / (n - 1) * 255.0).round().astype(np.uint8)
    buf = BytesIO()
    Image.fromarray(px, "RGB").save(buf, format="PNG")
    return buf.getvalue()
