import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from app.api import albums, films, frames, memories, photos, rolls, tasks, trips
from app.api import settings as settings_api
from app.config import get_settings
from app.film_engine.profiles import load_profiles
from app.store.db import init_db, insert_photo, unfinished_develop_tasks
from app.store.files import Storage
from app.store.seed import seed_builtin_films


class NoCacheStaticFiles(StaticFiles):
    """原型阶段静态站迭代频繁：禁启发式缓存，强制每次回源校验（ETag 仍保 304）。
    否则浏览器按旧 Last-Modified 长期复用旧 JS/CSS，改动不可见。"""

    async def get_response(self, path, scope):
        resp = await super().get_response(path, scope)
        resp.headers["Cache-Control"] = "no-cache"
        return resp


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
    seed_builtin_films(settings)  # 文件播种须在 load_profiles 之前
    app.state.profiles = load_profiles(settings.films_dir)
    app.state.lut_cache = {}
    conn = init_db(settings.data_dir / "app.db")
    app.state.db = conn
    app.state.db_insert_photo = lambda record: insert_photo(conn, record)

    app.include_router(films.router)
    app.include_router(photos.router)
    app.include_router(rolls.router)
    app.include_router(frames.router)
    app.include_router(tasks.router)
    app.include_router(trips.router)
    app.include_router(albums.router)
    app.include_router(memories.router)
    app.include_router(settings_api.router)
    # 技术修正 #7：不整目录挂载 data（会暴露 app.db 数据库与 LUT 等全部文件）。
    # 只按媒体子目录受限开放；公网多用户阶段须再改为按用户鉴权的媒体接口（见计划 E）。
    for sub in ("originals", "rendered", "thumbs", "live", "rolls"):
        (settings.data_dir / sub).mkdir(parents=True, exist_ok=True)
        app.mount(f"/media/{sub}", StaticFiles(directory=str(settings.data_dir / sub)), name=sub)
    # 前端静态站必须最后挂载：否则遮蔽所有 /api 与 /media 路由
    app.mount("/", NoCacheStaticFiles(directory=str(settings.static_dir), html=True), name="static")
    return app


app = create_app()
