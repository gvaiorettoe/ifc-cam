from pathlib import Path

from app.config import get_settings


def test_settings_use_env_data_dir(tmp_path, monkeypatch):
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "appdata"))
    s = get_settings()
    assert s.data_dir == tmp_path / "appdata"
    for sub in ("originals", "rendered", "live", "rolls", "thumbs", "luts"):
        assert (s.data_dir / sub).is_dir()
    assert s.films_dir.is_dir()
