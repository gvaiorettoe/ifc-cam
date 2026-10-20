"""Photo library actions should preserve originals and exclude unfinished film."""

import sqlite3
import io
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta

from PIL import Image

from app.store.db import init_db
from tests.api.conftest import make_png, open_roll


def _photo(client, color=(200, 120, 80)):
    response = client.post("/api/photos", files={"file": ("test.png", make_png(color), "image/png")})
    assert response.status_code == 200, response.text
    return response.json()["id"]


def test_existing_database_adds_favorites_without_losing_photos(tmp_path):
    path = tmp_path / "old.db"
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE photos (id INTEGER PRIMARY KEY, file_path TEXT NOT NULL)")
    conn.execute("INSERT INTO photos VALUES (3, 'originals/old.png')")
    conn.commit()
    conn.close()
    upgraded = init_db(path)
    assert upgraded.execute("SELECT file_path, is_favorite FROM photos WHERE id = 3").fetchone()[:] == (
        "originals/old.png", 0)
    assert upgraded.execute("SELECT name FROM sqlite_master WHERE name = 'albums'").fetchone()
    upgraded.close()


def test_library_favorites_metadata_and_album_membership(client):
    first, second = _photo(client), _photo(client, (80, 150, 200))
    favorite = client.patch("/api/photos/favorites", json={"photo_ids": [first, second], "favorite": True})
    assert favorite.status_code == 200, favorite.text
    assert all(p["is_favorite"] for p in client.get("/api/photos").json()["photos"])

    changed = client.patch(f"/api/photos/{first}/metadata", json={
        "created_at": "2026-07-01T11:35", "location_name": "杭州",
    })
    assert changed.status_code == 200, changed.text
    assert changed.json()["created_at"] == "2026-07-01T11:35:00"
    assert changed.json()["location_name"] == "杭州"
    assert client.patch(f"/api/photos/{first}/metadata", json={
        "created_at": "bad date"}).status_code == 400

    created = client.post("/api/albums", json={"name": "夏天"})
    assert created.status_code == 201, created.text
    album_id = created.json()["id"]
    assert client.post(f"/api/albums/{album_id}/photos", json={
        "photo_ids": [first, second]}).status_code == 200
    assert client.patch(f"/api/albums/{album_id}", json={"name": "夏日"}).json()["name"] == "夏日"
    assert len(client.get(f"/api/albums/{album_id}").json()["photos"]) == 2
    assert len(client.get("/api/photos").json()["photos"]) == 2
    assert client.delete(f"/api/albums/{album_id}/photos/{second}").status_code == 200
    assert len(client.get(f"/api/albums/{album_id}").json()["photos"]) == 1
    assert len(client.get("/api/photos").json()["photos"]) == 2


def test_memories_from_date_place_album_and_sticker_persistence(client):
    first, second = _photo(client), _photo(client, (80, 150, 200))
    for photo_id in (first, second):
        response = client.patch(f"/api/photos/{photo_id}/metadata", json={
            "created_at": "2026-07-01T11:35", "location_name": "杭州"})
        assert response.status_code == 200
    album_id = client.post("/api/albums", json={"name": "夏天"}).json()["id"]
    client.post(f"/api/albums/{album_id}/photos", json={"photo_ids": [first]})
    memories = client.get("/api/memories").json()["memories"]
    assert {m["id"] for m in memories} >= {"day:2026-07-01", "place:杭州", f"album:{album_id}"}
    memory_id = "day:2026-07-01"
    sticker = {"emoji": "🌸", "x": 0.4, "y": 0.6}
    saved = client.put(f"/api/memories/{memory_id}/stickers", json={"stickers": [sticker]})
    assert saved.status_code == 200, saved.text
    detail = client.get(f"/api/memories/{memory_id}").json()
    assert detail["stickers"] == [sticker]
    assert len(detail["photos"]) == 2
    assert client.put(f"/api/memories/{memory_id}/stickers", json={
        "stickers": [{"emoji": "X", "x": 1.2, "y": 0.6}]}).status_code == 422


