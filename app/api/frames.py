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
    """决策 #29：封卷前 note 随时可写/改/清空；封卷后只能追加 archive_note。"""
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
