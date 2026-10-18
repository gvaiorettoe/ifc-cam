import os
from dataclasses import dataclass
from pathlib import Path

_SUBDIRS = ("originals", "rendered", "live", "rolls", "thumbs", "luts")


@dataclass
class Settings:
    data_dir: Path
    films_dir: Path
    luts_dir: Path
    static_dir: Path


def get_settings() -> Settings:
    root = Path(os.environ.get("APP_DATA_DIR", "./data"))
    for sub in _SUBDIRS:
        (root / sub).mkdir(parents=True, exist_ok=True)
    films_dir = root / "films"
    films_dir.mkdir(parents=True, exist_ok=True)
    # 前端是源码不是数据：static 固定在项目内 app/static，与数据目录解耦
    static_dir = Path(__file__).parent / "static"
    return Settings(
        data_dir=root,
        films_dir=films_dir,
        luts_dir=root / "luts",
        static_dir=static_dir,
    )
