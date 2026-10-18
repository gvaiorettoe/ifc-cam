from app.store.db import get_photo, init_db, insert_photo


def test_insert_and_get_photo(tmp_path):
    conn = init_db(tmp_path / "app.db")
    pid = insert_photo(conn, {
        "file_path": "originals/x.png",
        "rendered_path": "rendered/x.png",
        "created_at": "2026-10-18T10:00:00",
        "lat": 35.01, "lng": 135.76,
        "location_name": "京都",
        "orientation": "landscape",
        "mode": "normal",
        "film_id": "nuanyang400",
        "live_video_path": None,
        "halfframe_group_id": None,
        "trip_id": None,
        "render_status": "full",
    })
    row = get_photo(conn, pid)
    assert row["location_name"] == "京都"
    assert row["film_id"] == "nuanyang400"
    assert row["lat"] == 35.01
    assert row["render_status"] == "full"


def test_get_missing_photo_returns_none(tmp_path):
    conn = init_db(tmp_path / "app.db")
    assert get_photo(conn, 999) is None
