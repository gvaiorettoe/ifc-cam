import numpy as np

from app.film_engine.color import (
    apply_curve,
    apply_lut,
    identity_cube_text,
    parse_cube,
)


def test_parse_cube_identity_roundtrip():
    lut = parse_cube(identity_cube_text(4))
    assert lut.shape == (4, 4, 4, 3)
    # [b, g, r] 索引约定：蓝通道最快定位
    assert np.allclose(lut[3, 0, 0], [0.0, 0.0, 1.0])
    assert np.allclose(lut[0, 3, 0], [0.0, 1.0, 0.0])
    assert np.allclose(lut[0, 0, 3], [1.0, 0.0, 0.0])


def test_parse_cube_rejects_1d_lut():
    text = "LUT_1D_SIZE 4\n0.0 0.0 0.0\n0.3 0.3 0.3\n0.7 0.7 0.7\n1.0 1.0 1.0\n"
    try:
        parse_cube(text)
        raise AssertionError("should reject LUT_1D")
    except ValueError as e:
        assert "1D" in str(e)


def test_parse_cube_rejects_nondefault_domain():
    text = "DOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 64.0 64.0 64.0\n" + identity_cube_text(2)
    try:
        parse_cube(text)
        raise AssertionError("should reject non-default DOMAIN")
    except ValueError as e:
        assert "DOMAIN" in str(e)


def test_parse_cube_rejects_bad_count_and_nonfinite():
    try:
        parse_cube("LUT_3D_SIZE 2\n0 0 0\n1 1 1\n")  # 只有 2 条，应 8 条
        raise AssertionError("should reject wrong entry count")
    except ValueError as e:
        assert "条目" in str(e) or "entries" in str(e)
    try:
        parse_cube(identity_cube_text(2).replace("1.000000", "nan", 1))
        raise AssertionError("should reject non-finite")
    except ValueError:
        pass


def test_apply_identity_lut_is_noop():
    rng = np.random.default_rng(7)
    img = rng.random((8, 8, 3), dtype=np.float32)
    lut = parse_cube(identity_cube_text(17))
    out = apply_lut(img, lut)
    assert np.allclose(out, img, atol=1e-3)


def test_apply_lut_pure_colors():
    lut = parse_cube(identity_cube_text(17))
    img = np.zeros((1, 3, 3), dtype=np.float32)
    img[0, 0] = [1.0, 0.0, 0.0]
    img[0, 1] = [0.0, 1.0, 0.0]
    img[0, 2] = [0.0, 0.0, 1.0]
    out = apply_lut(img, lut)
    assert np.allclose(out, img, atol=1e-3)


def test_apply_curve_endpoints_and_midpoint():
    img = np.full((1, 3, 3), 0.5, dtype=np.float32)
    out = apply_curve(img, [[0.0, 0.0], [0.5, 0.8], [1.0, 1.0]])
    assert np.allclose(out, 0.8, atol=1e-6)
