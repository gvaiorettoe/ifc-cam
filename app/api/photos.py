import io
import logging
from datetime import datetime

import numpy as np
from fastapi import APIRouter, Form, HTTPException, Request, Response, UploadFile
from PIL import Image
from pydantic import BaseModel

from app.film_engine.color import parse_cube
from app.film_engine.pipeline import process
from app.store.db import (
    get_photo, list_photos, update_photo_film, update_photo_note,
)

log = logging.getLogger(__name__)
router = APIRouter()


def _load_lut(app, lut_file: str) -> np.ndarray | None:
    cache = app.state.lut_cache
    if lut_file not in cache:
        path = app.state.settings.luts_dir / lut_file
        if not path.exists():
            # 占位策略：缺 LUT 时按无 LUT 处理（恒等），真实 LUT 后续校色补齐
            cache[lut_file] = None
        else:
            cache[lut_file] = parse_cube(path.read_text(encoding="utf-8"))
    return cache[lut_file]


@router.post("/api/photos")
async def create_photo(request: Request, file: UploadFile,
                       film_id: str | None = Form(None),
                       live: UploadFile | None = None):
    data = await file.read()
    settings = request.app.state.settings
    storage = request.app.state.storage

    original_rel = storage.save_original(data, (file.filename or "png").rsplit(".", 1)[-1])
    img = np.asarray(Image.open(io.BytesIO(data)).convert("RGB"), dtype=np.float32) / 255.0

    profile = None
    if film_id:
        profile = request.app.state.profiles.get(film_id)
        if profile is None:
            raise HTTPException(status_code=400, detail=f"unknown film_id: {film_id}")

    if profile is not None:
        lut = _load_lut(request.app, profile.lut_file) if profile.lut_file else None
        result = process(img, profile, lut=lut)
        out, render_status = result.image, result.status
        if render_status != "full":
            log.warning("photo render degraded: status=%s reasons=%s", render_status, result.qc_reasons)
    else:
        out, render_status = img, "full"
    rendered_rel = storage.save_image(out, "rendered")

    live_rel = None
    if live is not None:
        # 实况近似（决策 #2）：快门后 3 秒循环视频，独立存放 data/live/
        live_rel = storage.save_live(
            await live.read(), (live.filename or "webm").rsplit(".", 1)[-1])

    orientation = "landscape" if img.shape[1] >= img.shape[0] else "portrait"
    photo_id = request.app.state.db_insert_photo({
        "file_path": original_rel,
        "rendered_path": rendered_rel,
        "created_at": datetime.now().isoformat(timespec="seconds"),
        "lat": None, "lng": None, "location_name": None,
        "orientation": orientation,
        "mode": "normal",
        "film_id": film_id,
        "live_video_path": live_rel,
        "halfframe_group_id": None,
        "trip_id": None,
        "render_status": render_status,
        "note": None,
    })
    return {"id": photo_id, "rendered_url": rendered_rel,
            "render_status": render_status, "orientation": orientation}


def _photo_dict(p: dict, thumb_url: str | None = None) -> dict:
    return {
        "id": p["id"], "url": p["file_path"], "rendered_url": p["rendered_path"],
        "thumb_url": thumb_url,
        "created_at": p["created_at"], "lat": p["lat"], "lng": p["lng"],
        "location_name": p["location_name"], "orientation": p["orientation"],
        "mode": p["mode"], "film_id": p["film_id"],
        "live_video_path": p["live_video_path"], "trip_id": p["trip_id"],
        "note": p["note"],
    }


def _ensure_thumbnail(request: Request, p: dict) -> str | None:
    """按约定路径惰性生成缩略图 thumbs/{photo_id}.jpg（首请求生成，后续直接复用）。"""
    rel = f"thumbs/{p['id']}.jpg"
    settings = request.app.state.settings
    if (settings.data_dir / rel).exists():
        return rel
    src_rel = p["rendered_path"] or p["file_path"]
    if not src_rel:
        return None
    src_path = settings.data_dir / src_rel
    if not src_path.exists():
        return None
    try:
        img = Image.open(src_path).convert("RGB")
        img.thumbnail((384, 384))
        (settings.data_dir / "thumbs").mkdir(parents=True, exist_ok=True)
        img.save(settings.data_dir / rel, "JPEG", quality=82)
        return rel
    except Exception:  # 缩略图失败不影响主流程，回落原图
        return None


@router.get("/api/photos")
def photos_index(request: Request, group_by: str | None = None,
                 mode: str | None = None, trip_id: int | None = None):
    photos = list_photos(request.app.state.db, mode=mode, trip_id=trip_id)
    if group_by != "day":
        return {"photos": [_photo_dict(p, _ensure_thumbnail(request, p)) for p in photos]}
    days: dict[str, dict] = {}
    for p in photos:
        key = (p["created_at"] or "")[:10]
        d = days.setdefault(key, {"date": key, "locations": set(), "photos": []})
        if p["location_name"]:
            d["locations"].add(p["location_name"])
        d["photos"].append(_photo_dict(p, _ensure_thumbnail(request, p)))
    for d in days.values():
        d["locations"] = sorted(d["locations"])
    return {"days": sorted(days.values(), key=lambda d: d["date"], reverse=True)}


