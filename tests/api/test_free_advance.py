"""免过片模式（设置开关后端执行）：开/关两种状态的拍摄-过片流程。"""
from tests.api.conftest import make_png, open_roll


def _shoot(client, rid):
    return client.post(f"/api/rolls/{rid}/shoot",
                       files={"file": ("a.png", make_png(), "image/png")})


def test_default_requires_advance(client):
    rid = open_roll(client)
    assert _shoot(client, rid).status_code == 201
    assert _shoot(client, rid).status_code == 409          # 未过片拒绝
    assert client.get(f"/api/rolls/{rid}").json()["pending_advance"] is True


def test_free_advance_auto_advances(client):
    assert client.get("/api/settings").json()["free_advance"] is False   # 默认关
    client.put("/api/settings", json={"free_advance": True})
    assert client.get("/api/settings").json()["free_advance"] is True    # 持久化
    rid = open_roll(client)
    r1 = _shoot(client, rid)
    assert r1.status_code == 201 and r1.json()["pending_advance"] is False
    r2 = _shoot(client, rid)          # 不拨扳手连拍
    assert r2.status_code == 201
    roll = client.get(f"/api/rolls/{rid}").json()
    assert roll["shot_count"] == 2 and roll["pending_advance"] is False
    assert roll["display"] == "第 3 格"
    # 扳手可拨但不强制：此刻无待过片，advance 仍按规则 409
    assert client.post(f"/api/rolls/{rid}/advance").status_code == 409


def test_free_advance_off_restores_ritual(client):
    client.put("/api/settings", json={"free_advance": True})
    client.put("/api/settings", json={"free_advance": False})
    rid = open_roll(client)
    assert _shoot(client, rid).status_code == 201
    assert _shoot(client, rid).status_code == 409          # 仪式恢复
