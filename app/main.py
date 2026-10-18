import asyncio
from contextlib import asynccontextmanager
from datetime import datetime

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from app.api import films, frames, photos, rolls, tasks, trips
from app.config import get_settings
from app.film_engine.profiles import load_profiles
from app.store.db import (
    init_db, insert_photo, insert_roll, list_rolls, unfinished_develop_tasks,
)
from app.store.files import Storage


def _seed_builtin_roll(app: FastAPI) -> None:
    """内置卷启动播种（授权小任务）：空胶卷架首次启动时，用第一支内置胶卷
    预置一支可立即拍摄的空卷，保证样机开箱即有可演示内容。已有卷则不动。"""
    if list_rolls(app.state.db):
        return
    builtin = sorted(
        (p for p in app.state.profiles.values() if p.kind == "builtin"),
        key=lambda p: p.id,
    )
    if not builtin:
        return
    profile = builtin[0]
    now = datetime.now()
    insert_roll(app.state.db, {
        "name": f"{profile.name} · {now:%m月%d日}",
        "kind": "shooting", "film_id": profile.id,
        "capacity": 36, "shot_count": 0, "status": "shooting",
        "started_at": now.isoformat(timespec="seconds"), "developed_at": None,
        "film_stock": None, "film_info": None, "format": None, "camera": None,
        "shoot_started_at": None, "dev_process": None, "dev_machine": None,
        "dev_lab": None, "half_mode": "full", "pending_advance": 0,
        "current_seq": 1, "current_slot": "A",
    })


@asynccontextmanager
async def lifespan(app: FastAPI):
    # 断点续冲（技术修正 #4）：重启后未完成的冲扫任务重新入队；
    # running 视为中断，重试语义会跳过已渲染帧，不覆盖已验证成片
    for task in unfinished_develop_tasks(app.state.db):
        asyncio.create_task(rolls._run_develop(app, task["id"], task["roll_id"]))
    yield


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(title="film-camera", lifespan=lifespan)

    app.state.settings = settings
    app.state.storage = Storage(settings.data_dir)
    app.state.profiles = load_profiles(settings.films_dir)
    app.state.lut_cache = {}
    conn = init_db(settings.data_dir / "app.db")
    app.state.db = conn
    app.state.db_insert_photo = lambda record: insert_photo(conn, record)
    _seed_builtin_roll(app)

    app.include_router(films.router)
    app.include_router(photos.router)
    app.include_router(rolls.router)
    app.include_router(frames.router)
    app.include_router(tasks.router)
    app.include_router(trips.router)
    # 技术修正 #7：不整目录挂载 data（会暴露 app.db 数据库与 LUT 等全部文件）。
    # 只按媒体子目录受限开放；公网多用户阶段须再改为按用户鉴权的媒体接口（见计划 E）。
    for sub in ("originals", "rendered", "thumbs", "live", "rolls"):
        (settings.data_dir / sub).mkdir(parents=True, exist_ok=True)
        app.mount(f"/media/{sub}", StaticFiles(directory=str(settings.data_dir / sub)), name=sub)
    # 前端静态站必须最后挂载：否则遮蔽所有 /api 与 /media 路由
    app.mount("/", StaticFiles(directory=str(settings.static_dir), html=True), name="static")
    return app


app = create_app()
