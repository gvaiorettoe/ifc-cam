import numpy as np

from app.film_engine.color import identity_cube_text, parse_cube
from app.film_engine.pipeline import process
from app.film_engine.profiles import FilmProfile

IDENTITY_LUT = parse_cube(identity_cube_text(17))


def _profile(**over):
    base = dict(
        id="t", name="T", iso=400, kind="builtin", lut_file=None,
        ev_bias=0.0, curve=[[0.0, 0.0], [1.0, 1.0]],
        grain_strength=0.05, grain_size=3,
        halation_enabled=False, halation_strength=0.0, halation_radius=0.0,
        halation_tint=[1.0, 0.4, 0.25], description="",
    )
    base.update(over)
    return FilmProfile(**base)


def _photo():
    x = np.linspace(0.05, 0.95, 96, dtype=np.float32)
    grad = np.tile(x[None, :], (96, 1))
    img = np.stack([grad, grad ** 1.1, 1 - grad], axis=-1)
    return img.astype(np.float32)


def test_process_deterministic_with_seed():
    img = _photo()
    a = process(img, _profile(), lut=IDENTITY_LUT, seed=11)
    b = process(img, _profile(), lut=IDENTITY_LUT, seed=11)
    assert np.array_equal(a.image, b.image)
    assert a.status == "full"
    assert a.image.shape == img.shape
    assert 0 <= a.image.min() and a.image.max() <= 1


def test_process_applies_grain():
    img = _photo()
    smooth = process(img, _profile(grain_strength=0.0), seed=3)
    grained = process(img, _profile(grain_strength=0.1), seed=3)
    assert not np.allclose(smooth.image, grained.image)


def test_qc_failure_falls_back_without_bad_curve():
    # 极端曲线把画面压成纯黑 → 完整管线与去质感层都失败（输出平坦）
    # → 安全配方（恒等曲线）接管：结果必须仍有内容，绝不能输出全黑
    prof = _profile(
        curve=[[0.0, 0.0], [1.0, 0.0]],
        grain_strength=0.2,
    )
    img = _photo()
    out = process(img, prof, lut=IDENTITY_LUT, seed=9)
    assert out.status in ("safe_profile", "no_texture")
    assert out.image.std() > 0.1  # 内容还在，没有静默输出废片
    assert out.qc_reasons  # 记录了失败原因


def test_total_failure_keeps_original_and_marks_unprocessed():
    # 安全配方也失败（例如 LUT 把输出压平）→ 保留原图并明确标记
    bad_lut = np.zeros((2, 2, 2, 3), dtype=np.float32)  # 全黑 LUT
    img = _photo()
    out = process(img, _profile(), lut=bad_lut, seed=5)
    assert out.status == "unprocessed"
    assert np.array_equal(out.image, img)  # 原图保留