@router.get("/api/photos/geo")
def photos_geo(request: Request):
    pts = [
        {"id": p["id"], "lat": p["lat"], "lng": p["lng"],
         "location_name": p["location_name"],
         "url": p["rendered_path"] or p["file_path"], "trip_id": p["trip_id"]}
        for p in list_photos(request.app.state.db)
        if p["lat"] is not None and p["lng"] is not None
    ]
    return {"points": pts}


@router.get("/api/photos/{photo_id}")
def photo_detail(request: Request, photo_id: int):
    p = get_photo(request.app.state.db, photo_id)
    if p is None:
        raise HTTPException(status_code=404, detail="photo not found")
    return _photo_dict(p, _ensure_thumbnail(request, p))


class FilmBody(BaseModel):
    film_id: str | None = None


@router.post("/api/photos/{photo_id}/film")
def regrade(request: Request, photo_id: int, body: FilmBody):
    """非破坏性重调（决策 #8）：从原图重新调色，原图不动。"""
    conn = request.app.state.db
    p = get_photo(conn, photo_id)
    if p is None:
        raise HTTPException(status_code=404, detail="photo not found")
    if p["mode"] != "normal":
        raise HTTPException(status_code=409, detail="只有普通模式照片可以换滤镜")
    profile = None
    if body.film_id:
        profile = request.app.state.profiles.get(body.film_id)
        if profile is None:
            raise HTTPException(status_code=400, detail=f"unknown film_id: {body.film_id}")
    settings = request.app.state.settings
    img = np.asarray(
        Image.open(settings.data_dir / p["file_path"]).convert("RGB"),
        dtype=np.float32) / 255.0
    if profile is not None:
        lut = _load_lut(request.app, profile.lut_file) if profile.lut_file else None
        result = process(img, profile, lut=lut)
        out = result.image
        if result.status != "full":
            log.warning("regrade degraded: status=%s reasons=%s",
                        result.status, result.qc_reasons)
    else:
        out = img  # 去滤镜 = 原图
    rendered_rel = request.app.state.storage.save_image(out, "rendered")
    update_photo_film(conn, photo_id, body.film_id, rendered_rel)
    thumb = settings.data_dir / f"thumbs/{photo_id}.jpg"
    if thumb.exists():
        thumb.unlink()   # 成片已换，缩略图下次请求按约定路径重建
    return photo_detail(request, photo_id)


class NoteBody(BaseModel):
    note: str = ""


@router.patch("/api/photos/{photo_id}/note")
def patch_photo_note(request: Request, photo_id: int, body: NoteBody):
    conn = request.app.state.db
    if get_photo(conn, photo_id) is None:
        raise HTTPException(status_code=404, detail="photo not found")
    update_photo_note(conn, photo_id, body.note.strip())
    return photo_detail(request, photo_id)


@router.delete("/api/photos/{photo_id}")
def delete_photo(request: Request, photo_id: int):
    """删除照片：原图+成片+实况视频+缩略图一起删（用户显式意图，决策 #24）。
    「同时删除系统相册」由客户端拿响应自行处理（Web 阶段无系统相册，iOS 按 localIdentifier 删）。"""
    conn = request.app.state.db
    p = get_photo(conn, photo_id)
    if p is None:
        raise HTTPException(status_code=404, detail="photo not found")
    settings = request.app.state.settings
    for rel in (p["file_path"], p["rendered_path"], p["live_video_path"],
                f"thumbs/{photo_id}.jpg"):
        if rel:
            path = settings.data_dir / rel
            if path.exists():
                path.unlink()
    conn.execute("UPDATE frames SET photo_id = NULL WHERE photo_id = ?", (photo_id,))
    conn.execute("DELETE FROM photos WHERE id = ?", (photo_id,))
    conn.commit()
    return {"ok": True}


@router.post("/api/preview")
async def preview(request: Request, file: UploadFile, film_id: str = Form(...)):
    """滤镜选择器预览：调色后直接返回 PNG，不落盘不入库。"""
    profile = request.app.state.profiles.get(film_id)
    if profile is None:
        raise HTTPException(status_code=400, detail=f"unknown film_id: {film_id}")
    data = await file.read()
    img = np.asarray(Image.open(io.BytesIO(data)).convert("RGB"),
                     dtype=np.float32) / 255.0
    lut = _load_lut(request.app, profile.lut_file) if profile.lut_file else None
    out = process(img, profile, lut=lut).image
    buf = io.BytesIO()
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(buf, "PNG")
    return Response(content=buf.getvalue(), media_type="image/png")
