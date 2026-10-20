"""G1-FMT1 / G1-FMT2：LUT 与照片导入格式的支持矩阵测试。

矩阵结论（详见 交接文档/格式支持矩阵.md）：
- LUT：.cube（3D，含 BOM/注释/默认 DOMAIN 变体）与 .3dl 可导入；1D/2D、非默认 DOMAIN、
  .look/.spi3d/Hald 等拒绝并给中文原因；.3dl 入库统一转 .cube。
- 照片：JPEG/PNG/TIFF/WebP/AVIF 解码，EXIF 方向转正；HEIC/RAW/损坏文件 400 中文拒绝；
  导入任一枚举失败不留下半成品胶卷。
"""
import io

import numpy as np
import pytest
from PIL import Image

from app.film_engine.color import identity_3dl_text, identity_cube_text
from tests.api.conftest import make_png, open_roll


def _custom_film(client, filename: str, content: bytes):
    return client.post("/api/films/custom",
                       files={"file": (filename, content, "text/plain")},
                       data={"name": "格式测试卷"})


def test_cube_with_bom_and_comments_accepted(client):
    body = '\ufeffTITLE "QA"\n# comment\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n' + identity_cube_text(2)
    resp = _custom_film(client, "qa.cube", body.encode("utf-8"))
    assert resp.status_code == 201, resp.text
    assert resp.json()["kind"] == "custom"


def test_3dl_accepted_and_stored_as_cube(client):
    resp = _custom_film(client, "qa.3dl", identity_3dl_text(4).encode("utf-8"))
    assert resp.status_code == 201, resp.text
    film_id = resp.json()["id"]
    # 入库统一转 .cube：用它开卷拍摄 → 成片正常（管线只读 .cube）
    rid = client.post("/api/rolls", json={"film_id": film_id, "trial": True}).json()["id"]
    shot = client.post(f"/api/rolls/{rid}/shoot",
                       files={"file": ("a.png", make_png(), "image/png")}, data={"ev": "0"})
    assert shot.status_code == 201


def test_3dl_invalid_rejected_chinese(client):
    resp = _custom_film(client, "qa.3dl", b"3DMESH\nMesh 8 10\n-5 0 0\n" + b"0 0 0\n" * 7)
    assert resp.status_code == 400 and "无法解析" in resp.json()["detail"]


def test_unknown_lut_extension_rejected(client):
    resp = _custom_film(client, "qa.look", identity_cube_text(2).encode())
    assert resp.status_code == 400 and "暂不支持的 LUT 格式" in resp.json()["detail"]


def test_failed_lut_import_leaves_no_film(client):
    before = len(client.get("/api/films").json())
    resp = _custom_film(client, "qa.cube", b"LUT_1D_SIZE 4\n0 0 0\n1 1 1\n")
    assert resp.status_code == 400
    assert len(client.get("/api/films").json()) == before   # 无半成品胶卷


def _make(fmt: str, size=(32, 24), **kw) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, (120, 80, 40)).save(buf, format=fmt, **kw)
    return buf.getvalue()


@pytest.mark.parametrize("fmt,ext", [("JPEG", "jpg"), ("PNG", "png"), ("TIFF", "tiff"), ("WEBP", "webp")])
def test_photo_formats_accepted(client, fmt, ext):
    resp = client.post("/api/photos", files={"file": (f"q.{ext}", _make(fmt), "image/auto")})
    assert resp.status_code == 200, resp.text


def test_avif_accepted_when_codec_present(client):
    try:
        data = _make("AVIF")
    except Exception:
        pytest.skip("本机 Pillow 无 AVIF 编码器（仅读取支持另记）")
    resp = client.post("/api/photos", files={"file": ("q.avif", data, "image/avif")})
    assert resp.status_code == 200, resp.text


def test_heic_and_garbage_rejected_with_chinese_400(client):
    for name, data in (("q.heic", b"\x00\x00\x00\x18ftypheic\x00"), ("q.png", b"not an image")):
        resp = client.post("/api/photos", files={"file": (name, data, "image/auto")})
        assert resp.status_code == 400, name
        assert "无法解码" in resp.json()["detail"]


def test_exif_orientation_transposed_on_decode(client):
    """EXIF orientation=6 的横拍 JPEG：入库尺寸应按转正后的竖幅。"""
    exif = Image.Exif()
    exif[274] = 6
    data = _make("JPEG", size=(32, 24), exif=exif)
    resp = client.post("/api/photos", files={"file": ("q.jpg", data, "image/jpeg")})
    assert resp.status_code == 200, resp.text
    photo = client.get(f"/api/photos/{resp.json()['id']}").json()
    assert (photo["pixel_width"], photo["pixel_height"]) == (24, 32)   # 转正为竖幅


def test_import_rollback_leaves_no_partial_roll(client):
    before = len(client.get("/api/rolls").json()["rolls"])
    resp = client.post("/api/rolls/import", files=[
        ("files", ("a.png", make_png(), "image/png")),
        ("files", ("b.heic", b"\x00\x00\x00\x18ftypheic\x00", "image/heic")),
    ], data={"name": "回滚测试卷"})
    assert resp.status_code == 400 and "无法解码" in resp.json()["detail"]
    assert len(client.get("/api/rolls").json()["rolls"]) == before   # 无半成品
