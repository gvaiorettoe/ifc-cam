from tests.api.conftest import make_png, open_roll


def _shoot(client, rid, ev=None, color=(200, 120, 80)):
    data = {} if ev is None else {"ev": str(ev)}
    return client.post(
        f"/api/rolls/{rid}/shoot",
        files={"file": ("a.png", make_png(color), "image/png")},
        data=data,
    )


def test_shoot_advance_cycle_no_preview(client):
    rid = open_roll(client)
    r = _shoot(client, rid)
    assert r.status_code == 201
    body = r.json()
    assert body["display"] == "第 1 格" and body["half_type"] == "full"
    assert body["shot_count"] == 1
    assert "rendered_url" not in body and "photo_url" not in body  # 不预览
    # 未过片再拍 → 409
    assert _shoot(client, rid).status_code == 409
    adv = client.post(f"/api/rolls/{rid}/advance").json()
    assert adv["travel"] == "full" and adv["display"] == "第 2 格"
    assert adv["shot_count"] == 1 and adv["roll_full"] is False
    assert _shoot(client, rid).status_code == 201


def test_shooting_roll_hides_photos_preview_reveals(client):
    """决策 #30：拍摄中卷 detail 不带照片 URL；preview 显式入口可见。"""
    rid = open_roll(client)
    client.post(f"/api/rolls/{rid}/shoot",
                files={"file": ("a.png", make_png(), "image/png")})
    detail = client.get(f"/api/rolls/{rid}").json()
    assert len(detail["frames"]) == 1
    assert detail["frames"][0]["photo_url"] is None  # 沉浸规则：不可见
    preview = client.get(f"/api/rolls/{rid}/preview")
    assert preview.status_code == 200
    assert preview.json()["frames"][0]["photo_url"].startswith("originals/")


def test_ev_range_validated(client):
    rid = open_roll(client)
    assert _shoot(client, rid, ev=-3.1).status_code == 400
    assert _shoot(client, rid, ev=3.1).status_code == 400
    assert _shoot(client, rid, ev=3.0).status_code == 201


def test_note_mode_blank_not_blocking_then_write(client):
    """随手记：暂存空白可直接过片，封卷前随时补写（决策 #29）。"""
    rid = open_roll(client, half_mode="note")
    r = _shoot(client, rid).json()
    assert r["half_type"] == "note" and r["note_status"] == "blank"
    adv = client.post(f"/api/rolls/{rid}/advance")  # 不写字也能过片
    assert adv.status_code == 200 and adv.json()["travel"] == "full"
    f = client.patch(f"/api/frames/{r['frame_id']}/note",
                     json={"note": "第一张"}).json()
    assert f["note"] == "第一张" and f["note_status"] == "written"
    # 封卷前写 archive_note → 409
    resp = client.patch(f"/api/frames/{r['frame_id']}/note",
                        json={"archive_note": "太早了"})
    assert resp.status_code == 409


def test_twin_path_and_no_note_on_twin(client):
    """双影：A 拍完必须拍 B；双影格不能写字（决策 #29）。"""
    rid = open_roll(client, half_mode="twin")
    ra = _shoot(client, rid).json()
    assert ra["half_slot"] == "A"
    adv = client.post(f"/api/rolls/{rid}/advance").json()
    assert adv["travel"] == "half" and adv["display"] == "第 1 格·B"
    rb = _shoot(client, rid).json()
    assert rb["half_slot"] == "B"
    resp = client.patch(f"/api/frames/{rb['frame_id']}/note", json={"note": "补"})
    assert resp.status_code == 409  # 双影格永远无文字
    adv2 = client.post(f"/api/rolls/{rid}/advance").json()
    assert adv2["travel"] == "half" and adv2["display"] == "第 2 格"


def test_mode_switch_rules(client):
    rid = open_roll(client, half_mode="full")
    resp = client.patch(f"/api/rolls/{rid}/mode", json={"half_mode": "twin"})
    assert resp.status_code == 200 and resp.json()["half_mode"] == "twin"
    _shoot(client, rid)
    # 已拍未过片 → 409
    assert client.patch(f"/api/rolls/{rid}/mode",
                        json={"half_mode": "note"}).status_code == 409
    client.post(f"/api/rolls/{rid}/advance")  # 到 B 格
    assert client.patch(f"/api/rolls/{rid}/mode",
                        json={"half_mode": "note"}).status_code == 409


def test_roll_full_then_409(client):
    rid = open_roll(client)
    for _ in range(36):
        assert _shoot(client, rid).status_code == 201
        adv = client.post(f"/api/rolls/{rid}/advance")
    assert adv.json()["roll_full"] is True
    assert _shoot(client, rid).status_code == 409


def test_twin_36a_then_36b(client):
    """36A 双影拍完仍可拍 36B（GPT 验收项）。"""
    rid = open_roll(client, half_mode="twin")
    for _ in range(35):  # 拍完 35 张底片
        _shoot(client, rid); client.post(f"/api/rolls/{rid}/advance")
        _shoot(client, rid); client.post(f"/api/rolls/{rid}/advance")
    _shoot(client, rid)  # 36A
    client.post(f"/api/rolls/{rid}/advance")
    assert _shoot(client, rid).status_code == 201  # 36B 仍可拍
    adv = client.post(f"/api/rolls/{rid}/advance").json()
    assert adv["roll_full"] is True
    assert _shoot(client, rid).status_code == 409
