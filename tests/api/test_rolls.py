from tests.api.conftest import make_png, open_roll


def test_create_roll_returns_display_and_count(client):
    resp = client.post("/api/rolls", json={"film_id": "testfilm", "name": "海边"})
    assert resp.status_code == 201
    body = resp.json()
    assert body["iso"] == 400 and body["capacity"] == 36
    assert body["display"] == "第 1 格" and body["shot_count"] == 0


def test_create_roll_unknown_film_400(client):
    resp = client.post("/api/rolls", json={"film_id": "nope"})
    assert resp.status_code == 400


def test_list_and_detail(client):
    rid = open_roll(client)
    rolls = client.get("/api/rolls").json()["rolls"]
    assert rolls[0]["id"] == rid and rolls[0]["status"] == "shooting"
    detail = client.get(f"/api/rolls/{rid}").json()
    assert detail["frames"] == [] and detail["film_id"] == "testfilm"
    assert client.get("/api/rolls/999").status_code == 404
