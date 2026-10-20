"""Seed built-in film files while preserving user-edited profiles and LUTs."""
import shutil
from pathlib import Path

import yaml

from app.config import Settings
from app.film_engine.color import identity_cube_text

BUILTIN_FILMS_DIR = Path(__file__).resolve().parents[2] / "films"
BUILTIN_RENAMES = {
    "moji400": ("墨纪 400", "黑白 400"),
    "nuanyang400": ("暖阳 400", "暖色 400"),
    "qingri100": ("晴日 100", "日光 100"),
}


def _refresh_default_name(dst: Path, film_id: str) -> None:
    """Rename only the original built-in label; leave user names and other bytes alone."""
    old_name, new_name = BUILTIN_RENAMES[film_id]
    source = dst.read_text(encoding="utf-8")
    data = yaml.safe_load(source)
    if (data.get("id") != film_id or data.get("kind", "builtin") != "builtin"
            or data.get("name") != old_name):
        return
    old_line = f"name: {old_name}"
    lines = source.splitlines(keepends=True)
    for index, line in enumerate(lines):
        if line.rstrip("\r\n") == old_line:
            lines[index] = f"name: {new_name}" + line[len(old_line):]
            dst.write_text("".join(lines), encoding="utf-8")
            return


def seed_builtin_films(settings: Settings) -> None:
    for src in sorted(BUILTIN_FILMS_DIR.glob("*.yaml")):
        dst = settings.films_dir / src.name
        if not dst.exists():
            shutil.copyfile(src, dst)
        elif src.stem in BUILTIN_RENAMES:
            _refresh_default_name(dst, src.stem)
        lut_file = yaml.safe_load(dst.read_text(encoding="utf-8")).get("lut_file")
        if lut_file:
            lut_path = settings.luts_dir / lut_file
            if not lut_path.exists():
                lut_path.write_text(identity_cube_text(17), encoding="utf-8")
