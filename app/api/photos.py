import io
import json
import logging
import sqlite3
from contextlib import closing
from datetime import datetime
from uuid import uuid4

import numpy as np
from fastapi import APIRouter, Form, HTTPException, Request, Response, UploadFile
from PIL import Image, ImageOps
from pydantic import BaseModel, Field

from app.film_engine.color import parse_cube
from app.film_engine.pipeline import process
from app.store.db import (
    get_photo, list_photos, update_photo_film, update_photo_note,
)

log = logging.getLogger(__name__)
router = APIRouter()

PHOTO_FORMAT_HINT = "支持 JPEG/PNG/TIFF/WebP/AVIF；HEIC 与 RAW（DNG 等）暂不支持"


def decode_photo(data: bytes) -> Image.Image:
    """G1-FMT2：统一照片解码——无法解码给中文 400（不抛 500），EXIF 方向转正。
    原图字节始终原样保存；转正只作用于解码后的工作副本。"""
    try:
        source = Image.open(io.BytesIO(data))
        source.load()
    except Exception:
        raise HTTPException(status_code=400,
                            detail=f"无法解码这张照片：{PHOTO_FORMAT_HINT}") from None
    return ImageOps.exif_transpose(source)


def _number(value):
    try:
        number = float(value)
        return number if np.isfinite(number) else None
    except (TypeError, ValueError, ZeroDivisionError):
        return None


def _image_metadata(image: Image.Image) -> dict:
    """Read only metadata actually present in the source image."""
    exif = image.getexif()
    model = str(exif.get(272) or "").strip()[:100] or None
    make = str(exif.get(271) or "").strip()
    if model and make and make.casefold() not in model.casefold():
        model = f"{make} {model}"[:100]
    iso = _number(exif.get(34855))
    return {
        "camera_model": model,
        "focal_length_mm": _number(exif.get(37386)),
        "aperture": _number(exif.get(33437)),
        "iso": int(iso) if iso is not None and 0 < iso <= 102400 else None,
        "shutter_seconds": _number(exif.get(33434)),
        "capture_ev": _number(exif.get(37380)),
        "pixel_width": image.width, "pixel_height": image.height,
    }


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
                       pair_with_id: int | None = Form(None),
                       lat: float | None = Form(None), lng: float | None = Form(None),
                       location_name: str | None = Form(None),
                       camera_model: str | None = Form(None),
                       capture_ev: float | None = Form(None),
                       live: UploadFile | None = None):
    partner = None
    if pair_with_id is not None:
        partner = get_photo(request.app.state.db, pair_with_id)
        visible = {p["id"] for p in list_photos(request.app.state.db)}
        if (partner is None or pair_with_id not in visible or partner["mode"] != "normal"
                or partner["halfframe_group_id"] is not None):
            raise HTTPException(status_code=409, detail="第一张照片无法配对")
        if partner["film_id"] != film_id:
            raise HTTPException(status_code=409, detail="两张半格照片需使用同一滤镜")
    data = await file.read()
    settings = request.app.state.settings
    storage = request.app.state.storage

    if (lat is None) != (lng is None) or (lat is not None and not (-90 <= lat <= 90 and -180 <= lng <= 180)):
        raise HTTPException(status_code=400, detail="定位坐标无效")
    if location_name and len(location_name) > 120:
        raise HTTPException(status_code=400, detail="地点名称过长")
    if camera_model and len(camera_model) > 100:
        raise HTTPException(status_code=400, detail="设备名称过长")
    if capture_ev is not None and not -3 <= capture_ev <= 3:
        raise HTTPException(status_code=400, detail="曝光补偿无效")
    source = decode_photo(data)
    metadata = _image_metadata(source)
    img = np.asarray(source.convert("RGB"), dtype=np.float32) / 255.0
    original_rel = storage.save_original(data, (file.filename or "png").rsplit(".", 1)[-1])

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
        "lat": lat, "lng": lng, "location_name": location_name,
        "orientation": orientation,
        "mode": "normal",
        "film_id": film_id,
        "live_video_path": live_rel,
        "halfframe_group_id": uuid4().hex if partner else None,
        "trip_id": None,
        "render_status": render_status,
        "note": None,
        **metadata,
        "camera_model": metadata["camera_model"] or camera_model,
        "capture_ev": metadata["capture_ev"] if metadata["capture_ev"] is not None else capture_ev,
        "file_size": len(data),
    })
    if partner:
        group_id = get_photo(request.app.state.db, photo_id)["halfframe_group_id"]
        request.app.state.db.execute(
            "UPDATE photos SET halfframe_group_id = ? WHERE id = ?", (group_id, partner["id"]))
        request.app.state.db.commit()
    return {"id": photo_id, "rendered_url": rendered_rel,
            "render_status": render_status, "orientation": orientation,
            "halfframe_group_id": get_photo(request.app.state.db, photo_id)["halfframe_group_id"]}


