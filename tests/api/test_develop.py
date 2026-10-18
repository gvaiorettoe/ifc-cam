import time

from tests.api.conftest import make_png, open_roll


def _shoot_advance(client, rid, color):
    client.post(f"/api/rolls/{rid}/shoot",
                files={"file": ("a.png", make_png(color), "image/png")})
    client.post(f"/api/rolls/{rid}/advance")


def _wait_task(client, task_id, timeout=30.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        body = client.get(f"/api/tasks/{task_id}").json()
        if body["status"] in ("done", "failed"):
            return body
        time.sleep(0.05)
    raise AssertionError("task timeout")


def test_develop_full_flow(client):
    rid = open_roll(client)
    _shoot_advance(client, rid, (200, 100, 80))
    _shoot_advance(client, rid, (80, 100, 200))
    resp = client.post(f"/api/rolls/{rid}/develop")
    assert resp.status_code == 200
    task_id = resp.json()["task_id"]
    result = _wait_task(client, task_id)
    assert result["status"] == "done"
    assert result["total"] == 2 and result["done_count"] == 2
    roll = client.get(f"/api/rolls/{rid}").json()
    assert roll["status"] == "developed" and roll["developed_at"]
    for fr in roll["frames"]:
        assert fr["rendered_url"], "冲洗后每帧都有成片"
    # 封卷后只读
    assert client.post(
        f"/api/rolls/{rid}/shoot",
        files={"file": ("a.png", make_png(), "image/png")},
    ).status_code == 409
    assert client.post(f"/api/rolls/{rid}/advance").status_code == 409


def test_develop_idempotent(client):
    rid = open_roll(client)
    _shoot_advance(client, rid, (1, 2, 3))
    t1 = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    t2 = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    assert t1 == t2  # 重复调用返回同一任务（任务入库）
    _wait_task(client, t1)
    again = client.post(f"/api/rolls/{rid}/develop").json()
    assert again == {"task_id": None, "status": "developed"}


def test_develop_empty_roll_409(client):
    rid = open_roll(client)
    assert client.post(f"/api/rolls/{rid}/develop").status_code == 409


def test_develop_allows_blank_note(client):
    """决策 #29：随手记空白不阻塞冲洗，留白是合法结果。"""
    rid = open_roll(client, half_mode="note")
    client.post(f"/api/rolls/{rid}/shoot",
                files={"file": ("a.png", make_png(), "image/png")})
    resp = client.post(f"/api/rolls/{rid}/develop")
    assert resp.status_code == 200
    assert _wait_task(client, resp.json()["task_id"])["status"] == "done"


def test_develop_allows_lone_a_slot(client):
    """双影卷拍完最后一张的 A 格即可封卷：孤 A 保留，B 位空白。"""
    rid = open_roll(client, half_mode="twin")
    client.post(f"/api/rolls/{rid}/shoot",
                files={"file": ("a.png", make_png(), "image/png")})
    assert client.post(f"/api/rolls/{rid}/advance").status_code == 200
    resp = client.post(f"/api/rolls/{rid}/develop")
    assert resp.status_code == 200
    assert _wait_task(client, resp.json()["task_id"])["status"] == "done"


def test_task_persisted_and_404(client):
    rid = open_roll(client)
    _shoot_advance(client, rid, (7, 7, 7))
    task_id = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    body = _wait_task(client, task_id)
    assert body["status"] == "done"  # 从 DB 读到，非内存字典
    assert client.get("/api/tasks/nope").status_code == 404
