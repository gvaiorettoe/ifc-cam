import json

from tests.api.conftest import make_png


def _files(names_colors):
    return [
        ("files", (name, make_png(color), "image/png"))
        for name, color in names_colors
    ]


def test_import_roll_with_archive(client):
    resp = client.post(
        "/api/rolls/import",
        files=_files([("b.png", (1, 2, 3)), ("a.png", (4, 5, 6))]),
        data={
            "order": json.dumps(["a.png", "b.png"]),
            "name": "京都之行", "film_stock": "135 彩色负片",
            "film_info": "Kodak Portra 400", "format": "135",
            "camera": "Contax T2", "shoot_started_at": "2026-09-01",
            "dev_process": "C-41", "dev_machine": "诺日士", "dev_lab": "XX 冲扫",
            "developed_at": "2026-09-10",
        },
    )
    assert resp.status_code == 201, resp.text
    rid = resp.json()["id"]
    detail = client.get(f"/api/rolls/{rid}").json()
    assert detail["kind"] == "imported" and detail["status"] == "developed"
    assert detail["shot_count"] == 2
    assert detail["archive"]["camera"] == "Contax T2"
    assert detail["archive"]["dev_process"] == "C-41"
    # 顺序按 order：a.png 是 seq 1
    assert [f["seq"] for f in detail["frames"]] == [1, 2]
    for fr in detail["frames"]:
        assert fr["rendered_url"] is None  # 导入不调色
        assert fr["photo_url"]


def test_import_defaults_and_no_order(client):
    resp = client.post("/api/rolls/import", files=_files([("x.png", (9, 9, 9))]))
    assert resp.status_code == 201
    detail = client.get(f"/api/rolls/{resp.json()['id']}").json()
    assert detail["name"] and detail["frames"][0]["seq"] == 1


def test_import_over_capacity_400(client):
    files = _files([(f"{i:02d}.png", (i, i, i)) for i in range(37)])
    assert client.post("/api/rolls/import", files=files).status_code == 400


def test_import_empty_400_and_bad_order_400(client):
    assert client.post("/api/rolls/import", files=[]).status_code == 422
    resp = client.post(
        "/api/rolls/import",
        files=_files([("a.png", (1, 1, 1))]),
        data={"order": json.dumps(["ghost.png"])},
    )
    assert resp.status_code == 400
