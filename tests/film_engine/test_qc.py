import numpy as np

from app.film_engine.qc import check


def _gradient():
    x = np.linspace(0, 1, 64, dtype=np.float32)
    grad = np.tile(x[None, :], (64, 1))
    return np.stack([grad, grad, grad], axis=-1)


def test_normal_render_passes():
    original = _gradient()
    rendered = np.clip(original * 0.95 + 0.02, 0, 1)
    result = check(original, rendered)
    assert result.passed
    assert result.reasons == []


def test_nonfinite_fails():
    rendered = _gradient()
    rendered[0, 0, 0] = np.nan
    result = check(_gradient(), rendered)
    assert not result.passed
    assert any("非有限" in r for r in result.reasons)


def test_flattened_output_fails():
    # 原图有内容，渲染被压成纯黑一片 → 技术错误
    result = check(_gradient(), np.zeros((64, 64, 3), dtype=np.float32))
    assert not result.passed
    assert any("平坦" in r or "动态范围" in r for r in result.reasons)


def test_dark_original_not_failed():
    # 剪影场景：原图本身就暗、渲染更暗 → 不判失败（风格，最多警告）
    dark = np.full((64, 64, 3), 0.05, dtype=np.float32)
    darker = np.full((64, 64, 3), 0.01, dtype=np.float32)
    result = check(dark, darker)
    assert result.passed


def test_bright_scene_drift_is_warning_not_failure():
    # 雪景高调渲染：亮度漂移大但画面有内容 → 通过，带警告
    original = _gradient() * 0.6
    rendered = np.clip(original + 0.35, 0, 1)
    result = check(original, rendered)
    assert result.passed
    assert any("亮度漂移" in w for w in result.warnings)