def test_featured_memory_prefers_album_then_visual_moment(client):
    first = _photo(client, (180, 120, 90))
    second = _photo(client, (185, 124, 92))
    unrelated = _photo(client, (20, 30, 225))
    distant = _photo(client, (181, 121, 91))
    for photo_id, when in ((first, "2026-07-01T10:00"),
                           (second, "2026-07-02T11:00"),
                           (unrelated, "2026-07-02T12:00"),
                           (distant, "2026-08-02T12:00")):
        assert client.patch(f"/api/photos/{photo_id}/metadata", json={
            "created_at": when, "location_name": "杭州"}).status_code == 200
    memories = client.get("/api/memories").json()["memories"]
    assert memories[0]["kind"] == "moment"
    assert set(memories[0]["photo_ids"]) == {first, second}

    album_id = client.post("/api/albums", json={"name": "夏天"}).json()["id"]
    client.post(f"/api/albums/{album_id}/photos", json={"photo_ids": [unrelated]})
    memories = client.get("/api/memories").json()["memories"]
    assert memories[0]["id"] == f"album:{album_id}"


def test_unfinished_film_photo_is_not_in_library(client):
    roll_id = open_roll(client)
    shot = client.post(f"/api/rolls/{roll_id}/shoot", files={
        "file": ("test.png", make_png(), "image/png")})
    assert shot.status_code == 201, shot.text
    assert client.get("/api/photos").json()["photos"] == []
    assert client.get("/api/memories").json()["memories"] == []
    album_id = client.post("/api/albums", json={"name": "等待冲洗"}).json()["id"]
    photo_id = client.app.state.db.execute(
        "SELECT photo_id FROM frames WHERE id = ?", (shot.json()["frame_id"],)
    ).fetchone()["photo_id"]
    assert client.post(f"/api/albums/{album_id}/photos", json={
        "photo_ids": [photo_id]}).status_code == 404


def test_memories_are_past_only_curated_to_twelve_and_include_underseen(client):
    today_id = _photo(client)
    assert client.get("/api/memories").json()["memories"] == []
    assert client.post(f"/api/photos/{today_id}/view").json()["view_count"] == 1
    assert client.get(f"/api/photos/{today_id}").json()["view_count"] == 1
    past = (datetime.now() - timedelta(days=8)).date().isoformat()
    ids = [_photo(client, (30 + i * 8, 60 + i * 5, 100 + i * 3)) for i in range(16)]
    for photo_id in ids:
        assert client.patch(f"/api/photos/{photo_id}/metadata", json={
            "created_at": f"{past}T10:00:00"}).status_code == 200
    assert client.patch("/api/photos/favorites", json={
        "photo_ids": [ids[0]], "favorite": True}).status_code == 200
    conn = client.app.state.db
    conn.executemany("UPDATE photos SET view_count = 8 WHERE id = ?",
                     [(photo_id,) for photo_id in ids[:12]])
    conn.commit()
    memory = next(m for m in client.get("/api/memories").json()["memories"]
                  if m["id"] == f"day:{past}")
    assert memory["photo_count"] == 12
    assert ids[0] in memory["photo_ids"]
    assert len(set(memory["photo_ids"]) & set(ids[12:])) >= 2
    assert today_id not in memory["photo_ids"]


def test_parallel_photo_views_are_counted_once_each(client):
    photo_id = _photo(client)
    with ThreadPoolExecutor(max_workers=8) as workers:
        statuses = list(workers.map(
            lambda _: client.post(f"/api/photos/{photo_id}/view").status_code,
            range(24),
        ))
    assert statuses == [200] * 24
    assert client.get(f"/api/photos/{photo_id}").json()["view_count"] == 24


