import io
import secrets
from datetime import datetime

import numpy as np
from fastapi import APIRouter, Form, HTTPException, Request, UploadFile
from PIL import Image
from pydantic import BaseModel

from app.rolls.machine import RollError, RollState, advance, set_mode, shoot
from PIL import ImageOps
from app.store.db import (
    get_photo, get_roll, get_setting, insert_frame, insert_photo, insert_roll,
    latest_frame, list_frames, list_rolls, update_roll, delete_roll_deep,
)

router = APIRouter()


class CreateRoll(BaseModel):
    film_id: str
    name: str | None = None
    half_mode: str = "full"  # 新卷 UI: full(135) | twin(半格相机); note 仅兼容旧卷
    trial: bool = False


def _now() -> str:
    return datetime.now().isoformat(timespec="seconds")


def _display(roll: dict) -> str:
    """计数拆分（技术修正 #8）：格位显示，不含已拍张数。"""
    seq = min(roll["current_seq"], roll["capacity"])
    base = f"第 {seq} 格"
    if roll["current_slot"] == "B":
        base += f"·{roll['current_slot']}"
    return base


def _roll_summary(request: Request, roll: dict) -> dict:
    profile = request.app.state.profiles.get(roll["film_id"] or "")
    summary = {
        "id": roll["id"], "name": roll["name"], "kind": roll["kind"],
        "film_id": roll["film_id"],
        "film_name": profile.name if profile else None,
        "iso": profile.iso if profile else None,
        "capacity": roll["capacity"], "shot_count": roll["shot_count"],
        "virtual": roll["kind"] == "shooting" and roll["capacity"] == 12,
        "status": roll["status"], "half_mode": roll["half_mode"],
        "display": _display(roll),
        "current_seq": roll["current_seq"], "current_slot": roll["current_slot"],
        "pending_advance": bool(roll["pending_advance"]),  # 前端刷新/重进恢复扳手状态
        "started_at": roll["started_at"], "developed_at": roll["developed_at"],
    }
    # W3：冲洗中的卷随摘要带出冲扫进度（胶卷架置灰 + 进度条直接读它）
    if roll["status"] == "developing":
        task = latest_develop_task(request.app.state.db, roll["id"])
        if task:
            summary["develop_progress"] = {
                "done": task["done_count"], "total": task["total"],
                "task_status": task["status"],
            }
    return summary


def _frame_out(request: Request, conn, f: dict, expose_photo: bool) -> dict:
    photo = get_photo(conn, f["photo_id"]) if f["photo_id"] else None
    out = {
        "id": f["id"], "seq": f["seq"], "half_slot": f["half_slot"],
        "half_type": f["half_type"], "note": f["note"],
        "note_status": f["note_status"], "archive_note": f["archive_note"],
        "ev": f["ev"],
        "photo_url": None, "rendered_url": None, "thumb_url": None,
    }
    if expose_photo and photo:
        from app.api.photos import _ensure_thumbnail
        out["photo_url"] = photo["file_path"]
        out["rendered_url"] = photo["rendered_path"]
        # W4：画格带后端缩略图（惰性生成 thumbs/{photo_id}.jpg），拉卷缩略导航直接用
        out["thumb_url"] = _ensure_thumbnail(request, photo)
    return out


@router.post("/api/rolls", status_code=201)
def create_roll(request: Request, body: CreateRoll):
    if body.half_mode not in ("full", "twin", "note"):
        raise HTTPException(status_code=400, detail=f"unknown half_mode: {body.half_mode}")
    profile = request.app.state.profiles.get(body.film_id)
    if profile is None:
        raise HTTPException(status_code=400, detail=f"unknown film_id: {body.film_id}")
    name = body.name or f"{profile.name} · {datetime.now():%m月%d日}"
    rid = insert_roll(request.app.state.db, {
        "name": name, "kind": "shooting", "film_id": body.film_id,
        "capacity": 12 if body.trial else 36, "shot_count": 0, "status": "shooting",
        "started_at": _now(), "developed_at": None,
        "film_stock": None, "film_info": None, "format": None, "camera": None,
        "shoot_started_at": None, "dev_process": None, "dev_machine": None,
        "dev_lab": None, "half_mode": body.half_mode,
        "pending_advance": 0, "current_seq": 1, "current_slot": "A",
    })
    return _roll_summary(request, get_roll(request.app.state.db, rid))


