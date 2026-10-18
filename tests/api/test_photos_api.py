import io
import shutil
from pathlib import Path

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.config import get_settings
from app.main import create_app


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "data"))
    # 测试用 films 目录放一份 nuanyang400.yaml
    src = Path("films/nuanyang400.yaml")
    films_dir = tmp_path / "data" / "films"
    films_dir.mkdir(parents=True)
    shutil.copy(src, films_dir / "nuanyang400.yaml")
    app = create_app()
    with TestClient(app) as c:
        yield c


def _png_bytes(v: float = 0.5) -> bytes:
    arr = np.full((24, 24, 3), v, dtype=np.float32)
    buf = io.BytesIO()
    Image.fromarray((arr * 255).astype(np.uint8)).save(buf, format="PNG")
    return buf.getvalue()


def test_upload_without_film(client):
    resp = client.post("/api/photos", files={"file": ("a.png", _png_bytes(), "image/png")})
    assert resp.status_code == 200
    body = resp.json()
    assert body["id"] >= 1
    assert body["rendered_url"].startswith("rendered/")
    assert body["render_status"] == "full"
    # 渲染文件可通过 /media 访问
    got = client.get(f"/media/{body['rendered_url']}")
    assert got.status_code == 200


def test_upload_with_film(client):
    resp = client.post(
        "/api/photos",
        files={"file": ("a.png", _png_bytes(0.6), "image/png")},
        data={"film_id": "nuanyang400"},
    )
    assert resp.status_code == 200
    assert resp.json()["rendered_url"].endswith(".png")


def test_database_not_served_over_http(client):
    # 技术修正 #7：数据库绝不可经 HTTP 访问
    assert client.get("/media/app.db").status_code == 404
    assert client.get("/media/../app.db").status_code in (404, 400)


def test_upload_with_unknown_film_400(client):
    resp = client.post(
        "/api/photos",
        files={"file": ("a.png", _png_bytes(), "image/png")},
        data={"film_id": "nope"},
    )
    assert resp.status_code == 400


def test_list_films(client):
    resp = client.get("/api/films")
    assert resp.status_code == 200
    films = resp.json()
    assert any(f["id"] == "nuanyang400" for f in films)
    assert films[0]["name"]