def _photo_dict(p: dict, thumb_url: str | None = None) -> dict:
    return {
        "id": p["id"], "url": p["file_path"], "rendered_url": p["rendered_path"],
        "thumb_url": thumb_url,
        "created_at": p["created_at"], "lat": p["lat"], "lng": p["lng"],
        "location_name": p["location_name"], "orientation": p["orientation"],
        "mode": p["mode"], "film_id": p["film_id"],
        "halfframe_group_id": p["halfframe_group_id"],
        "live_video_path": p["live_video_path"], "trip_id": p["trip_id"],
        "note": p["note"], "is_favorite": bool(p["is_favorite"]),
        "view_count": p["view_count"],
        "camera_model": p["camera_model"], "focal_length_mm": p["focal_length_mm"],
        "aperture": p["aperture"], "iso": p["iso"],
        "shutter_seconds": p["shutter_seconds"], "capture_ev": p["capture_ev"],
        "pixel_width": p["pixel_width"], "pixel_height": p["pixel_height"],
        "file_size": p["file_size"],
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
        img = ImageOps.exif_transpose(Image.open(src_path)).convert("RGB")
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


class PairBody(BaseModel):
    photo_ids: list[int] = Field(min_length=2, max_length=2)


@router.post("/api/half-pairs")
def pair_half_photos(request: Request, body: PairBody):
    ids = body.photo_ids
    if ids[0] == ids[1]:
        raise HTTPException(status_code=400, detail="请选择两张不同的照片")
    conn = request.app.state.db
    visible = {p["id"]: p for p in list_photos(conn)}
    photos = [visible.get(pid) for pid in ids]
    if any(p is None or p["mode"] != "normal" or p["halfframe_group_id"] for p in photos):
        raise HTTPException(status_code=409, detail="只能配对两张未配对的普通模式照片")
    group_id = uuid4().hex
    conn.executemany("UPDATE photos SET halfframe_group_id = ? WHERE id = ?",
                     [(group_id, pid) for pid in ids])
    conn.commit()
    return {"halfframe_group_id": group_id, "photo_ids": ids}


@router.get("/api/photos/{photo_id}")
def photo_detail(request: Request, photo_id: int):
    p = get_photo(request.app.state.db, photo_id)
    if p is None:
        raise HTTPException(status_code=404, detail="photo not found")
    if p["pixel_width"] is None or p["file_size"] is None:
        original = request.app.state.settings.data_dir / p["file_path"]
        try:
            with Image.open(original) as source:
                metadata = _image_metadata(source)
            metadata["file_size"] = original.stat().st_size
            request.app.state.db.execute(
                "UPDATE photos SET camera_model = COALESCE(camera_model, ?), "
                "focal_length_mm = COALESCE(focal_length_mm, ?), aperture = COALESCE(aperture, ?), "
                "iso = COALESCE(iso, ?), shutter_seconds = COALESCE(shutter_seconds, ?), "
                "capture_ev = COALESCE(capture_ev, ?), pixel_width = ?, pixel_height = ?, "
                "file_size = ? WHERE id = ?",
                [*(metadata[key] for key in ("camera_model", "focal_length_mm", "aperture",
                    "iso", "shutter_seconds", "capture_ev", "pixel_width", "pixel_height",
                    "file_size")), photo_id],
            )
            request.app.state.db.commit()
            p = get_photo(request.app.state.db, photo_id)
        except (OSError, ValueError):
            pass
    result = _photo_dict(p, _ensure_thumbnail(request, p))
    result["memory_entries"] = [{
        "id": row["id"], "created_at": row["created_at"],
        "memory_id": row["memory_id"], "text": row["text"],
        "stickers": json.loads(row["stickers_json"]),
    } for row in request.app.state.db.execute(
        "SELECT * FROM photo_memory_entries WHERE photo_id = ? ORDER BY id DESC", (photo_id,))]
    return result


@router.post("/api/photos/{photo_id}/view")
def record_photo_view(request: Request, photo_id: int):
    # View events can arrive at once while swiping. Keep each increment on its
    # own connection so worker threads never use the shared SQLite cursor at
    # the same time, and let SQLite serialize the atomic UPDATEs.
    db_path = request.app.state.settings.data_dir / "app.db"
    with closing(sqlite3.connect(db_path, timeout=5.0)) as conn:
        with conn:
            updated = conn.execute(
                "UPDATE photos SET view_count = view_count + 1 WHERE id = ? AND "
                "id NOT IN (SELECT f.photo_id FROM frames f JOIN rolls r ON f.roll_id = r.id "
                "WHERE r.status = 'shooting' AND f.photo_id IS NOT NULL)",
                (photo_id,),
            )
            if updated.rowcount == 0:
                raise HTTPException(status_code=404, detail="photo not found")
            count = conn.execute("SELECT view_count FROM photos WHERE id = ?", (photo_id,)).fetchone()[0]
    return {"view_count": count}


class MemoryEntryBody(BaseModel):
    memory_id: str | None = Field(default=None, max_length=120)
    text: str = Field(default="", max_length=500)
    stickers: list[str] = Field(default_factory=list, max_length=20)


@router.post("/api/photos/{photo_id}/memories", status_code=201)
def add_photo_memory(request: Request, photo_id: int, body: MemoryEntryBody):
    conn = request.app.state.db
    if photo_id not in {p["id"] for p in list_photos(conn)}:
        raise HTTPException(status_code=404, detail="photo not found")
    text = body.text.strip()
    stickers = [sticker.strip() for sticker in body.stickers if sticker.strip()]
    if any(len(sticker) > 24 for sticker in stickers):
        raise HTTPException(status_code=400, detail="贴图文字不能超过 24 个字符")
    if not text and not stickers:
        raise HTTPException(status_code=400, detail="请输入回忆或添加贴图")
    created_at = datetime.now().isoformat(timespec="seconds")
    cur = conn.execute(
        "INSERT INTO photo_memory_entries (photo_id, memory_id, created_at, text, stickers_json) "
        "VALUES (?, ?, ?, ?, ?)",
        (photo_id, body.memory_id, created_at, text, json.dumps(stickers, ensure_ascii=False)))
    conn.commit()
    return {"id": cur.lastrowid, "photo_id": photo_id, "memory_id": body.memory_id,
            "created_at": created_at, "text": text, "stickers": stickers}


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
        ImageOps.exif_transpose(Image.open(settings.data_dir / p["file_path"])).convert("RGB"),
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


class MetadataBody(BaseModel):
    created_at: str | None = None
    location_name: str | None = None


@router.patch("/api/photos/{photo_id}/metadata")
def patch_photo_metadata(request: Request, photo_id: int, body: MetadataBody):
    conn = request.app.state.db
    if not any(p["id"] == photo_id for p in list_photos(conn)):
        raise HTTPException(status_code=404, detail="photo not found")
    changes = body.model_dump(exclude_unset=True)
    if "created_at" in changes:
        try:
            changes["created_at"] = datetime.fromisoformat(changes["created_at"]).isoformat(timespec="seconds")
        except (TypeError, ValueError) as exc:
            raise HTTPException(status_code=400, detail="拍摄时间格式无效") from exc
    if "location_name" in changes:
        name = (changes["location_name"] or "").strip()
        if len(name) > 120:
            raise HTTPException(status_code=400, detail="地点名称过长")
        changes["location_name"] = name or None
        # Clear GPS only when the user actually replaces the geocoded place.
        if changes["location_name"] != get_photo(conn, photo_id)["location_name"]:
            changes["lat"] = None
            changes["lng"] = None
    if changes:
        sets = ", ".join(f"{key} = ?" for key in changes)
        conn.execute(f"UPDATE photos SET {sets} WHERE id = ?", [*changes.values(), photo_id])
        conn.commit()
    return photo_detail(request, photo_id)


class FavoriteBody(BaseModel):
    photo_ids: list[int]
    favorite: bool


@router.patch("/api/photos/favorites")
def patch_favorites(request: Request, body: FavoriteBody):
    conn = request.app.state.db
    ids = list(dict.fromkeys(body.photo_ids))
    if not ids or len(ids) > 500:
        raise HTTPException(status_code=400, detail="请选择 1 至 500 张照片")
    visible = {p["id"] for p in list_photos(conn)}
    if any(pid not in visible for pid in ids):
        raise HTTPException(status_code=404, detail="photo not found")
    conn.executemany("UPDATE photos SET is_favorite = ? WHERE id = ?",
                     [(int(body.favorite), pid) for pid in ids])
    conn.commit()
    return {"updated": len(ids), "favorite": body.favorite}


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
    conn.execute("DELETE FROM album_photos WHERE photo_id = ?", (photo_id,))
    conn.execute("DELETE FROM photo_memory_entries WHERE photo_id = ?", (photo_id,))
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
    img = np.asarray(decode_photo(data).convert("RGB"),
                     dtype=np.float32) / 255.0
    lut = _load_lut(request.app, profile.lut_file) if profile.lut_file else None
    out = process(img, profile, lut=lut).image
    buf = io.BytesIO()
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(buf, "PNG")
    return Response(content=buf.getvalue(), media_type="image/png")