@router.get("/api/rolls")
def rolls_index(request: Request):
    rolls = list_rolls(request.app.state.db)
    return {"rolls": [_roll_summary(request, r) for r in rolls]}


@router.post("/api/rolls/{roll_id}/rewind")
def rewind_empty_roll(request: Request, roll_id: int):
    """Return an unexposed roll to the picker without sealing or developing it."""
    conn = request.app.state.db
    roll = get_roll(conn, roll_id)
    if roll is None:
        raise HTTPException(status_code=404, detail="roll not found")
    if roll["status"] == "rewound":
        return _roll_summary(request, roll)
    if roll["status"] != "shooting" or roll["shot_count"] != 0:
        raise HTTPException(status_code=409, detail="只有尚未拍摄的胶卷可以回卷")
    # A rare, one-time decision per roll. Rewinding the same empty roll again
    # must not reroll the outcome; the effect is applied only at final develop.
    if roll["rewound_at"] is None:
        leak_seq = secrets.randbelow(min(3, roll["capacity"])) + 1 if secrets.randbelow(100) < 15 else None
        update_roll(conn, roll_id, status="rewound", rewound_at=_now(),
                    light_leak_seq=leak_seq,
                    light_leak_seed=secrets.randbelow(2**31) if leak_seq else None)
    else:
        update_roll(conn, roll_id, status="rewound")
    return _roll_summary(request, get_roll(conn, roll_id))


@router.post("/api/rolls/{roll_id}/reload")
def reload_rewound_roll(request: Request, roll_id: int):
    conn = request.app.state.db
    roll = get_roll(conn, roll_id)
    if roll is None:
        raise HTTPException(status_code=404, detail="roll not found")
    if roll["status"] != "rewound" or roll["shot_count"] != 0:
        raise HTTPException(status_code=409, detail="只有已回卷的空胶卷可以重新装入")
    update_roll(conn, roll_id, status="shooting")
    return _roll_summary(request, get_roll(conn, roll_id))


@router.get("/api/rolls/{roll_id}")
def roll_detail(request: Request, roll_id: int):
    conn = request.app.state.db
    roll = get_roll(conn, roll_id)
    if roll is None:
        raise HTTPException(status_code=404, detail="roll not found")
    out = _roll_summary(request, roll)
    # 档案字段（导入卷 UI 用，拍摄卷全为 None）
    out["archive"] = {k: roll[k] for k in (
        "film_stock", "film_info", "format", "camera",
        "shoot_started_at", "dev_process", "dev_machine", "dev_lab",
    )}
    # 决策 #30：拍摄中的卷不暴露任何照片 URL，只给版式与文字状态
    expose = roll["status"] != "shooting"
    out["frames"] = [
        _frame_out(request, conn, f, expose_photo=expose) for f in list_frames(conn, roll_id)
    ]
    return out


@router.get("/api/rolls/{roll_id}/preview")
def roll_preview(request: Request, roll_id: int):
    """「提前看底片」显式入口（决策 #30）：用户主动选择的退出沉浸动作。"""
    conn = request.app.state.db
    roll = get_roll(conn, roll_id)
    if roll is None:
        raise HTTPException(status_code=404, detail="roll not found")
    if roll["status"] != "shooting":
        raise HTTPException(status_code=409, detail="已封卷的胶卷请直接查看详情")
    return {
        "id": roll["id"], "name": roll["name"],
        "frames": [
            _frame_out(request, conn, f, expose_photo=True)
            for f in list_frames(conn, roll_id)
        ],
    }


def _state_from(request: Request, roll: dict) -> RollState:
    """从 DB 行重建状态机（状态权威存 DB，机器无状态）。"""
    conn = request.app.state.db
    return RollState(
        capacity=roll["capacity"],
        half_mode=roll["half_mode"],
        shot_count=roll["shot_count"],
        current_seq=roll["current_seq"],
        current_slot=roll["current_slot"],
        pending_advance=bool(roll["pending_advance"]),
        last_frame=latest_frame(conn, roll["id"]),
        closed=roll["status"] != "shooting",
    )


def _persist_state(request: Request, roll_id: int, state: RollState) -> None:
    update_roll(
        request.app.state.db, roll_id,
        shot_count=state.shot_count, current_seq=state.current_seq,
        current_slot=state.current_slot, pending_advance=int(state.pending_advance),
        half_mode=state.half_mode,
    )


def _get_shooting_roll(request: Request, roll_id: int) -> dict:
    roll = get_roll(request.app.state.db, roll_id)
    if roll is None:
        raise HTTPException(status_code=404, detail="roll not found")
    return roll


