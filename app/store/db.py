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
    shoot_started_at TEXT, dev_process TEXT, dev_machine TEXT, dev_lab TEXT
);
CREATE TABLE IF NOT EXISTS frames (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    roll_id INTEGER NOT NULL, seq INTEGER NOT NULL,
    photo_id INTEGER, half_type TEXT NOT NULL DEFAULT 'full',
    note TEXT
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
