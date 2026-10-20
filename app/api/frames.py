from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from app.rolls.machine import RollError, RollState, set_archive_note, set_note
from app.store.db import get_frame, get_roll, update_frame

router = APIRouter()


class NoteBody(BaseModel):
    note: str | None = None
    archive_note: str | None = None


@router.patch("/api/frames/{frame_id}/note")
def patch_note(request: Request, frame_id: int, body: NoteBody):
    """半格旁注写在 A 张，A/B 共用；旧 note 画幅继续兼容。"""
    conn = request.app.state.db
    frame = get_frame(conn, frame_id)
    if frame is None:
        raise HTTPException(status_code=404, detail="frame not found")
    roll = get_roll(conn, frame["roll_id"])
    closed = roll["status"] != "shooting"
    state = RollState(closed=closed)
    try:
        if body.archive_note is not None:
            if not closed:
                raise RollError("未封卷：请直接修改文字")
            set_archive_note(state, frame, body.archive_note)
            update_frame(conn, frame_id, archive_note=frame["archive_note"])
        else:
            if closed:
                raise RollError("胶卷已封卷：文字已冻结，请使用档案备注")
            set_note(state, frame, body.note or "")
            update_frame(conn, frame_id,
                         note=frame["note"], note_status=frame["note_status"])
    except RollError as e:
        raise HTTPException(status_code=409, detail=str(e)) from e
    return get_frame(conn, frame_id)
