import numpy as np

from app.film_engine.exposure import apply_ev, apply_response_curve


def test_ev_plus_one_in_linear_light():
    # sRGB 0.5 → 线性 ≈0.2140；×2 → ≈0.4281；编码回 sRGB ≈ 0.6858
    img = np.full((2, 2, 3), 0.5, dtype=np.float32)
    out = apply_ev(img, 1.0)
    assert np.allclose(out, 0.6858, atol=1e-3)


def test_ev_keeps_highlight_headroom():
    # 0.8 +1EV 在线性空间超过 1，不提前截断：输出应 > 1.0，留给响应曲线滚降
    img = np.full((2, 2, 3), 0.8, dtype=np.float32)
    out = apply_ev(img, 1.0)
    assert out.min() > 1.0


def test_ev_zero_is_noop():
    img = np.array([[[0.2, 0.5, 0.9]]], dtype=np.float32)
    assert np.allclose(apply_ev(img, 0.0), img, atol=1e-6)


def test_response_curve_highlight_rolloff():
    img = np.array([[[1.15, 1.15, 1.15]]], dtype=np.float32)  # 超 1 的高光余量
    curve = [[0.0, 0.0], [0.5, 0.5], [1.0, 0.92], [1.2, 0.98]]
    out = apply_response_curve(img, curve)
    assert out[0, 0, 0] <= 1.0  # 高光被滚降压回
    assert out[0, 0, 0] > 0.9
