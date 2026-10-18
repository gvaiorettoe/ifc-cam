import numpy as np
from PIL import Image, ImageFilter


def _blur(arr: np.ndarray, radius: float) -> np.ndarray:
    img = Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8))
    blurred = img.filter(ImageFilter.GaussianBlur(radius))
    return np.asarray(blurred, dtype=np.float32) / 255.0


def add_grain(img: np.ndarray, strength: float, cell_size: int, rng: np.random.Generator) -> np.ndarray:
    """程序颗粒：低分辨率噪声上采样成结块，阴影处更重。不用贴图。"""
    if strength <= 0:
        return img
    h, w = img.shape[:2]
    cell = max(1, int(cell_size))
    small = rng.normal(0.0, 1.0, (h // cell + 1, w // cell + 1)).astype(np.float32)
    span = float(small.max() - small.min()) or 1.0
    small01 = (small - small.min()) / span
    noise_img = Image.fromarray((small01 * 255).astype(np.uint8)).resize((w, h), Image.BILINEAR)
    noise = np.asarray(noise_img, dtype=np.float32) / 255.0 * 2.0 - 1.0
    lum = img.mean(axis=2, keepdims=True)
    weight = 1.0 - lum  # 阴影颗粒更明显
    out = img + noise[..., None] * strength * weight
    return np.clip(out, 0.0, 1.0).astype(np.float32)


def add_halation(img: np.ndarray, strength: float, radius: float, tint: list[float]) -> np.ndarray:
    """光晕：高光区暖色辉光扩散（经典无色层胶片标志性效果）。"""
    if strength <= 0:
        return img
    lum = img.mean(axis=2)
    mask = np.clip((lum - 0.85) / 0.15, 0.0, 1.0)[..., None]
    highlights = img * mask
    glow = _blur(highlights, radius) if highlights.max() > 0 else highlights
    tint_arr = np.array(tint, dtype=np.float32)[None, None, :]
    out = img + glow * tint_arr * strength
    return np.clip(out, 0.0, 1.0).astype(np.float32)
