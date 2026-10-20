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


def test_develop_preserves_two_half_photos_and_shared_note(client):
    rid = open_roll(client, half_mode="twin")
    first = client.post(f"/api/rolls/{rid}/shoot",
                        files={"file": ("a.png", make_png((200, 80, 80)), "image/png")}).json()
    client.patch(f"/api/frames/{first['frame_id']}/note", json={"note": "同一格的旁注"})
    client.post(f"/api/rolls/{rid}/advance")
    client.post(f"/api/rolls/{rid}/shoot",
                files={"file": ("b.png", make_png((80, 80, 200)), "image/png")})
    task = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    assert _wait_task(client, task)["status"] == "done"
    frames = client.get(f"/api/rolls/{rid}").json()["frames"]
    assert [(f["seq"], f["half_slot"], f["note"]) for f in frames] == [
        (1, "A", "同一格的旁注"), (1, "B", None),
    ]
    assert all(f["rendered_url"] for f in frames)


def test_task_persisted_and_404(client):
    rid = open_roll(client)
    _shoot_advance(client, rid, (7, 7, 7))
    task_id = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    body = _wait_task(client, task_id)
    assert body["status"] == "done"  # 从 DB 读到，非内存字典
    assert client.get("/api/tasks/nope").status_code == 404


def test_develop_progress_exposed_on_roll_summary(client):
    """W3：冲洗中的卷在列表/详情里带冲扫进度，前端不再另查任务。"""
    rid = open_roll(client)
    for color in ((120, 90, 60), (60, 90, 120), (90, 120, 60)):
        _shoot_advance(client, rid, color)
    resp = client.post(f"/api/rolls/{rid}/develop")
    task_id = resp.json()["task_id"]
    # 任务很快，冲洗中窗口是竞态：轮询到进度出现为止（而不是断言单次时序）
    progress = None
    deadline = time.time() + 10
    while time.time() < deadline and progress is None:
        roll = client.get("/api/rolls").json()["rolls"][0]
        if roll["status"] == "developing" and roll.get("develop_progress"):
            progress = roll["develop_progress"]
        else:
            time.sleep(0.02)
    assert progress is not None, "developing 期间应能在卷摘要里读到冲扫进度"
    assert progress["total"] >= 1 and progress["done"] <= progress["total"]
    detail = client.get(f"/api/rolls/{rid}").json()
    if detail["status"] == "developing":
        assert detail["develop_progress"]["total"] == progress["total"]
    result = _wait_task(client, task_id)
    assert result["status"] == "done"
    after = client.get("/api/rolls").json()["rolls"][0]
    assert after["status"] == "developed"


def test_frames_carry_thumbnails_after_develop(client):
    """W4：成片卷的画格带后端缩略图（拉卷缩略导航直接用它，前端不现算大图）。"""
    rid = open_roll(client)
    _shoot_advance(client, rid, (150, 110, 70))
    task_id = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    assert _wait_task(client, task_id)["status"] == "done"
    frames = client.get(f"/api/rolls/{rid}").json()["frames"]
    assert frames and all(f["thumb_url"] for f in frames)
    got = client.get(f"/media/{frames[0]['thumb_url']}")
    assert got.status_code == 200 and len(got.content) > 100


def test_develop_resumes_after_restart_with_partial_progress(client_factory, tmp_path):
    """G5 失败恢复：冲扫中途进程退出，重启后自动续冲——帧不丢、任务收口、卷成片。"""
    import sqlite3
    c1 = client_factory()
    with c1:
        rid = open_roll(c1)
        _shoot_advance(c1, rid, (200, 120, 80))
        _shoot_advance(c1, rid, (80, 120, 200))
    # 模拟中断现场：进程在冲扫中途退出（任务 running、卷 developing、帧未渲染）
    conn = sqlite3.connect(str(tmp_path / "data" / "app.db"))
    conn.execute("UPDATE rolls SET status='developing' WHERE id=?", (rid,))
    cur = conn.execute(
        "INSERT INTO develop_tasks (roll_id,status,total,done_count,failed_count,created_at,updated_at)"
        " VALUES (?,?,?,?,?,?,?)",
        (rid, "running", 2, 1, 0, "2026-10-20T00:00:00", "2026-10-20T00:00:00"))
    task_id = cur.lastrowid
    conn.commit()
    conn.close()
    # 重启：lifespan 把未完成任务重新入队续冲
    c2 = client_factory()
    with c2:
        body = _wait_task(c2, task_id)
        assert body["status"] == "done" and body["failed_count"] == 0
        roll = c2.get(f"/api/rolls/{rid}").json()
        assert roll["status"] == "developed"
        assert all(f["rendered_url"] for f in roll["frames"])   # 两帧都有成片，未丢
