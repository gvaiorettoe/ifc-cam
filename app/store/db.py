import sqlite3
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS photos (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    file_path TEXT NOT NULL,
    rendered_path TEXT,
    created_at TEXT NOT NULL,
    lat REAL, lng REAL, location_name TEXT,
    orientation TEXT, mode TEXT NOT NULL,
    film_id TEXT, live_video_path TEXT,
    halfframe_group_id TEXT, trip_id INTEGER,
    render_status TEXT NOT NULL DEFAULT 'full'
);
CREATE TABLE IF NOT EXISTS rolls (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL, kind TEXT NOT NULL, film_id TEXT,
    capacity INTEGER NOT NULL DEFAULT 36, shot_count INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'shooting',
    started_at TEXT, developed_at TEXT,
    film_stock TEXT, film_info TEXT, format TEXT, camera TEXT,
    shoot_started_at TEXT, dev_process TEXT, dev_machine TEXT, dev_lab TEXT,
    half_mode TEXT NOT NULL DEFAULT 'full',
    pending_advance INTEGER NOT NULL DEFAULT 0,
    current_seq INTEGER NOT NULL DEFAULT 1,
    current_slot TEXT NOT NULL DEFAULT 'A'
);
CREATE TABLE IF NOT EXISTS frames (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    roll_id INTEGER NOT NULL, seq INTEGER NOT NULL,
    photo_id INTEGER, half_type TEXT NOT NULL DEFAULT 'full',
    half_slot TEXT, note TEXT,
    note_status TEXT NOT NULL DEFAULT 'blank',
    archive_note TEXT,
    ev REAL NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS develop_tasks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    roll_id INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'queued',
    total INTEGER NOT NULL DEFAULT 0,
    done_count INTEGER NOT NULL DEFAULT 0,
    failed_count INTEGER NOT NULL DEFAULT 0,
    error TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS trips (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL, start_date TEXT, end_date TEXT,
    cover_photo_id INTEGER, created_by TEXT NOT NULL DEFAULT 'manual'
);
CREATE TABLE IF NOT EXISTS film_profiles (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'builtin',
    lut_path TEXT, params_json TEXT, description TEXT
);
"""

_PHOTO_FIELDS = (
    "file_path", "rendered_path", "created_at", "lat", "lng", "location_name",
    "orientation", "mode", "film_id", "live_video_path", "halfframe_group_id", "trip_id",
    "render_status",
)


def init_db(db_path: Path) -> sqlite3.Connection:
    # check_same_thread=False：FastAPI 端点在事件循环线程执行，与建库线程不同
    conn = sqlite3.connect(str(db_path), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.executescript(SCHEMA)
    return conn


def insert_photo(conn: sqlite3.Connection, record: dict) -> int:
    cols = ", ".join(_PHOTO_FIELDS)
    marks = ", ".join("?" for _ in _PHOTO_FIELDS)
    cur = conn.execute(
        f"INSERT INTO photos ({cols}) VALUES ({marks})",
        [record.get(f) for f in _PHOTO_FIELDS],
    )
    conn.commit()
    return int(cur.lastrowid)


def get_photo(conn: sqlite3.Connection, photo_id: int) -> dict | None:
    row = conn.execute("SELECT * FROM photos WHERE id = ?", (photo_id,)).fetchone()
    return dict(row) if row else None

_ROLL_FIELDS = (
    "name", "kind", "film_id", "capacity", "shot_count", "status",
    "started_at", "developed_at", "film_stock", "film_info", "format",
    "camera", "shoot_started_at", "dev_process", "dev_machine", "dev_lab",
    "half_mode", "pending_advance", "current_seq", "current_slot",
)

_FRAME_FIELDS = ("roll_id", "seq", "photo_id", "half_type", "half_slot",
                 "note", "note_status", "archive_note", "ev")

_TASK_FIELDS = ("roll_id", "status", "total", "done_count", "failed_count",
                "error", "created_at", "updated_at")

# 允许 update_roll 修改的字段（防 SQL 注入白名单）
_ROLL_UPDATABLE = set(_ROLL_FIELDS)
_FRAME_UPDATABLE = {"photo_id", "half_type", "half_slot", "note",
                    "note_status", "archive_note", "ev"}
_TASK_UPDATABLE = {"status", "total", "done_count", "failed_count", "error", "updated_at"}


def insert_roll(conn: sqlite3.Connection, record: dict) -> int:
    cols = ", ".join(_ROLL_FIELDS)
    marks = ", ".join("?" for _ in _ROLL_FIELDS)
    cur = conn.execute(
        f"INSERT INTO rolls ({cols}) VALUES ({marks})",
        [record.get(f) for f in _ROLL_FIELDS],
    )
    conn.commit()
    return int(cur.lastrowid)


def get_roll(conn: sqlite3.Connection, roll_id: int) -> dict | None:
    row = conn.execute("SELECT * FROM rolls WHERE id = ?", (roll_id,)).fetchone()
    return dict(row) if row else None


def list_rolls(conn: sqlite3.Connection, kind: str | None = None) -> list[dict]:
    if kind is None:
        rows = conn.execute("SELECT * FROM rolls ORDER BY id DESC").fetchall()
    else:
        rows = conn.execute(
            "SELECT * FROM rolls WHERE kind = ? ORDER BY id DESC", (kind,)
        ).fetchall()
    return [dict(r) for r in rows]


def update_roll(conn: sqlite3.Connection, roll_id: int, **fields) -> None:
    bad = set(fields) - _ROLL_UPDATABLE
    if bad:
        raise ValueError(f"unknown roll fields: {bad}")
    if not fields:
        return
    sets = ", ".join(f"{k} = ?" for k in fields)
    conn.execute(f"UPDATE rolls SET {sets} WHERE id = ?", [*fields.values(), roll_id])
    conn.commit()


def insert_frame(conn: sqlite3.Connection, record: dict) -> int:
    cols = ", ".join(_FRAME_FIELDS)
    marks = ", ".join("?" for _ in _FRAME_FIELDS)
    cur = conn.execute(
        f"INSERT INTO frames ({cols}) VALUES ({marks})",
        [record.get(f) for f in _FRAME_FIELDS],
    )
    conn.commit()
    return int(cur.lastrowid)


def get_frame(conn: sqlite3.Connection, frame_id: int) -> dict | None:
    row = conn.execute("SELECT * FROM frames WHERE id = ?", (frame_id,)).fetchone()
    return dict(row) if row else None


def list_frames(conn: sqlite3.Connection, roll_id: int) -> list[dict]:
    # 序号固定永不重排：展示顺序永远由 (seq, half_slot) 决定（spec §3.4）
    rows = conn.execute(
        "SELECT * FROM frames WHERE roll_id = ? ORDER BY seq, half_slot", (roll_id,)
    ).fetchall()
    return [dict(r) for r in rows]


def latest_frame(conn: sqlite3.Connection, roll_id: int) -> dict | None:
    row = conn.execute(
        "SELECT * FROM frames WHERE roll_id = ? ORDER BY id DESC LIMIT 1", (roll_id,)
    ).fetchone()
    return dict(row) if row else None


def update_frame(conn: sqlite3.Connection, frame_id: int, **fields) -> None:
    bad = set(fields) - _FRAME_UPDATABLE
    if bad:
        raise ValueError(f"unknown frame fields: {bad}")
    if not fields:
        return
    sets = ", ".join(f"{k} = ?" for k in fields)
    conn.execute(f"UPDATE frames SET {sets} WHERE id = ?", [*fields.values(), frame_id])
    conn.commit()


def update_photo_rendered(conn: sqlite3.Connection, photo_id: int, rendered_path: str) -> None:
    conn.execute("UPDATE photos SET rendered_path = ? WHERE id = ?", (rendered_path, photo_id))
    conn.commit()


def update_photo_render_status(conn: sqlite3.Connection, photo_id: int, status: str) -> None:
    conn.execute("UPDATE photos SET render_status = ? WHERE id = ?", (status, photo_id))
    conn.commit()


def create_develop_task(conn: sqlite3.Connection, record: dict) -> int:
    cols = ", ".join(_TASK_FIELDS)
    marks = ", ".join("?" for _ in _TASK_FIELDS)
    cur = conn.execute(
        f"INSERT INTO develop_tasks ({cols}) VALUES ({marks})",
        [record.get(f) for f in _TASK_FIELDS],
    )
    conn.commit()
    return int(cur.lastrowid)


def get_develop_task(conn: sqlite3.Connection, task_id: int) -> dict | None:
    row = conn.execute("SELECT * FROM develop_tasks WHERE id = ?", (task_id,)).fetchone()
    return dict(row) if row else None


def latest_develop_task(conn: sqlite3.Connection, roll_id: int) -> dict | None:
    row = conn.execute(
        "SELECT * FROM develop_tasks WHERE roll_id = ? ORDER BY id DESC LIMIT 1",
        (roll_id,),
    ).fetchone()
    return dict(row) if row else None


def update_develop_task(conn: sqlite3.Connection, task_id: int, **fields) -> None:
    bad = set(fields) - _TASK_UPDATABLE
    if bad:
        raise ValueError(f"unknown task fields: {bad}")
    if not fields:
        return
    sets = ", ".join(f"{k} = ?" for k in fields)
    conn.execute(f"UPDATE develop_tasks SET {sets} WHERE id = ?", [*fields.values(), task_id])
    conn.commit()


def unfinished_develop_tasks(conn: sqlite3.Connection) -> list[dict]:
    """启动时恢复用：所有未完成的任务（queued/running）。"""
    rows = conn.execute(
        "SELECT * FROM develop_tasks WHERE status IN ('queued', 'running') ORDER BY id"
    ).fetchall()
    return [dict(r) for r in rows]
