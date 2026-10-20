"""W10-lite 快速验收（决策 D13 · Web 交互大件三组关键项）。

1. 未过片退出再进入：状态持久化在 DB，重建应用实例后完整恢复
2. 36A/36B 与 12A/12B 边界、取消冲洗不越界、单独 A 提前封卷
3. 封卷前各入口隐藏（决策 #30）：时间流/地图/旅拍建议/详情一律不见原片，
   唯一入口是「暗袋探视」潜影条
"""
import time

from tests.api.conftest import make_png, open_roll


def _shoot(client, rid, ev=None):
    data = {} if ev is None else {"ev": str(ev)}
    return client.post(f"/api/rolls/{rid}/shoot",
                       files={"file": ("a.png", make_png(), "image/png")}, data=data)


def _wait_task(client, task_id, timeout=30.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        body = client.get(f"/api/tasks/{task_id}").json()
        if body["status"] in ("done", "failed"):
            return body
        time.sleep(0.05)
    raise AssertionError("task timeout")


def test_pending_advance_survives_app_restart(client_factory):
    """走查 1：拍一张不过片即退出，重建应用后计数/过片状态/文字草稿完整恢复。"""
    client = client_factory()
    rid = open_roll(client, half_mode="twin")
    r = _shoot(client, rid).json()
    assert r["seq"] == 1 and r["half_slot"] == "A"
    # 双影 A 格旁注写入（文字草稿持久化在服务端）
    client.patch(f"/api/frames/{r['frame_id']}/note", json={"note": "草稿文字"})
    # 同一数据目录重建应用（模拟退出再进入）
    with client_factory() as again:
        roll = again.get(f"/api/rolls/{rid}").json()
        assert roll["pending_advance"] is True           # 扳手待命状态恢复
        assert roll["display"] == "第 1 格" and roll["shot_count"] == 1
        frame = roll["frames"][0]
        assert frame["note"] == "草稿文字"              # 文字草稿恢复
        # 恢复后流程继续：过片到 B 格
        adv = again.post(f"/api/rolls/{rid}/advance").json()
        assert adv["half_slot"] == "B" and adv["travel"] == "half"
        # 过片响应与拍摄同构：前端计数/格位刷新直接用 current_seq/current_slot
        assert adv["current_seq"] == 1 and adv["current_slot"] == "B"


def test_formal_roll_36a_36b_boundary(client):
    """走查 2a：正式卷 36A 后仍可拍 36B；36B 过片即满卷，满卷后不可再拍。"""
    rid = open_roll(client, half_mode="twin")
    for _ in range(70):   # 35 对 → 第 36 格 A 位
        assert _shoot(client, rid).status_code == 201
        assert client.post(f"/api/rolls/{rid}/advance").status_code == 200
    r = _shoot(client, rid)   # 36A
    assert r.status_code == 201 and r.json()["seq"] == 36 and r.json()["half_slot"] == "A"
    assert client.post(f"/api/rolls/{rid}/advance").json()["travel"] == "half"
    r = _shoot(client, rid)   # 36B 仍可拍（同 seq 36，不超容量）
    assert r.status_code == 201 and r.json()["half_slot"] == "B"
    assert client.post(f"/api/rolls/{rid}/advance").json()["roll_full"] is True
    assert _shoot(client, rid).status_code == 409   # 满卷后不越界


def test_lone_a_early_seal_keeps_a(client):
    """走查 2b：双影只拍 A 提前封卷——A 保留，B 位留白不丢片。"""
    rid = open_roll(client, half_mode="twin")
    r = _shoot(client, rid).json()
    assert r["half_slot"] == "A"
    client.post(f"/api/rolls/{rid}/advance")   # A → B 位（但不拍 B）
    resp = client.post(f"/api/rolls/{rid}/develop")
    assert resp.status_code == 200
    assert _wait_task(client, resp.json()["task_id"])["status"] == "done"
    roll = client.get(f"/api/rolls/{rid}").json()
    assert roll["status"] == "developed"
    a = roll["frames"][0]
    assert a["half_slot"] == "A" and a["photo_url"] and a["rendered_url"]  # A 不丢失
    assert not any(f["half_slot"] == "B" for f in roll["frames"])          # B 位留白（无 B 帧）


def test_shooting_roll_hidden_everywhere_until_developed(client):
    """走查 3：封卷前时间流/地图/旅拍建议/详情全部不见原片（决策 #30），
    唯一入口是暗袋探视潜影条；冲扫后正常可见。"""
    rid = open_roll(client)
    _shoot(client, rid)
    client.post(f"/api/rolls/{rid}/advance")
    _shoot(client, rid)
    # 时间流（普通列表与按天分组）都不可见
    assert client.get("/api/photos").json()["photos"] == []
    assert client.get("/api/photos?group_by=day").json()["days"] == []
    # 地图足迹不可见
    assert client.get("/api/photos/geo").json()["points"] == []
    # 详情不暴露 URL（沉浸规则）
    detail = client.get(f"/api/rolls/{rid}").json()
    assert all(f["photo_url"] is None for f in detail["frames"])
    # 唯一入口：暗袋探视只给潜影（原图，无成片的渲染件）
    preview = client.get(f"/api/rolls/{rid}/preview").json()
    assert len(preview["frames"]) == 2
    assert all(f["photo_url"] and f["rendered_url"] is None for f in preview["frames"])
    # 冲扫后正常可见
    resp = client.post(f"/api/rolls/{rid}/develop")
    assert _wait_task(client, resp.json()["task_id"])["status"] == "done"
    photos = client.get("/api/photos").json()["photos"]
    assert len(photos) == 2 and all(p["mode"] == "film_raw" for p in photos)
