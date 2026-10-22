from fastapi import APIRouter, Request

router = APIRouter()


@router.get("/api/films")
def list_films(request: Request):
    profiles = request.app.state.profiles
    return [
        {"id": p.id, "name": p.name, "iso": p.iso, "kind": p.kind, "description": p.description}
        for p in profiles.values()
    ]


# ---- 自定义 LUT 上传（.cube → 我的胶卷） ----

import uuid

import numpy as np
import yaml
from fastapi import Form, HTTPException, UploadFile

from app.film_engine.color import (
    lut_to_cube_text,
    parse_3dl,
    parse_cube,
    parse_hald_clut_png,
    parse_spi3d,
)
from app.film_engine.profiles import load_profile

PROTECT_CURVE = [[0.0, 0.03], [0.5, 0.5], [1.0, 0.97]]
IDENTITY_CURVE = [[0.0, 0.0], [1.0, 1.0]]


def analyze_cube(lut: np.ndarray) -> dict:
    """占位级 LUT 分析：灰阶输出的范围与单调性统计。
    算法校色阶段再精化（亮度/对比度响应拟合）。"""
    flat = lut.reshape(-1, 3)
    return {
        "out_min": float(flat.min()), "out_max": float(flat.max()),
        "out_mean": float(flat.mean()),
    }


@router.post("/api/films/custom", status_code=201)
async def create_custom_film(
    request: Request,
    file: UploadFile,
    name: str = Form(...),
    mode: str = Form("direct"),
    grain: bool = Form(False),
    halation: bool = Form(False),
):
    if mode not in ("direct", "optimized"):
        raise HTTPException(status_code=400, detail="mode 只能是 direct / optimized")
    content = await file.read()
    ext = (file.filename or "").rsplit(".", 1)[-1].lower()
    if ext not in ("cube", "3dl", "spi3d", "png"):
        raise HTTPException(status_code=400,
                            detail="暂不支持的 LUT 格式：请提供 .cube / .3dl / .spi3d / "
                                   "Hald CLUT PNG 文件（厂商 .look 为私有二进制格式，无法支持）")
    try:
        # 计划 A 严格校验（G1-FMT1 / 2026-10-21 主流格式扩展）：3D .cube / .3dl / .spi3d /
        # Hald CLUT PNG；拒绝 1D/2D、非默认 DOMAIN、非规范网格、非有限值、越界值；
        # ValueError 带中文原因，直接透传给用户。BOM 与注释变体兼容。
        if ext == "png":
            lut = parse_hald_clut_png(content)   # Hald CLUT 是二进制图像，不做文本解码
        else:
            text = content.decode("utf-8-sig")
            lut = {"cube": parse_cube, "3dl": parse_3dl, "spi3d": parse_spi3d}[ext](text)
    except (ValueError, UnicodeDecodeError) as e:
        raise HTTPException(
            status_code=400,
            detail=f"无法解析 .{ext}：{e}（提示：请使用为照片输出色彩空间制作的 3D LUT，"
                   f"调色软件导出的 LOG 还原 LUT 不适用）",
        ) from e
    if mode == "optimized":
        analyze_cube(lut)  # 统计结果预留：算法校色阶段用于精化保护曲线
    settings = request.app.state.settings
    film_id = f"custom_{uuid.uuid4().hex[:8]}"
    # 统一入库为规范 .cube：.3dl/.spi3d/Hald PNG 上传在此转换，管线只读 .cube（G1-FMT1 转换语义）
    stored = content if ext == "cube" else lut_to_cube_text(lut).encode("utf-8")
    (settings.luts_dir / f"{film_id}.cube").write_bytes(stored)
    profile_dict = {
        "id": film_id, "name": name, "iso": 400, "kind": "custom",
        "lut_file": f"{film_id}.cube",
        "ev_bias": 0.0,
        "curve": PROTECT_CURVE if mode == "optimized" else IDENTITY_CURVE,
        "grain_strength": 0.08 if grain else 0.0, "grain_size": 2,
        "halation_enabled": bool(halation),
        "halation_strength": 0.4 if halation else 0.0, "halation_radius": 6.0,
        "halation_tint": [1.0, 0.4, 0.25],
        "description": "我的自定义胶卷",
    }
    yaml_path = settings.films_dir / f"{film_id}.yaml"
    yaml_path.write_text(
        yaml.safe_dump(profile_dict, allow_unicode=True), encoding="utf-8"
    )
    profile = load_profile(yaml_path)
    request.app.state.profiles[film_id] = profile  # 立即生效，重启自动拾取
    return {
        "id": profile.id, "name": profile.name, "iso": profile.iso,
        "kind": profile.kind, "curve": profile.curve,
        "description": profile.description,
    }
