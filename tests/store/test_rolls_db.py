from app.store.db import (
    get_frame, get_roll, init_db, insert_frame, insert_photo, insert_roll,
    latest_frame, list_frames, list_rolls, update_frame, update_photo_rendered,
    update_roll,
)

PHOTO = {
    "file_path": "originals/a.png", "rendered_path": None,
    "created_at": "2026-10-18T10:00:00", "lat": None, "lng": None,
    "location_name": None, "orientation": "portrait", "mode": "film_raw",
    "film_id": "nuanyang400", "live_video_path": None,
    "halfframe_group_id": None, "trip_id": None, "render_status": "full",
}


def _roll(**over):
    base = dict(
        name="第一卷", kind="shooting", film_id="nuanyang400", capacity=36,
        shot_count=0, status="shooting", started_at="2026-10-18T10:00:00",
        developed_at=None, film_stock=None, film_info=None, format=None,
        camera=None, shoot_started_at=None, dev_process=None,
        dev_machine=None, dev_lab=None, half_mode="full", pending_advance=0,
        current_seq=1, current_slot="A",
    )
    base.update(over)
    return base


def test_insert_and_get_roll(tmp_path):
    conn = init_db(tmp_path / "t.db")
    rid = insert_roll(conn, _roll())
    roll = get_roll(conn, rid)
    assert roll["name"] == "第一卷" and roll["status"] == "shooting"
    assert roll["current_seq"] == 1 and roll["current_slot"] == "A"
    assert get_roll(conn, 999) is None


def test_list_rolls_filter_by_kind(tmp_path):
    conn = init_db(tmp_path / "t.db")
    insert_roll(conn, _roll(name="A"))
    insert_roll(conn, _roll(name="B", kind="imported", status="developed"))
    # 胶卷架最新在前：plan 测试原写 ["A","B"]，与 plan 实现 ORDER BY id DESC 矛盾；
    # 采用 DESC（实现两处一致，且符合胶卷架语义），此断言相应更正
    assert [r["name"] for r in list_rolls(conn)] == ["B", "A"]
    assert [r["name"] for r in list_rolls(conn, kind="imported")] == ["B"]


def test_update_roll(tmp_path):
    conn = init_db(tmp_path / "t.db")
    rid = insert_roll(conn, _roll())
    update_roll(conn, rid, shot_count=5, current_seq=6, pending_advance=1)
    roll = get_roll(conn, rid)
    assert roll["shot_count"] == 5 and roll["current_seq"] == 6
    assert roll["pending_advance"] == 1


def test_frames_keep_sequence_order(tmp_path):
    conn = init_db(tmp_path / "t.db")
    rid = insert_roll(conn, _roll())
    pid = insert_photo(conn, PHOTO)
    insert_frame(conn, {"roll_id": rid, "seq": 2, "photo_id": pid,
                        "half_type": "full", "half_slot": None, "note": None,
                        "note_status": "blank", "archive_note": None, "ev": 0.0})
    insert_frame(conn, {"roll_id": rid, "seq": 1, "photo_id": pid,
                        "half_type": "twin", "half_slot": "A", "note": None,
                        "note_status": "blank", "archive_note": None, "ev": 0.5})
    insert_frame(conn, {"roll_id": rid, "seq": 1, "photo_id": pid,
                        "half_type": "twin", "half_slot": "B", "note": None,
                        "note_status": "blank", "archive_note": None, "ev": 0.0})
    frames = list_frames(conn, rid)
    # 乱序插入也必须按 (seq, half_slot) 返回：1A, 1B, 2
    assert [(f["seq"], f["half_slot"]) for f in frames] == [(1, "A"), (1, "B"), (2, None)]
    assert frames[0]["ev"] == 0.5
    assert latest_frame(conn, rid)["half_slot"] == "B"  # 按插入 id 取最新


def test_update_frame_note_and_photo_rendered(tmp_path):
    conn = init_db(tmp_path / "t.db")
    rid = insert_roll(conn, _roll())
    pid = insert_photo(conn, PHOTO)
    fid = insert_frame(conn, {"roll_id": rid, "seq": 1, "photo_id": pid,
                              "half_type": "note", "half_slot": "A", "note": None,
                              "note_status": "blank", "archive_note": None, "ev": 0.0})
    # 封卷前补写：note_status blank → written（决策 #29）
    update_frame(conn, fid, note="海边的下午", note_status="written")
    assert get_frame(conn, fid)["note"] == "海边的下午"
    assert get_frame(conn, fid)["note_status"] == "written"
    # 封卷后追加：archive_note，不动 note（决策 #29）
    update_frame(conn, fid, archive_note="补记：那天风很大")
    assert get_frame(conn, fid)["archive_note"] == "补记：那天风很大"
    assert get_frame(conn, fid)["note"] == "海边的下午"
    update_photo_rendered(conn, pid, "rendered/x.png")
    from app.store.db import get_photo
    assert get_photo(conn, pid)["rendered_path"] == "rendered/x.png"


def test_develop_task_lifecycle(tmp_path):
    conn = init_db(tmp_path / "t.db")
    rid = insert_roll(conn, _roll())
    from app.store.db import (
        create_develop_task, get_develop_task, latest_develop_task,
        update_develop_task,
    )
    tid = create_develop_task(conn, {"roll_id": rid, "status": "queued",
                                     "total": 3, "done_count": 0, "failed_count": 0,
                                     "error": None, "created_at": "2026-10-18T10:00:00",
                                     "updated_at": "2026-10-18T10:00:00"})
    update_develop_task(conn, tid, status="running", done_count=2,
                        updated_at="2026-10-18T10:01:00")
    task = get_develop_task(conn, tid)
    assert task["status"] == "running" and task["done_count"] == 2
    assert latest_develop_task(conn, rid)["id"] == tid  # 幂等复用依据