@router.post("/api/rolls/{roll_id}/shoot", status_code=201)
async def shoot_frame(
    request: Request, roll_id: int, file: UploadFile, ev: float = Form(0.0),
    lat: float | None = Form(None), lng: float | None = Form(None),
    location_name: str | None = Form(None), camera_model: str | None = Form(None),
):
    if abs(ev) > 3.0:
        raise HTTPException(status_code=400, detail="ev 超出 ±3 范围")
    if (lat is None) != (lng is None) or (lat is not None and not (-90 <= lat <= 90 and -180 <= lng <= 180)):
        raise HTTPException(status_code=400, detail="定位坐标无效")
    if location_name and len(location_name) > 120:
        raise HTTPException(status_code=400, detail="地点名称过长")
    if camera_model and len(camera_model) > 100:
        raise HTTPException(status_code=400, detail="设备名称过长")
    conn = request.app.state.db
    roll = _get_shooting_roll(request, roll_id)
    state = _state_from(request, roll)
    try:
        frame = shoot(state)  # 先校验可拍（未过片/拍满/封卷 → 409）
    except RollError as e:
        raise HTTPException(status_code=409, detail=str(e)) from e

    # 只存原图不调色（封卷冲洗时才调色，spec §3.2-7）
    # 技术修正 #8：照片与画格先落库，成功后才持久化状态（shot_count 才真正 +1）
    data = await file.read()
    storage = request.app.state.storage
    original_rel = storage.save_original(data, (file.filename or "png").rsplit(".", 1)[-1])
    source = Image.open(io.BytesIO(data))
    from app.api.photos import _image_metadata
    metadata = _image_metadata(source)
    img = np.asarray(source.convert("RGB"), dtype=np.float32)
    photo_id = insert_photo(conn, {
        "file_path": original_rel, "rendered_path": None,
        "created_at": _now(), "lat": lat, "lng": lng, "location_name": location_name,
        "orientation": "landscape" if img.shape[1] >= img.shape[0] else "portrait",
        "mode": "film_raw", "film_id": roll["film_id"], "live_video_path": None,
        "halfframe_group_id": None, "trip_id": None, "render_status": "full",
        **metadata, "camera_model": metadata["camera_model"] or camera_model,
        "iso": metadata["iso"] or (
            request.app.state.profiles[roll["film_id"]].iso
            if roll["film_id"] in request.app.state.profiles else None),
        "capture_ev": ev, "file_size": len(data),
    })
    frame_id = insert_frame(conn, {
        "roll_id": roll_id, "seq": frame["seq"], "photo_id": photo_id,
        "half_type": frame["half_type"], "half_slot": frame["half_slot"],
        "note": None, "note_status": "blank", "archive_note": None, "ev": ev,
    })
    note_frame_id = None
    note_text = None
    if frame["half_type"] == "twin":
        if frame["half_slot"] == "A":
            note_frame_id = frame_id
        else:
            first = next((f for f in list_frames(conn, roll_id)
                          if f["seq"] == frame["seq"] and f["half_slot"] == "A"), None)
            if first:
                note_frame_id, note_text = first["id"], first["note"]
    elif frame["half_type"] == "note":  # 旧版画幅兼容
        note_frame_id = frame_id
    if get_setting(conn, "free_advance", "0") == "1":
        advance(state)   # 免过片模式：拍完自动过片，快门不锁定（规则由后端执行）
    _persist_state(request, roll_id, state)
    return {
        "frame_id": frame_id, "seq": frame["seq"], "half_slot": frame["half_slot"],
        "half_type": frame["half_type"], "note_status": frame["note_status"],
        "note_frame_id": note_frame_id, "note_text": note_text,
        "display": state.display, "shot_count": state.shot_count,
        "pending_advance": state.pending_advance,
        # Frame fields describe the shot; these fields describe the next camera position.
        "current_seq": state.current_seq, "current_slot": state.current_slot,
        "roll_full": state.full,
    }


@router.post("/api/rolls/{roll_id}/advance")
def advance_roll(request: Request, roll_id: int):
    conn = request.app.state.db
    roll = _get_shooting_roll(request, roll_id)
    state = _state_from(request, roll)
    try:
        travel = advance(state)
    except RollError as e:
        raise HTTPException(status_code=409, detail=str(e)) from e
    _persist_state(request, roll_id, state)
    return {
        "travel": travel, "display": state.display,
        "seq": state.current_seq, "half_slot": state.current_slot,
        # 与 shoot 同构的下一机位字段：前端过片后计数/格位直接刷新（免过片修复同口径）
        "current_seq": state.current_seq, "current_slot": state.current_slot,
        "shot_count": state.shot_count, "roll_full": state.full,
    }


