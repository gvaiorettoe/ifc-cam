"""User-created photo albums. Membership never removes a photo from All Photos."""

from datetime import datetime

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from app.api.photos import _photo_dict, _ensure_thumbnail
from app.store.db import list_photos

router = APIRouter()


class AlbumBody(BaseModel):
    name: str


class AlbumPhotosBody(BaseModel):
    photo_ids: list[int]


def _name(value: str) -> str:
    name = value.strip()
    if not name or len(name) > 80:
        raise HTTPException(status_code=400, detail="图库名称需为 1 至 80 个字符")
    return name


def _album(conn, album_id: int) -> dict:
    row = conn.execute("SELECT * FROM albums WHERE id = ?", (album_id,)).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="album not found")
    return dict(row)


@router.get("/api/albums")
def albums_index(request: Request):
    conn = request.app.state.db
    visible = {p["id"]: p for p in list_photos(conn)}
    albums = []
    for row in conn.execute("SELECT * FROM albums ORDER BY id DESC"):
        album = dict(row)
        ids = [r["photo_id"] for r in conn.execute(
            "SELECT photo_id FROM album_photos WHERE album_id = ? ORDER BY added_at DESC, photo_id DESC",
            (album["id"],)) if r["photo_id"] in visible]
        album["photo_count"] = len(ids)
        album["cover_url"] = _ensure_thumbnail(request, visible[ids[0]]) if ids else None
        albums.append(album)
    return {"albums": albums}


@router.post("/api/albums", status_code=201)
def create_album(request: Request, body: AlbumBody):
    conn = request.app.state.db
    cur = conn.execute("INSERT INTO albums (name, created_at) VALUES (?, ?)",
                       (_name(body.name), datetime.now().isoformat(timespec="seconds")))
    conn.commit()
    return _album(conn, cur.lastrowid)


@router.get("/api/albums/{album_id}")
def album_detail(request: Request, album_id: int):
    conn = request.app.state.db
    album = _album(conn, album_id)
    visible = {p["id"]: p for p in list_photos(conn)}
    album["photos"] = [_photo_dict(visible[r["photo_id"]],
                                  _ensure_thumbnail(request, visible[r["photo_id"]]))
                       for r in conn.execute(
                           "SELECT photo_id FROM album_photos WHERE album_id = ? "
                           "ORDER BY added_at DESC, photo_id DESC", (album_id,))
                       if r["photo_id"] in visible]
    return album


@router.patch("/api/albums/{album_id}")
def rename_album(request: Request, album_id: int, body: AlbumBody):
    conn = request.app.state.db
    _album(conn, album_id)
    conn.execute("UPDATE albums SET name = ? WHERE id = ?", (_name(body.name), album_id))
    conn.commit()
    return _album(conn, album_id)


@router.post("/api/albums/{album_id}/photos")
def add_album_photos(request: Request, album_id: int, body: AlbumPhotosBody):
    conn = request.app.state.db
    _album(conn, album_id)
    ids = list(dict.fromkeys(body.photo_ids))
    if not ids or len(ids) > 500:
        raise HTTPException(status_code=400, detail="请选择 1 至 500 张照片")
    visible = {p["id"] for p in list_photos(conn)}
    if any(pid not in visible for pid in ids):
        raise HTTPException(status_code=404, detail="photo not found")
    now = datetime.now().isoformat(timespec="seconds")
    conn.executemany("INSERT OR IGNORE INTO album_photos (album_id, photo_id, added_at) "
                     "VALUES (?, ?, ?)", [(album_id, pid, now) for pid in ids])
    conn.commit()
    return {"added": len(ids)}


@router.delete("/api/albums/{album_id}/photos/{photo_id}")
def remove_album_photo(request: Request, album_id: int, photo_id: int):
    conn = request.app.state.db
    _album(conn, album_id)
    conn.execute("DELETE FROM album_photos WHERE album_id = ? AND photo_id = ?",
                 (album_id, photo_id))
    conn.commit()
    return {"ok": True}
