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


# —— G1-FMT1：.cube 变体兼容与 .3dl 扩展 ——

def test_parse_cube_accepts_common_variants():
    from app.film_engine.color import parse_cube as pc
    body = ("TITLE \"QA\"\n# 注释行\nDOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 1.0 1.0 1.0\n"
            + identity_cube_text(2))
    lut = pc("\ufeff" + body)          # UTF-8 BOM
    assert lut.shape == (2, 2, 2, 3)
    assert np.allclose(lut[1, 1, 1], [1, 1, 1])


def test_parse_cube_errors_are_chinese():
    from app.film_engine.color import parse_cube as pc
    for bad in ("TITLE \"only\"\n", "LUT_3D_SIZE\n", "LUT_3D_SIZE x\n"):
        try:
            pc(bad)
            raise AssertionError("should reject")
        except ValueError as e:
            assert any("一" <= ch <= "鿿" for ch in str(e)), str(e)


def test_parse_3dl_identity_matches_cube():
    from app.film_engine.color import identity_3dl_text, parse_3dl
    cube_lut = parse_cube(identity_cube_text(4))
    lut = parse_3dl(identity_3dl_text(4))
    assert lut.shape == (4, 4, 4, 3)
    # 与 .cube 恒等 LUT 同轴序同结果（量化误差 ±1/1023）
    assert np.allclose(lut, cube_lut, atol=1e-3)
    img = np.array([[[0.2, 0.5, 0.8], [0.9, 0.1, 0.4]]], dtype=np.float32)
    assert np.allclose(apply_lut(img, lut), apply_lut(img, cube_lut), atol=2e-3)


def test_parse_3dl_axis_order_swap_rb():
    """轴序验证：构造 R/B 互换的 .3dl，红像素应变蓝、蓝像素应变红。"""
    from app.film_engine.color import parse_3dl
    lines = ["3DMESH", "Mesh 8 8"]
    for b in (0, 255):
        for g in (0, 255):
            for r in (0, 255):
                lines.append(f"{b} {g} {r}")   # out = (b, g, r)：R/B 互换
    lut = parse_3dl("\n".join(lines) + "\n")
    img = np.array([[[1.0, 0.0, 0.0], [0.0, 0.0, 1.0]]], dtype=np.float32)  # 纯红、纯蓝
    out = apply_lut(img, lut)
    assert np.allclose(out[0, 0], [0, 0, 1], atol=1e-6)   # 红 → 蓝
    assert np.allclose(out[0, 1], [1, 0, 0], atol=1e-6)   # 蓝 → 红


def test_parse_3dl_rejects_bad_files():
    from app.film_engine.color import parse_3dl
    cases = [
        "3DMESH\n0 0 0\n1 1 1\n",                       # 条目数非立方数
        "Mesh 8 4\n" + "0 0 0\n" * 8,                   # 位深越界
        "3DMESH\nMesh 8 10\n" + "0 0 0\n" * 8,          # 8 条 = 2³ 但……合法！应通过，不在此例
        "3DMESH\nMesh 8 10\n" + "-1 0 0\n" * 8,         # 负值
        "3DMESH\nMesh 8 10\n" + "2048 0 0\n" * 8,       # 超位深上限
        "\ufeff只是文本\n",                              # 空文件级垃圾
    ]
    for i, text in enumerate(cases):
        if i == 2:   # 合法对照：不应抛错
            parse_3dl(text)
            continue
        try:
            parse_3dl(text)
            raise AssertionError(f"case {i} should reject")
        except ValueError as e:
            assert any("一" <= ch <= "鿿" for ch in str(e)), f"case {i}: {e}"


# —— 2026-10-21 主流格式扩展：.spi3d 与 Hald CLUT PNG ——

def test_parse_spi3d_identity_matches_cube():
    from app.film_engine.color import identity_spi3d_text, parse_spi3d
    cube_lut = parse_cube(identity_cube_text(4))
    lut = parse_spi3d(identity_spi3d_text(4))
    assert lut.shape == (4, 4, 4, 3)
    assert np.allclose(lut, cube_lut, atol=1e-3)
    img = np.array([[[0.2, 0.5, 0.8], [0.9, 0.1, 0.4]]], dtype=np.float32)
    assert np.allclose(apply_lut(img, lut), apply_lut(img, cube_lut), atol=1e-3)


