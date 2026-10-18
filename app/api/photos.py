import io
import logging
from datetime import datetime

import numpy as np
from fastapi import APIRouter, Form, HTTPException, Request, UploadFile
from PIL import Image

from app.film_engine.color import parse_cube
from app.film_engine.pipeline import process

log = logging.getLogger(__name__)
router = APIRouter()


def _load_lut(request: Request, lut_file: str) -> np.ndarray | None:
    cache = request.app.state.lut_cache
    if lut_file not in cache:
        path = request.app.state.settings.luts_dir / lut_file
        if not path.exists():
            # 占位策略：缺 LUT 时按无 LUT 处理（恒等），真实 LUT 后续校色补齐
            cache[lut_file] = None
        else:
            cache[lut_file] = parse_cube(path.read_text(encoding="utf-8"))
    return cache[lut_file]


@router.post("/api/photos")
async def create_photo(request: Request, file: UploadFile, film_id: str | None = Form(None)):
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
        lut = _load_lut(request, profile.lut_file) if profile.lut_file else None
        result = process(img, profile, lut=lut)
        out, render_status = result.image, result.status
        if render_status != "full":
            log.warning("photo render degraded: status=%s reasons=%s", render_status, result.qc_reasons)
    else:
        out, render_status = img, "full"
    rendered_rel = storage.save_image(out, "rendered")

    photo_id = request.app.state.db_insert_photo({
        "file_path": original_rel,
        "rendered_path": rendered_rel,
        "created_at": datetime.now().isoformat(timespec="seconds"),
        "lat": None, "lng": None, "location_name": None,
        "orientation": "landscape" if img.shape[1] >= img.shape[0] else "portrait",
        "mode": "normal",
        "film_id": film_id,
        "live_video_path": None,
        "halfframe_group_id": None,
        "trip_id": None,
        "render_status": render_status,
    })
    return {"id": photo_id, "rendered_url": rendered_rel, "render_status": render_status}
