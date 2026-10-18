from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from app.api import films, frames, photos, rolls
from app.config import get_settings
from app.film_engine.profiles import load_profiles
from app.store.db import init_db, insert_photo
from app.store.files import Storage


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(title="film-camera")

    app.state.settings = settings
    app.state.storage = Storage(settings.data_dir)
    app.state.profiles = load_profiles(settings.films_dir)
    app.state.lut_cache = {}
    conn = init_db(settings.data_dir / "app.db")
    app.state.db = conn
    app.state.db_insert_photo = lambda record: insert_photo(conn, record)

    app.include_router(films.router)
    app.include_router(photos.router)
    app.include_router(rolls.router)
    app.include_router(frames.router)
    # 技术修正 #7：不整目录挂载 data（会暴露 app.db 数据库与 LUT 等全部文件）。
    # 只按媒体子目录受限开放；公网多用户阶段须再改为按用户鉴权的媒体接口（见计划 E）。
    for sub in ("originals", "rendered", "thumbs", "live", "rolls"):
        (settings.data_dir / sub).mkdir(parents=True, exist_ok=True)
        app.mount(f"/media/{sub}", StaticFiles(directory=str(settings.data_dir / sub)), name=sub)
    return app


app = create_app()
