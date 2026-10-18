from datetime import datetime

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from app.store.db import (
    get_photo, get_roll, insert_roll, list_frames, list_rolls,
)

router = APIRouter()


class CreateRoll(BaseModel):
    film_id: str
    name: str | None = None
    half_mode: str = "full"  # "full" | "twin" | "note"（决策 #29）


def _now() -> str:
    return datetime.now().isoformat(timespec="seconds")


def _display(roll: dict) -> str:
    """计数拆分（技术修正 #8）：格位显示，不含已拍张数。"""
    seq = min(roll["current_seq"], roll["capacity"])
    base = f"第 {seq} 格"
    if roll["half_mode"] == "twin" or roll["current_slot"] == "B":
        base += f"·{roll['current_slot']}"
    return base


def _roll_summary(request: Request, roll: dict) -> dict:
    profile = request.app.state.profiles.get(roll["film_id"] or "")
    return {
        "id": roll["id"], "name": roll["name"], "kind": roll["kind"],
        "film_id": roll["film_id"],
        "film_name": profile.name if profile else None,
        "iso": profile.iso if profile else None,
        "capacity": roll["capacity"], "shot_count": roll["shot_count"],
        "status": roll["status"], "half_mode": roll["half_mode"],
        "display": _display(roll),
        "started_at": roll["started_at"], "developed_at": roll["developed_at"],
    }


def _frame_out(conn, f: dict, expose_photo: bool) -> dict:
    photo = get_photo(conn, f["photo_id"]) if f["photo_id"] else None
    out = {
        "id": f["id"], "seq": f["seq"], "half_slot": f["half_slot"],
        "half_type": f["half_type"], "note": f["note"],
        "note_status": f["note_status"], "archive_note": f["archive_note"],
        "ev": f["ev"],
        "photo_url": None, "rendered_url": None,
    }
    if expose_photo and photo:
        out["photo_url"] = photo["file_path"]
        out["rendered_url"] = photo["rendered_path"]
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
        "capacity": 36, "shot_count": 0, "status": "shooting",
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
        _frame_out(conn, f, expose_photo=expose) for f in list_frames(conn, roll_id)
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
            _frame_out(conn, f, expose_photo=True)
            for f in list_frames(conn, roll_id)
        ],
    }