def test_parse_spi3d_axis_order_swap_rb():
    """轴序验证：构造 R/B 互换的 .spi3d，红像素应变蓝、蓝像素应变红。"""
    from app.film_engine.color import parse_spi3d
    lines = ["SPILUT 1.0", "3 3", "2"]
    for b in (0.0, 1.0):
        for g in (0.0, 1.0):
            for r in (0.0, 1.0):
                lines.append(f"{r} {g} {b} {b} {g} {r}")   # 输入规范、输出 R/B 互换
    lut = parse_spi3d("\n".join(lines) + "\n")
    img = np.array([[[1.0, 0.0, 0.0], [0.0, 0.0, 1.0]]], dtype=np.float32)  # 纯红、纯蓝
    out = apply_lut(img, lut)
    assert np.allclose(out[0, 0], [0, 0, 1], atol=1e-6)   # 红 → 蓝
    assert np.allclose(out[0, 1], [1, 0, 0], atol=1e-6)   # 蓝 → 红


def test_parse_spi3d_rejects_bad_files():
    from app.film_engine.color import identity_spi3d_text, parse_spi3d
    swapped = identity_spi3d_text(2).strip().split("\n")
    swapped[3], swapped[4] = swapped[4], swapped[3]       # 两行换位 → 输入网格失序
    out_of_range = identity_spi3d_text(2).strip().split("\n")
    out_of_range[-1] = "1.000000 1.000000 1.000000 1.500000 1.000000 1.000000"
    cases = [
        "只是文本\n1 2 3\n",                                # 无 SPILUT 头
        "SPILUT 1.0\n3 3\n",                                # 缺网格尺寸
        "SPILUT 1.0\n3 3\n65\n" + "0 0 0 0 0 0\n" * 8,      # 尺寸越界
        "SPILUT 1.0\n3 3\n2\n0 0 0 0 0 0\n",                # 条目数不足
        "\n".join(swapped),                                 # 输入网格非规范（轴序不明）
        "\n".join(out_of_range),                            # 输出超出 [0,1]
        identity_spi3d_text(2).replace("0.000000", "nan", 1),  # 非有限值
    ]
    for i, text in enumerate(cases):
        try:
            parse_spi3d(text)
            raise AssertionError(f"case {i} should reject")
        except ValueError as e:
            assert any("一" <= ch <= "鿿" for ch in str(e)), f"case {i}: {e}"


def test_parse_hald_clut_identity_matches_cube():
    from app.film_engine.color import identity_hald_clut_png_bytes, parse_hald_clut_png
    lut = parse_hald_clut_png(identity_hald_clut_png_bytes(2))   # Level 2 → N=4
    cube_lut = parse_cube(identity_cube_text(4))
    assert lut.shape == (4, 4, 4, 3)
    assert np.allclose(lut, cube_lut, atol=1 / 255 + 1e-3)   # 8-bit 量化容差
    img = np.array([[[0.2, 0.5, 0.8], [0.9, 0.1, 0.4]]], dtype=np.float32)
    assert np.allclose(apply_lut(img, lut), apply_lut(img, cube_lut), atol=1 / 255 + 2e-3)


def test_parse_hald_clut_axis_order_swap_rb():
    """构造 R/B 互换的 Hald 图：红像素应变蓝、蓝像素应变红。"""
    from io import BytesIO

    from PIL import Image

    from app.film_engine.color import parse_hald_clut_png
    level, n = 2, 4
    s = level ** 3
    ys, xs = np.mgrid[0:s, 0:s]
    grid = np.stack([(xs // n) + (ys // n) * level, ys % n, xs % n], axis=-1)  # out=(b,g,r)
    px = (grid.astype(np.float32) / (n - 1) * 255.0).round().astype(np.uint8)
    buf = BytesIO()
    Image.fromarray(px, "RGB").save(buf, format="PNG")
    lut = parse_hald_clut_png(buf.getvalue())
    img = np.array([[[1.0, 0.0, 0.0], [0.0, 0.0, 1.0]]], dtype=np.float32)
    out = apply_lut(img, lut)
    assert np.allclose(out[0, 0], [0, 0, 1], atol=1 / 255 + 1e-3)   # 红 → 蓝
    assert np.allclose(out[0, 1], [1, 0, 0], atol=1 / 255 + 1e-3)   # 蓝 → 红


def test_parse_hald_clut_rejects_bad_files():
    from io import BytesIO

    from PIL import Image

    from app.film_engine.color import parse_hald_clut_png

    def png_of(w, h):
        buf = BytesIO()
        Image.new("RGB", (w, h), (0, 0, 0)).save(buf, format="PNG")
        return buf.getvalue()

    cases = [
        b"not a png at all",   # 解码失败
        png_of(8, 4),          # 非正方形
        png_of(100, 100),      # 边长非立方数
        png_of(729, 729),      # Level 9 → N=81，超 64 上限
    ]
    for i, data in enumerate(cases):
        try:
            parse_hald_clut_png(data)
            raise AssertionError(f"case {i} should reject")
        except ValueError as e:
            assert any("一" <= ch <= "鿿" for ch in str(e)), f"case {i}: {e}"
