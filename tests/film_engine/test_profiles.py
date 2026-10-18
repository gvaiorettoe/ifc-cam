from pathlib import Path

import yaml

from app.film_engine.profiles import load_profile, load_profiles

SAMPLE = {
    "id": "nuanyang400",
    "name": "暖阳 400",
    "iso": 400,
    "kind": "builtin",
    "lut_file": "nuanyang400.cube",
    "ev_bias": 0.0,
    "curve": [[0.0, 0.0], [0.25, 0.23], [0.5, 0.5], [0.75, 0.78], [1.0, 0.96]],
    "grain_strength": 0.04,
    "grain_size": 3,
    "halation_enabled": False,
    "halation_strength": 0.0,
    "halation_radius": 0.0,
    "halation_tint": [1.0, 0.4, 0.25],
    "description": "暖调柔和，人像肤色取向，高光宽容度大",
}


def test_load_profile(tmp_path):
    p = tmp_path / "nuanyang400.yaml"
    p.write_text(yaml.safe_dump(SAMPLE), encoding="utf-8")
    prof = load_profile(p)
    assert prof.id == "nuanyang400"
    assert prof.iso == 400
    assert prof.halation_enabled is False
    assert prof.curve[2] == [0.5, 0.5]


def test_load_profiles_keyed_by_id(tmp_path):
    (tmp_path / "a.yaml").write_text(yaml.safe_dump(SAMPLE), encoding="utf-8")
    other = dict(SAMPLE, id="qingri100", name="晴日 100", lut_file=None)
    (tmp_path / "b.yaml").write_text(yaml.safe_dump(other), encoding="utf-8")
    profs = load_profiles(tmp_path)
    assert set(profs) == {"nuanyang400", "qingri100"}
    assert profs["qingri100"].lut_file is None


def test_repo_films_load():
    prof = load_profile(Path("films/nuanyang400.yaml"))
    assert prof.id == "nuanyang400"
    for film_id in ("qingri100", "moji400"):
        assert load_profile(Path(f"films/{film_id}.yaml")).id == film_id