class ModeBody(BaseModel):
    half_mode: str


@router.patch("/api/rolls/{roll_id}/mode")
def switch_mode(request: Request, roll_id: int, body: ModeBody):
    roll = _get_shooting_roll(request, roll_id)
    state = _state_from(request, roll)
    try:
        set_mode(state, body.half_mode)
    except RollError as e:
        raise HTTPException(status_code=409, detail=str(e)) from e
    _persist_state(request, roll_id, state)
    return _roll_summary(request, get_roll(request.app.state.db, roll_id))


# ---- 冲洗封卷（任务入库 + 逐张提交 + 断点续冲，技术修正 #4） ----

import asyncio

from app.api.photos import PHOTO_FORMAT_HINT, _load_lut
from app.film_engine.pipeline import process
from app.film_engine.light_leak import apply_light_leak
from app.store.db import (
    create_develop_task, latest_develop_task, update_develop_task,
    update_photo_render_status, update_photo_rendered,
)


def _develop_one(app, src_path, profile, lut, ev: float):
    """在线程里跑：读原图 → 调色（ProcessResult 含分级回退）→ 返回结果。"""
    settings = app.state.settings
    img = np.asarray(
        ImageOps.exif_transpose(Image.open(settings.data_dir / src_path)).convert("RGB"),
        dtype=np.float32
    ) / 255.0
    if profile is None:
        return img, "full", []  # 无 profile（理论上不发生）：原样成片
    result = process(img, profile, lut=lut, ev=ev)
    if result.status == "unprocessed":
        # 全部回退失败：保留原图、明确标记「处理未完成」，不产出成片
        return None, "unprocessed", result.qc_reasons
    return result.image, result.status, result.qc_reasons


async def _run_develop(app, task_id: int, roll_id: int) -> None:
    conn = app.state.db
    try:
        roll = get_roll(conn, roll_id)
        profile = app.state.profiles.get(roll["film_id"] or "")
        lut = _load_lut(app, profile.lut_file) if profile and profile.lut_file else None
        frames = list_frames(conn, roll_id)
        # 重试语义：跳过已有成片的帧（不覆盖已验证成片），只处理未渲染帧
        todo = []
        for fr in frames:
            if fr["photo_id"] is None:
                continue
            photo = get_photo(conn, fr["photo_id"])
            if photo["rendered_path"]:
                continue
            todo.append((fr, photo))
        update_develop_task(conn, task_id, status="running",
                            total=len(todo), done_count=0, failed_count=0,
                            updated_at=_now())
        done = failed = 0
        for fr, photo in todo:
            image, status, reasons = await asyncio.to_thread(
                _develop_one, app, photo["file_path"], profile, lut, fr["ev"]
            )
            if image is None:
                update_photo_render_status(conn, fr["photo_id"], "unprocessed")
                failed += 1
            else:
                if (roll["rewound_at"] and roll["light_leak_seq"] == fr["seq"]
                        and roll["light_leak_seed"] is not None):
                    image = apply_light_leak(image, roll["light_leak_seed"])
                rendered_rel = app.state.storage.save_image(image, "rendered")
                update_photo_rendered(conn, fr["photo_id"], rendered_rel)
                update_photo_render_status(conn, fr["photo_id"], status)
                done += 1
            # 逐张提交进度：中断时已冲洗的不丢
            update_develop_task(conn, task_id, done_count=done,
                                failed_count=failed, updated_at=_now())
        update_roll(conn, roll_id, status="developed", developed_at=_now(),
                    pending_advance=0)
        update_develop_task(conn, task_id, status="done", updated_at=_now())
    except Exception as e:  # 不丢片：原图都在，可重试
        update_develop_task(conn, task_id, status="failed", error=str(e),
                            updated_at=_now())


