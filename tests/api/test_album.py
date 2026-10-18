import time

from tests.api.conftest import make_png, open_roll


def _upload(client, film=None, live=False):
    files = {"file": ("a.png", make_png(), "image/png")}
    if live:
        files["live"] = ("l.webm", b"\x1a\x45\xdf\xa3fake", "video/webm")
    data = {} if film is None else {"film_id": film}
    return client.post("/api/photos", files=files, data=data).json()["id"]


def _wait_task(client, task_id, timeout=30.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        body = client.get(f"/api/tasks/{task_id}").json()
        if body["status"] in ("done", "failed"):
            return body
        time.sleep(0.05)
    raise AssertionError("task timeout")


def test_group_by_day(client):
    _upload(client, film="testfilm")
    _upload(client)
    body = client.get("/api/photos?group_by=day").json()
    assert len(body["days"]) == 1
    day = body["days"][0]
    assert len(day["photos"]) == 2
    assert all("rendered_url" in p and "orientation" in p for p in day["photos"])


def test_geo_only_returns_positioned(client):
    _upload(client)
    assert client.get("/api/photos/geo").json() == {"points": []}


def test_regrade_non_destructive(client):
    pid = _upload(client, film="testfilm")
    resp = client.post(f"/api/photos/{pid}/film", json={"film_id": None})
    assert resp.status_code == 200
    r2 = resp.json()
    assert r2["film_id"] is None and r2["rendered_url"]  # 去滤镜 = 原图重存
    assert client.post(f"/api/photos/{pid}/film",
                       json={"film_id": "nope"}).status_code == 400


def test_regrade_rejects_film_raw(client):
    """胶片模式照片（mode=film_raw）不允许重调（决策 #8）。
    决策 #30：拍摄中卷的照片对所有相册查询不可见，故先冲洗封卷，
    再从 /api/photos 取到该照片验证重调 409。"""
    rid = open_roll(client)
    client.post(f"/api/rolls/{rid}/shoot",
                files={"file": ("a.png", make_png(), "image/png")})
    task_id = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    assert _wait_task(client, task_id)["status"] == "done"
    pid = client.get("/api/photos").json()["photos"][0]["id"]
    assert client.post(f"/api/photos/{pid}/film",
                       json={"film_id": "testfilm"}).status_code == 409


def test_photo_note(client):
    pid = _upload(client)
    r = client.patch(f"/api/photos/{pid}/note", json={"note": "黄昏的海"})
    assert r.status_code == 200 and r.json()["note"] == "黄昏的海"


def test_preview_returns_png_without_persisting(client):
    before = len(client.get("/api/photos").json()["photos"])
    resp = client.post("/api/preview",
                       files={"file": ("a.png", make_png(), "image/png")},
                       data={"film_id": "testfilm"})
    assert resp.status_code == 200 and resp.headers["content-type"] == "image/png"
    assert len(client.get("/api/photos").json()["photos"]) == before  # 不入库


def test_live_video_saved(client):
    pid = _upload(client, live=True)
    assert client.get(f"/api/photos/{pid}").json()["live_video_path"]


def test_trips_crud_and_assign(client):
    p1, p2 = _upload(client), _upload(client)
    tid = client.post("/api/trips", json={
        "name": "京都", "start_date": "2026-10-01", "end_date": "2026-10-05",
    }).json()["id"]
    client.post(f"/api/trips/{tid}/assign", json={"photo_ids": [p1, p2]})
    trip = client.get(f"/api/trips/{tid}").json()
    assert trip["name"] == "京都" and len(trip["photos"]) == 2
    client.post(f"/api/trips/{tid}/assign", json={"photo_ids": [p1], "remove": True})
    assert len(client.get(f"/api/trips/{tid}").json()["photos"]) == 1
    listed = client.get("/api/trips").json()["trips"]
    assert listed[0]["photo_count"] == 1
