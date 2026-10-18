"""内置胶卷文件播种：全新数据目录冷启动即可选 3 款原创内置卷。

内置卷 YAML 随源码存放在项目根 `films/`，运行时引擎读 `data/films/`；
此处只把缺失的 YAML 复制过去、为缺失的占位 LUT 生成恒等 cube
（与 scripts/make_identity_luts.py 同一 `identity_cube_text(17)` 逻辑），
已有同名文件一律不动——用户可能改过描述或换过自己的 LUT。
"""
import shutil
from pathlib import Path

import yaml

from app.config import Settings
from app.film_engine.color import identity_cube_text

BUILTIN_FILMS_DIR = Path(__file__).resolve().parents[2] / "films"


def seed_builtin_films(settings: Settings) -> None:
    for src in sorted(BUILTIN_FILMS_DIR.glob("*.yaml")):
        dst = settings.films_dir / src.name
        if not dst.exists():
            shutil.copyfile(src, dst)
        lut_file = yaml.safe_load(dst.read_text(encoding="utf-8")).get("lut_file")
        if lut_file:
            lut_path = settings.luts_dir / lut_file
            if not lut_path.exists():
                lut_path.write_text(identity_cube_text(17), encoding="utf-8")