@router.post("/api/rolls/{roll_id}/develop")
async def develop_roll(request: Request, roll_id: int):
    conn = request.app.state.db
    roll = _get_shooting_roll(request, roll_id)
    if roll["status"] == "developed":
        return {"task_id": None, "status": "developed"}  # 幂等
    existing = latest_develop_task(conn, roll_id)
    if roll["status"] == "developing" and existing and existing["status"] in (
        "queued", "running",
    ):
        return {"task_id": existing["id"], "status": "developing"}  # 幂等
    if roll["shot_count"] == 0:
        raise HTTPException(status_code=409, detail="空卷不能冲洗")
    # 决策 #29：随手记空白 / 孤 A 格都不阻塞冲洗
    task_id = create_develop_task(conn, {
        "roll_id": roll_id, "status": "queued", "total": 0,
        "done_count": 0, "failed_count": 0, "error": None,
        "created_at": _now(), "updated_at": _now(),
    })
    update_roll(conn, roll_id, status="developing")
    asyncio.create_task(_run_develop(request.app, task_id, roll_id))
    return {"task_id": task_id, "status": "developing"}


# ---- 整卷导入真实胶卷（决策 #4：导入即封卷、不调色） ----

import json


@router.post("/api/rolls/import", status_code=201)
async def import_roll(
    request: Request,
    files: list[UploadFile],
    order: str | None = Form(None),
    name: str | None = Form(None),
    film_stock: str | None = Form(None),
    film_info: str | None = Form(None),
    format: str | None = Form(None),
    camera: str | None = Form(None),
    shoot_started_at: str | None = Form(None),
    dev_process: str | None = Form(None),
    dev_machine: str | None = Form(None),
    dev_lab: str | None = Form(None),
    developed_at: str | None = Form(None),
):
    if not 1 <= len(files) <= 36:
        raise HTTPException(status_code=400, detail="一卷 1..36 张")
    if order:
        order_list = json.loads(order)
        if sorted(order_list) != sorted(f.filename for f in files):
            raise HTTPException(status_code=400, detail="order 与上传文件不一致")
        rank = {n: i for i, n in enumerate(order_list)}
        files = sorted(files, key=lambda f: rank[f.filename])
    conn = request.app.state.db
    storage = request.app.state.storage
    # G1-FMT2：先逐个校验可解码（verify 不载像素、读完 seek 复位）；任一失败即整体拒绝，
    # 不留半成品胶卷。EXIF 方向在解码副本上转正，原图字节不动。
    for index, f in enumerate(files, start=1):
        data = await f.read()
        await f.seek(0)
        try:
            Image.open(io.BytesIO(data)).verify()
        except Exception:
            raise HTTPException(
                status_code=400,
                detail=f"无法解码「{f.filename}」（第 {index}/{len(files)} 个文件）：{PHOTO_FORMAT_HINT}"
            ) from None
    rid = insert_roll(conn, {
        "name": name or f"导入卷 · {datetime.now():%m月%d日}",
        "kind": "imported", "film_id": None,
        "capacity": 36, "shot_count": len(files), "status": "developed",
        "started_at": shoot_started_at or _now(),
        "developed_at": developed_at or _now(),
        "film_stock": film_stock, "film_info": film_info, "format": format,
        "camera": camera, "shoot_started_at": shoot_started_at,
        "dev_process": dev_process, "dev_machine": dev_machine, "dev_lab": dev_lab,
        "half_mode": "full", "pending_advance": 0,
        "current_seq": len(files) + 1, "current_slot": "A",
    })
    saved: list[str] = []
    try:
        for seq, f in enumerate(files, start=1):
            data = await f.read()
            rel = storage.save_original(data, (f.filename or "png").rsplit(".", 1)[-1])
            saved.append(rel)
            img = np.asarray(ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB"),
                             dtype=np.float32)
            pid = insert_photo(conn, {
                "file_path": rel, "rendered_path": None, "created_at": _now(),
                "lat": None, "lng": None, "location_name": None,
                "orientation": "landscape" if img.shape[1] >= img.shape[0] else "portrait",
                "mode": "imported", "film_id": None, "live_video_path": None,
                "halfframe_group_id": None, "trip_id": None, "render_status": "full",
            })
            insert_frame(conn, {"roll_id": rid, "seq": seq, "photo_id": pid,
                                "half_type": "full", "half_slot": None,
                                "note": None, "note_status": "blank",
                                "archive_note": None, "ev": 0.0})
    except Exception:
        # 兜底回滚：校验通过后的写入失败（磁盘等）也不留半成品
        delete_roll_deep(conn, rid)
        for rel in saved:
            path = request.app.state.settings.data_dir / rel
            if path.exists():
                path.unlink()
        raise HTTPException(status_code=400,
                            detail="导入中途失败，已清理不完整数据，请重新导入") from None
    return _roll_summary(request, get_roll(conn, rid))
