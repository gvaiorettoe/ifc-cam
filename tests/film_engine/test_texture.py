import numpy as np

from app.film_engine.texture import add_grain, add_halation


def _flat(v=0.4):
    return np.full((32, 32, 3), v, dtype=np.float32)


def test_grain_zero_strength_is_noop():
    img = _flat()
    out = add_grain(img, 0.0, 3, np.random.default_rng(1))
    assert np.array_equal(out, img)


def test_grain_adds_noise_and_is_seeded():
    img = _flat()
    out1 = add_grain(img, 0.08, 3, np.random.default_rng(42))
    out2 = add_grain(img, 0.08, 3, np.random.default_rng(42))
    assert out1.std() > img.std()
    assert np.array_equal(out1, out2)  # 同种子可复现


def test_grain_stronger_in_shadows():
    dark = _flat(0.1)
    bright = _flat(0.9)
    rng_a, rng_b = np.random.default_rng(5), np.random.default_rng(5)
    d = np.abs(add_grain(dark, 0.08, 3, rng_a) - dark).mean()
    b = np.abs(add_grain(bright, 0.08, 3, rng_b) - bright).mean()
    assert d > b


def test_halation_tints_highlights_red():
    img = _flat(0.2)
    img[4:8, 4:8] = 1.0  # 高光块
    out = add_halation(img, 0.6, 8.0, [1.0, 0.4, 0.25])
    ring = out[8:12, 4:8]  # 高光块边缘的扩散区
    assert ring[..., 0].mean() > img[8:12, 4:8][..., 0].mean()  # 红通道被抬高
    assert ring[..., 0].mean() > ring[..., 2].mean()  # 红多于蓝


def test_halation_zero_strength_is_noop():
    img = _flat()
    out = add_halation(img, 0.0, 8.0, [1.0, 0.4, 0.25])
    assert np.array_equal(out, img)
