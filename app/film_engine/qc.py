from dataclasses import dataclass, field

import numpy as np

MAX_LUM_DRIFT = 0.25       # 警告阈值，不判失败
MAX_CLIP_INCREASE = 0.35   # 裁切占比增量警告阈值，不判失败
MIN_FLAT_RANGE = 0.02      # 输出异常平坦的失败阈值
MIN_ORIGINAL_RANGE = 0.05  # 原图"有内容"的判定阈值


@dataclass
class QCResult:
    passed: bool
    reasons: list[str] = field(default_factory=list)    # 技术错误（导致失败）
    warnings: list[str] = field(default_factory=list)   # 风格观察（不失败）


def _channel_range(arr: np.ndarray) -> float:
    return min(
        float(np.percentile(arr[..., ch], 99) - np.percentile(arr[..., ch], 1))
        for ch in range(3)
    )


def check(original: np.ndarray, rendered: np.ndarray) -> QCResult:
    reasons: list[str] = []
    warnings: list[str] = []

    if not np.isfinite(rendered).all():
        reasons.append("渲染结果含非有限数值（nan/inf）")
    else:
        orig_range = _channel_range(original)
        out_range = _channel_range(rendered)
        if orig_range >= MIN_ORIGINAL_RANGE and out_range < MIN_FLAT_RANGE:
            reasons.append(f"输出异常平坦（动态范围 {out_range:.3f} < {MIN_FLAT_RANGE}，原图 {orig_range:.3f}）")

        drift = abs(float(rendered.mean()) - float(original.mean()))
        if drift > MAX_LUM_DRIFT:
            warnings.append(f"平均亮度漂移 {drift:.3f} > {MAX_LUM_DRIFT}（风格观察，不失败）")
        clip_inc = float(((rendered < 0.02) | (rendered > 0.98)).mean()) - float(
            ((original < 0.02) | (original > 0.98)).mean()
        )
        if clip_inc > MAX_CLIP_INCREASE:
            warnings.append(f"死白死黑占比增量 {clip_inc:.3f} > {MAX_CLIP_INCREASE}（风格观察，不失败）")

    return QCResult(passed=not reasons, reasons=reasons, warnings=warnings)
