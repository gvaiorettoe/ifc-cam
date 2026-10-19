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


def test_trial_roll_has_twelve_frames_and_is_marked_virtual(client):
    opened = client.post("/api/rolls", json={"film_id": "qingri100", "trial": True})
    assert opened.status_code == 201
    roll = opened.json()
    assert roll["capacity"] == 12 and roll["virtual"] is True
    rid = roll["id"]
    for frame in range(12):
        assert _shoot(client, rid).status_code == 201
        advanced = client.post(f"/api/rolls/{rid}/advance")
        assert advanced.status_code == 200
        assert advanced.json()["roll_full"] is (frame == 11)
    assert _shoot(client, rid).status_code == 409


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


def test_twin_pair_shares_note_on_a(client):
    """半格相机两张照片共用 A 上的旁注，B 不另存文字。"""
    rid = open_roll(client, half_mode="twin")
    ra = _shoot(client, rid).json()
    assert ra["half_slot"] == "A" and ra["note_frame_id"] == ra["frame_id"]
    written = client.patch(f"/api/frames/{ra['frame_id']}/note",
                           json={"note": "海边的一格"})
    assert written.status_code == 200 and written.json()["note"] == "海边的一格"
    adv = client.post(f"/api/rolls/{rid}/advance").json()
    assert adv["travel"] == "half" and adv["display"] == "第 1 格·B"
    rb = _shoot(client, rid).json()
    assert rb["half_slot"] == "B" and rb["note_frame_id"] == ra["frame_id"]
    assert rb["note_text"] == "海边的一格"
    resp = client.patch(f"/api/frames/{rb['frame_id']}/note", json={"note": "补"})
    assert resp.status_code == 409
    edited = client.patch(f"/api/frames/{ra['frame_id']}/note",
                          json={"note": "第二张拍完后补记"})
    assert edited.status_code == 200
    detail = client.get(f"/api/rolls/{rid}").json()
    assert [(f["half_slot"], f["note"]) for f in detail["frames"]] == [
        ("A", "第二张拍完后补记"), ("B", None),
    ]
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


def test_trial_roll_twin_boundary_12a_then_12b(client):
    """12 格体验卷双影边界：12A 后仍可拍 12B，12B 过片即拍满。"""
    opened = client.post("/api/rolls",
                         json={"film_id": "qingri100", "half_mode": "twin", "trial": True})
    assert opened.status_code == 201
    rid = opened.json()["id"]
    for _ in range(22):   # 11 对 A/B → 推进到第 12 格 A 位
        assert _shoot(client, rid).status_code == 201
        assert client.post(f"/api/rolls/{rid}/advance").status_code == 200
    r = _shoot(client, rid)   # 12A
    assert r.status_code == 201 and r.json()["half_slot"] == "A" and r.json()["seq"] == 12
    assert client.post(f"/api/rolls/{rid}/advance").json()["travel"] == "half"
    r = _shoot(client, rid)   # 12B 仍可拍（同 seq 12，不超容量）
    assert r.status_code == 201 and r.json()["half_slot"] == "B" and r.json()["seq"] == 12
    assert client.post(f"/api/rolls/{rid}/advance").json()["roll_full"] is True
    assert _shoot(client, rid).status_code == 409   # 拍满