def test_photo_memory_entries_append_without_changing_original(client):
    photo_id = _photo(client)
    past = (datetime.now() - timedelta(days=2)).date().isoformat()
    client.patch(f"/api/photos/{photo_id}/metadata", json={"created_at": f"{past}T10:00"})
    photo = client.get(f"/api/photos/{photo_id}").json()
    original = (client.app.state.settings.data_dir / photo["url"]).read_bytes()
    memory_id = f"day:{past}"
    first = client.post(f"/api/photos/{photo_id}/memories", json={
        "memory_id": memory_id, "text": "那天很开心", "stickers": ["🌸", "小太阳"]})
    second = client.post(f"/api/photos/{photo_id}/memories", json={
        "memory_id": memory_id, "text": "今天再看有点想念", "stickers": ["❤️"]})
    assert first.status_code == second.status_code == 201
    detail = client.get(f"/api/photos/{photo_id}").json()
    assert [entry["text"] for entry in detail["memory_entries"]] == [
        "今天再看有点想念", "那天很开心"]
    assert detail["memory_entries"][1]["stickers"] == ["🌸", "小太阳"]
    assert (client.app.state.settings.data_dir / photo["url"]).read_bytes() == original


def test_photo_information_keeps_real_location_and_capture_details(client):
    data = make_png((80, 130, 180))
    created = client.post("/api/photos", files={"file": ("shot.png", data, "image/png")},
                          data={"lat": "31.2304", "lng": "121.4737",
                                "location_name": "上海", "camera_model": "Test Web Camera",
                                "capture_ev": "-0.7"})
    assert created.status_code == 200, created.text
    photo_id = created.json()["id"]
    detail = client.get(f"/api/photos/{photo_id}").json()
    assert (detail["lat"], detail["lng"], detail["location_name"]) == (31.2304, 121.4737, "上海")
    assert detail["camera_model"] == "Test Web Camera"
    assert detail["capture_ev"] == -0.7
    assert detail["pixel_width"] > 0 and detail["pixel_height"] > 0
    assert detail["file_size"] == len(data)
    assert detail["iso"] is None and detail["shutter_seconds"] is None
    assert client.patch(f"/api/photos/{photo_id}/metadata", json={
        "created_at": "2026-10-11T10:00", "location_name": "上海"}).json()["lat"] == 31.2304
    changed = client.patch(f"/api/photos/{photo_id}/metadata", json={
        "location_name": "杭州"}).json()
    assert changed["lat"] is None and changed["lng"] is None
    assert client.post("/api/photos", files={"file": ("bad.png", data, "image/png")},
                       data={"lat": "91", "lng": "121"}).status_code == 400


def test_existing_exif_fields_are_shown_in_photo_information(client):
    image = Image.new("RGB", (320, 240), (70, 110, 150))
    exif = Image.Exif()
    exif[272] = "Test Camera"
    exif[34855] = 64
    exif[37386] = 50
    exif[33437] = 2.8
    exif[33434] = 0.01
    data = io.BytesIO()
    image.save(data, format="JPEG", exif=exif)
    created = client.post("/api/photos", files={
        "file": ("original.jpg", data.getvalue(), "image/jpeg")})
    assert created.status_code == 200, created.text
    detail = client.get(f"/api/photos/{created.json()['id']}").json()
    assert detail["camera_model"] == "Test Camera"
    assert detail["iso"] == 64
    assert detail["focal_length_mm"] == 50
    assert detail["aperture"] == 2.8
    assert detail["shutter_seconds"] == 0.01


def test_normal_half_pair_links_both_photos_and_rejects_third(client):
    first = _photo(client)
    second_response = client.post("/api/photos", files={
        "file": ("second.png", make_png((80, 160, 200)), "image/png")},
        data={"pair_with_id": first})
    assert second_response.status_code == 200, second_response.text
    second = second_response.json()["id"]
    first_photo = client.get(f"/api/photos/{first}").json()
    second_photo = client.get(f"/api/photos/{second}").json()
    assert first_photo["halfframe_group_id"] == second_photo["halfframe_group_id"]
    assert first_photo["halfframe_group_id"]
    assert client.post("/api/photos", files={
        "file": ("third.png", make_png(), "image/png")},
        data={"pair_with_id": first}).status_code == 409
    other_a, other_b = _photo(client), _photo(client)
    manual = client.post("/api/half-pairs", json={"photo_ids": [other_a, other_b]})
    assert manual.status_code == 200, manual.text
    assert client.get(f"/api/photos/{other_a}").json()["halfframe_group_id"] == \
        client.get(f"/api/photos/{other_b}").json()["halfframe_group_id"]
