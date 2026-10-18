from dataclasses import dataclass
from pathlib import Path

import yaml


@dataclass
class FilmProfile:
    id: str
    name: str
    iso: int
    kind: str  # "builtin" | "custom"
    lut_file: str | None
    ev_bias: float
    curve: list[list[float]]
    grain_strength: float
    grain_size: int
    halation_enabled: bool
    halation_strength: float
    halation_radius: float
    halation_tint: list[float]
    description: str


def load_profile(path: Path) -> FilmProfile:
    data = yaml.safe_load(Path(path).read_text(encoding="utf-8"))
    return FilmProfile(
        id=data["id"],
        name=data["name"],
        iso=int(data["iso"]),
        kind=data.get("kind", "builtin"),
        lut_file=data.get("lut_file"),
        ev_bias=float(data.get("ev_bias", 0.0)),
        curve=[[float(x), float(y)] for x, y in data.get("curve", [[0, 0], [1, 1]])],
        grain_strength=float(data.get("grain_strength", 0.0)),
        grain_size=int(data.get("grain_size", 1)),
        halation_enabled=bool(data.get("halation_enabled", False)),
        halation_strength=float(data.get("halation_strength", 0.0)),
        halation_radius=float(data.get("halation_radius", 0.0)),
        halation_tint=[float(c) for c in data.get("halation_tint", [1.0, 0.4, 0.25])],
        description=data.get("description", ""),
    )


def load_profiles(films_dir: Path) -> dict[str, FilmProfile]:
    result: dict[str, FilmProfile] = {}
    for path in sorted(Path(films_dir).glob("*.yaml")):
        prof = load_profile(path)
        result[prof.id] = prof
    return result
