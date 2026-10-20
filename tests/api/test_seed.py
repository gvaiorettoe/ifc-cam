"""内置胶卷启动播种：全新数据目录冷启动即可选 3 款原创内置卷。

播种只复制/生成缺失文件，永不覆盖用户已有同名文件。
"""
import shutil
from pathlib import Path

import pytest
import yaml
from fastapi.testclient import TestClient

from app.config import get_settings
from app.film_engine.color import parse_cube
from app.main import create_app

BUILTIN_IDS = {"nuanyang400", "qingri100", "moji400"}
BUILTIN_NAMES = {"nuanyang400": "暖色 400", "qingri100": "日光 100", "moji400": "黑白 400"}
SRC_FILMS = Path("films")


def _cold_client(tmp_path, monkeypatch):
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "data"))
    return TestClient(create_app())


def test_cold_start_seeds_three_builtin_films(tmp_path, monkeypatch):
    with _cold_client(tmp_path, monkeypatch) as client:
        films = client.get("/api/films").json()
        ids = {f["id"] for f in films}
        assert BUILTIN_IDS <= ids
        assert {f["id"]: f["name"] for f in films if f["id"] in BUILTIN_IDS} == BUILTIN_NAMES
        # 内置卷开箱即可开卷拍摄
        resp = client.post("/api/rolls", json={"film_id": "nuanyang400", "name": "第一卷"})
        assert resp.status_code == 201, resp.text

    data = tmp_path / "data"
    for fid in BUILTIN_IDS:
        assert (data / "films" / f"{fid}.yaml").exists()
        cube = data / "luts" / f"{fid}.cube"
        assert cube.exists()
        lut = parse_cube(cube.read_text(encoding="utf-8"))
        # 占位 LUT 为合法恒等 cube：对角线颜色不变
        n = lut.shape[0]
        for i in (0, n // 2, n - 1):
            assert list(lut[i, i, i]) == pytest.approx([i / (n - 1)] * 3, abs=1e-6)


def test_seed_never_overwrites_existing_files(tmp_path, monkeypatch):
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "data"))
    settings = get_settings()
    # 用户改过描述的同名 YAML 与用户自己的 LUT 都不得被播种覆盖
    custom_yaml = yaml.safe_load((SRC_FILMS / "nuanyang400.yaml").read_text(encoding="utf-8"))
    custom_yaml["description"] = "用户自定义描述"
    dst = settings.films_dir / "nuanyang400.yaml"
    dst.write_text(yaml.safe_dump(custom_yaml, allow_unicode=True), encoding="utf-8")
    sentinel_lut = settings.luts_dir / "nuanyang400.cube"
    sentinel_lut.write_text("user lut", encoding="utf-8")

    with TestClient(create_app()):
        pass
    with TestClient(create_app()):  # 二次启动同样幂等
        pass

    assert "用户自定义描述" in dst.read_text(encoding="utf-8")
    assert sentinel_lut.read_text(encoding="utf-8") == "user lut"
    # 其余两款内置卷仍被补齐
    assert (settings.films_dir / "qingri100.yaml").exists()
    assert (settings.films_dir / "moji400.yaml").exists()


def test_existing_builtin_names_migrate_without_touching_custom_content(tmp_path, monkeypatch):
    monkeypatch.setenv("APP_DATA_DIR", str(tmp_path / "data"))
    settings = get_settings()
    dst = settings.films_dir / "moji400.yaml"
    source = (SRC_FILMS / "moji400.yaml").read_text(encoding="utf-8")
    dst.write_text(source.replace("name: 黑白 400", "name: 墨纪 400") + "\n# 用户备注\n", encoding="utf-8")
    custom = settings.films_dir / "nuanyang400.yaml"
    custom.write_text((SRC_FILMS / "nuanyang400.yaml").read_text(encoding="utf-8")
                      .replace("name: 暖色 400", "name: 我的暖色卷"), encoding="utf-8")
    with TestClient(create_app()) as client:
        names = {f["id"]: f["name"] for f in client.get("/api/films").json()}
        assert names["moji400"] == "黑白 400"
        assert names["nuanyang400"] == "我的暖色卷"
    assert dst.read_text(encoding="utf-8") == source + "\n# 用户备注\n"
    assert "name: 我的暖色卷" in custom.read_text(encoding="utf-8")
