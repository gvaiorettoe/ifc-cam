import logging
from dataclasses import dataclass, field

import numpy as np

from app.film_engine.color import apply_lut
from app.film_engine.exposure import apply_ev, apply_response_curve
from app.film_engine.profiles import FilmProfile
from app.film_engine.qc import check
from app.film_engine.texture import add_grain, add_halation

log = logging.getLogger(__name__)


@dataclass
class ProcessResult:
    image: np.ndarray
    status: str  # "full" | "no_texture" | "safe_profile" | "unprocessed"
    qc_reasons: list[str] = field(default_factory=list)


def _base_grade(img: np.ndarray, profile: FilmProfile, lut: np.ndarray | None, ev: float) -> np.ndarray:
    """基础调色：EV + 响应曲线 + LUT。"""
    x = apply_ev(img, ev + profile.ev_bias)
    x = apply_response_curve(x, profile.curve)
    if lut is not None:
        x = apply_lut(np.clip(x, 0.0, 1.0), lut)
    return x


def _safe_grade(img: np.ndarray, lut: np.ndarray | None) -> np.ndarray:
    """安全配方：恒等曲线、无 EV 偏移、仅 LUT。不复用任何导致失败的参数。"""
    x = img
    if lut is not None:
        x = apply_lut(x, lut)
    return np.clip(x, 0.0, 1.0).astype(np.float32)


def process(
    img: np.ndarray,
    profile: FilmProfile,
    lut: np.ndarray | None = None,
    ev: float = 0.0,
    seed: int = 0,
) -> ProcessResult:
    """四层管线 + 分级回退。每级失败重跑下一级并重新质检；全部失败保留原图。"""
    reasons: list[str] = []

    # 第一级：完整管线（QC 在颗粒前执行：随机颗粒会掩盖"输出被压平"的技术错误，
    # 导致坏曲线/坏 LUT 静默伪装成功，违反分级回退语义；颗粒本身有界且有限，无需质检）
    x = _base_grade(img, profile, lut, ev)
    if profile.halation_enabled:
        x = add_halation(x, profile.halation_strength, profile.halation_radius, profile.halation_tint)
    r = check(img, x)
    if r.passed:
        rng = np.random.default_rng(seed)
        out = np.clip(add_grain(x, profile.grain_strength, profile.grain_size, rng), 0.0, 1.0)
        return ProcessResult(out, "full", r.warnings)
    reasons.extend(r.reasons)
    log.warning("QC full pipeline failed for %s: %s", profile.id, r.reasons)

    # 第二级：去质感层（保留 EV/曲线/LUT）
    out2 = np.clip(_base_grade(img, profile, lut, ev), 0.0, 1.0)
    r2 = check(img, out2)
    if r2.passed:
        return ProcessResult(out2, "no_texture", reasons)
    reasons.extend(r2.reasons)
    log.warning("QC no-texture fallback failed for %s: %s", profile.id, r2.reasons)

    # 第三级：安全配方（恒等曲线 + 无 EV 偏移 + 仅 LUT）——不复用失败参数
    out3 = _safe_grade(img, lut)
    r3 = check(img, out3)
    if r3.passed:
        return ProcessResult(out3, "safe_profile", reasons)
    reasons.extend(r3.reasons)
    log.error("QC safe profile failed for %s: %s — keeping original", profile.id, r3.reasons)

    # 最终：保留原图，明确标记未处理
    return ProcessResult(img.copy(), "unprocessed", reasons)
