"""应用设置（后端持久化，行为规则以后端为准；前端只读与提交）。"""
from fastapi import APIRouter, Request
from pydantic import BaseModel

from app.store.db import get_setting, set_setting

router = APIRouter()


class SettingsBody(BaseModel):
    free_advance: bool | None = None


@router.get("/api/settings")
def read_settings(request: Request):
    conn = request.app.state.db
    return {"free_advance": get_setting(conn, "free_advance", "0") == "1"}


@router.put("/api/settings")
def update_settings(request: Request, body: SettingsBody):
    conn = request.app.state.db
    if body.free_advance is not None:
        set_setting(conn, "free_advance", "1" if body.free_advance else "0")
    return read_settings(request)
