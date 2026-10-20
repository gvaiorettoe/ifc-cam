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
    render_status TEXT NOT NULL DEFAULT 'full',
    note TEXT,
    is_favorite INTEGER NOT NULL DEFAULT 0,
    view_count INTEGER NOT NULL DEFAULT 0,
    camera_model TEXT,
    focal_length_mm REAL,
    aperture REAL,
    iso INTEGER,
    shutter_seconds REAL,
    capture_ev REAL,
    pixel_width INTEGER,
    pixel_height INTEGER,
    file_size INTEGER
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
    current_slot TEXT NOT NULL DEFAULT 'A',
    rewound_at TEXT,
    light_leak_seq INTEGER,
    light_leak_seed INTEGER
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
CREATE TABLE IF NOT EXISTS albums (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS album_photos (
    album_id INTEGER NOT NULL,
    photo_id INTEGER NOT NULL,
    added_at TEXT NOT NULL,
    PRIMARY KEY (album_id, photo_id)
);
CREATE TABLE IF NOT EXISTS memory_stickers (
    memory_id TEXT PRIMARY KEY,
    stickers_json TEXT NOT NULL DEFAULT '[]'
);
CREATE TABLE IF NOT EXISTS photo_memory_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    photo_id INTEGER NOT NULL,
    memory_id TEXT,
    created_at TEXT NOT NULL,
    text TEXT NOT NULL DEFAULT '',
    stickers_json TEXT NOT NULL DEFAULT '[]'
);
CREATE INDEX IF NOT EXISTS idx_photo_memory_entries_photo
    ON photo_memory_entries(photo_id, id DESC);
CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
"""

_PHOTO_FIELDS = (
    "file_path", "rendered_path", "created_at", "lat", "lng", "location_name",
    "orientation", "mode", "film_id", "live_video_path", "halfframe_group_id", "trip_id",
    "render_status", "note", "camera_model", "focal_length_mm", "aperture",
    "iso", "shutter_seconds", "capture_ev", "pixel_width", "pixel_height", "file_size",
)


def init_db(db_path: Path) -> sqlite3.Connection:
    # check_same_thread=False：FastAPI 端点在事件循环线程执行，与建库线程不同
    conn = sqlite3.connect(str(db_path), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.executescript(SCHEMA)
    # Existing local databases predate favorites; adding a nullable-free column keeps photos intact.
    columns = {row["name"] for row in conn.execute("PRAGMA table_info(photos)")}
    if "is_favorite" not in columns:
        conn.execute("ALTER TABLE photos ADD COLUMN is_favorite INTEGER NOT NULL DEFAULT 0")
        conn.commit()
    if "view_count" not in columns:
        conn.execute("ALTER TABLE photos ADD COLUMN view_count INTEGER NOT NULL DEFAULT 0")
        conn.commit()
    metadata_columns = {
        "camera_model": "TEXT", "focal_length_mm": "REAL", "aperture": "REAL",
        "iso": "INTEGER", "shutter_seconds": "REAL", "capture_ev": "REAL",
        "pixel_width": "INTEGER", "pixel_height": "INTEGER", "file_size": "INTEGER",
    }
    for column, kind in metadata_columns.items():
        if column not in columns:
            conn.execute(f"ALTER TABLE photos ADD COLUMN {column} {kind}")
    roll_columns = {row["name"] for row in conn.execute("PRAGMA table_info(rolls)")}
    for column, kind in {"rewound_at": "TEXT", "light_leak_seq": "INTEGER",
                         "light_leak_seed": "INTEGER"}.items():
        if column not in roll_columns:
            conn.execute(f"ALTER TABLE rolls ADD COLUMN {column} {kind}")
    conn.commit()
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
    "rewound_at", "light_leak_seq", "light_leak_seed",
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


_TRIP_FIELDS = ("name", "start_date", "end_date", "cover_photo_id", "created_by")


def list_photos(conn, mode: str | None = None, trip_id: int | None = None) -> list[dict]:
    sql, conds, args = "SELECT * FROM photos", [], []
    if mode:
        conds.append("mode = ?"); args.append(mode)
    if trip_id is not None:
        conds.append("trip_id = ?"); args.append(trip_id)
    # 决策 #30：拍摄中的卷对所有相册查询不可见（原片与成片都藏）
    conds.append(
        "id NOT IN (SELECT f.photo_id FROM frames f JOIN rolls r ON f.roll_id = r.id "
        "WHERE r.status = 'shooting' AND f.photo_id IS NOT NULL)")
    sql += " WHERE " + " AND ".join(conds)
    sql += " ORDER BY created_at DESC, id DESC"
    return [dict(r) for r in conn.execute(sql, args).fetchall()]


def update_photo_trip(conn, photo_id: int, trip_id) -> None:
    conn.execute("UPDATE photos SET trip_id = ? WHERE id = ?", (trip_id, photo_id))
    conn.commit()


def update_photo_film(conn, photo_id: int, film_id, rendered_path: str) -> None:
    conn.execute(
        "UPDATE photos SET film_id = ?, rendered_path = ? WHERE id = ?",
        (film_id, rendered_path, photo_id))
    conn.commit()


def update_photo_note(conn, photo_id: int, note: str) -> None:
    conn.execute("UPDATE photos SET note = ? WHERE id = ?", (note, photo_id))
    conn.commit()


def insert_trip(conn, record: dict) -> int:
    cols = ", ".join(_TRIP_FIELDS)
    marks = ", ".join("?" for _ in _TRIP_FIELDS)
    cur = conn.execute(f"INSERT INTO trips ({cols}) VALUES ({marks})",
                       [record.get(f) for f in _TRIP_FIELDS])
    conn.commit()
    return int(cur.lastrowid)


def get_trip(conn, trip_id: int) -> dict | None:
    row = conn.execute("SELECT * FROM trips WHERE id = ?", (trip_id,)).fetchone()
    return dict(row) if row else None


def list_trips(conn) -> list[dict]:
    return [dict(r) for r in conn.execute(
        "SELECT * FROM trips ORDER BY id DESC").fetchall()]


def trip_photo_count(conn, trip_id: int) -> int:
    return conn.execute(
        "SELECT COUNT(*) c FROM photos WHERE trip_id = ?", (trip_id,)
    ).fetchone()["c"]


def get_setting(conn, key: str, default: str | None = None) -> str | None:
    row = conn.execute("SELECT value FROM settings WHERE key = ?", (key,)).fetchone()
    return row["value"] if row else default


def set_setting(conn, key: str, value: str) -> None:
    conn.execute("INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", (key, value))


def delete_roll_deep(conn: sqlite3.Connection, roll_id: int) -> list[int]:
    """导入失败回滚（G1-FMT2）：删卷 + 帧 + 冲扫任务 + 关联照片行，返回照片 id 供文件清理。
    只用于尚未对外可见的新建卷；有冲扫记录的卷不允许走这里。"""
    pids = [row["photo_id"] for row in conn.execute(
        "SELECT photo_id FROM frames WHERE roll_id = ?", (roll_id,)).fetchall()
        if row["photo_id"] is not None]
    conn.execute("DELETE FROM frames WHERE roll_id = ?", (roll_id,))
    conn.execute("DELETE FROM develop_tasks WHERE roll_id = ?", (roll_id,))
    conn.execute("DELETE FROM rolls WHERE id = ?", (roll_id,))
    for pid in pids:
        conn.execute("DELETE FROM photos WHERE id = ?", (pid,))
    conn.commit()
    return pids
