import io

import pytest
from fastapi.testclient import TestClient
from PIL import Image

TESTFILM_YAML = """\
id: testfilm
name: Test Film
iso: 400
kind: builtin
lut_file: null
ev_bias: 0.0
curve: [[0.0, 0.0], [1.0, 1.0]]
grain_strength: 0.0
grain_size: 1
halation_enabled: false
description: 测试卷
"""


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "data"))
    from app.config import get_settings
    from app.main import create_app

    settings = get_settings()
    (settings.films_dir / "testfilm.yaml").write_text(TESTFILM_YAML, encoding="utf-8")
    app = create_app()
    # with 形式：portal 常驻驱动事件循环，冲扫后台协程（asyncio.create_task）才能推进
    with TestClient(app) as c:
        yield c


@pytest.fixture()
def client_factory(tmp_path, monkeypatch):
    """同一数据目录可重复重建应用的工厂（验收用：模拟退出再进入）。"""
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "data"))
    from app.config import get_settings
    from app.main import create_app

    settings = get_settings()
    (settings.films_dir / "testfilm.yaml").write_text(TESTFILM_YAML, encoding="utf-8")

    def make():
        app = create_app()
        return TestClient(app)

    return make


def make_png(color=(200, 120, 80), size=(32, 24)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, color).save(buf, format="PNG")
    return buf.getvalue()


def open_roll(client, half_mode="full") -> int:
    resp = client.post("/api/rolls", json={
        "film_id": "testfilm", "half_mode": half_mode, "name": "测试卷",
    })
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]
