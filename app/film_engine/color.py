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

    严格校验（技术修正 #1）：只支持明确规格的 3D LUT；不支持的格式解释原因后拒绝，
    绝不"看似成功但颜色错误"。
    """
    size = None
    data: list[list[float]] = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or line.startswith("TITLE"):
            continue
        if line.startswith(("LUT_1D_SIZE", "LUT_2D_SIZE")):
            raise ValueError("不支持 1D/2D LUT：请提供 LUT_3D_SIZE 的三维 .cube 文件")
        if line.startswith(("DOMAIN_MIN", "DOMAIN_MAX")):
            values = [float(v) for v in line.split()[1:]]
            if line.startswith("DOMAIN_MIN") and any(v != 0.0 for v in values):
                raise ValueError("不支持非默认 DOMAIN_MIN（应为 0.0 0.0 0.0）")
            if line.startswith("DOMAIN_MAX") and any(v != 1.0 for v in values):
                raise ValueError("不支持非默认 DOMAIN_MAX（应为 1.0 1.0 1.0）")
            continue
        if line.startswith("LUT_3D_SIZE"):
            size = int(line.split()[-1])
            if not (2 <= size <= 64):
                raise ValueError(f"LUT_3D_SIZE {size} 超出支持范围 2–64")
            continue
        parts = line.split()
        if len(parts) == 3:
            data.append([float(p) for p in parts])
    if size is None:
        raise ValueError("missing LUT_3D_SIZE")
    arr = np.array(data, dtype=np.float32)
    if arr.shape[0] != size ** 3:
        raise ValueError(f"条目数不符：预期 {size ** 3} entries，实际 {arr.shape[0]}")
    if not np.isfinite(arr).all():
        raise ValueError("LUT 含非有限数值（nan/inf）")
    if arr.min() < 0.0 or arr.max() > 1.0:
        raise ValueError("LUT 数值超出 [0, 1] 范围")
    return arr.reshape(size, size, size, 3)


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
