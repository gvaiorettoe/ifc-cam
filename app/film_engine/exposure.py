import numpy as np


def _srgb_to_linear(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, None)
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4)


def _linear_to_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, None)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * (x ** (1 / 2.4)) - 0.055)


def apply_ev(img: np.ndarray, ev: float) -> np.ndarray:
    """曝光补偿：线性光空间每 +1 EV 亮度乘 2。不提前截断，保留高光余量（>1.0）。"""
    if ev == 0.0:
        return img
    linear = _srgb_to_linear(img) * (2.0 ** ev)
    return _linear_to_srgb(linear).astype(np.float32)


def apply_response_curve(img: np.ndarray, points: list[list[float]]) -> np.ndarray:
    """胶卷响应曲线（高光滚降等）。不裁剪到 [0,1]——超界输入由曲线端点滚降处理。"""
    xs = np.array([p[0] for p in points], dtype=np.float32)
    ys = np.array([p[1] for p in points], dtype=np.float32)
    out = np.empty_like(img)
    for ch in range(3):
        out[..., ch] = np.interp(img[..., ch], xs, ys)
    return np.clip(out, 0.0, 1.0).astype(np.float32)
