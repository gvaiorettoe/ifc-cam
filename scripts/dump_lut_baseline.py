#!/usr/bin/env python3
"""生成 iOS LUT 解析对照基准（格式矩阵 iOS 侧核对，2026-10-21）。

- 内置 .cube：对 Resources/Films/ 下全部 .cube 用 app.film_engine.color.parse_cube
  解析，dump 尺寸、全数组 SHA256（float32 小端字节序）、min/max 与抽点值到 JSON。
  逐值完整性由全数组哈希保证（任一值偏差即哈希不符），抽点用于容差断言与偏差定位。
- .3dl 测试向量：用 Web 的恒等生成器（identity_3dl_text）与轴序互换构造生成
  .3dl 文件，并 dump parse_3dl 的期望解析结果（同口径哈希 + 抽点），供 iOS 测试对照。

用法：.venv/bin/python scripts/dump_lut_baseline.py
输出：交接文档/iOS基准/lut/{cube_baseline.json, threedl_baseline.json, threedl/*.3dl}
"""
import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import numpy as np  # noqa: E402

from app.film_engine.color import (  # noqa: E402
    identity_3dl_text,
    parse_3dl,
    parse_cube,
)

FILMS_DIR = ROOT / "ios program" / "IFC Cam" / "IFC Cam" / "Resources" / "Films"
OUT_DIR = ROOT / "交接文档" / "iOS基准" / "lut"
THREEDL_DIR = OUT_DIR / "threedl"


SAMPLE_COUNT = 24


def dump_lut(arr: np.ndarray) -> dict:
    """(N, N, N, 3) float32 → 尺寸/哈希/抽点字典。展平顺序即 [b, g, r] 索引序。"""
    assert arr.dtype == np.float32 and arr.ndim == 4 and arr.shape[3] == 3
    n = int(arr.shape[0])
    flat = arr.reshape(-1)
    entries = n ** 3
    # 确定性抽点：8 个角、中心点，以及全数组均匀跨度的其余点（按条目索引）。
    corners = [
        (0, 0, 0), (0, 0, n - 1), (0, n - 1, 0), (0, n - 1, n - 1),
        (n - 1, 0, 0), (n - 1, 0, n - 1), (n - 1, n - 1, 0), (n - 1, n - 1, n - 1),
    ]
    corner_idx = {(b * n + g) * n + r for b, g, r in corners}
    stride_idx = {round(i * (entries - 1) / (SAMPLE_COUNT - 1)) for i in range(SAMPLE_COUNT)}
    picked = sorted(corner_idx | stride_idx)
    samples = []
    for idx in picked:
        b, rem = divmod(idx, n * n)
        g, r = divmod(rem, n)
        # float(np.float32) → float64 精确值；json 按 float64 最短表示序列化，
        # Swift 侧 JSONSerialization 读出 Double 再转 Float 可精确还原同一 float32。
        samples.append({
            "b": int(b), "g": int(g), "r": int(r),
            "values": [float(v) for v in arr[b, g, r]],
        })
    return {
        "size": n,
        "entries": entries,
        "data_sha256_f32le": hashlib.sha256(
            flat.astype("<f4").tobytes()
        ).hexdigest(),
        "min": float(arr.min()),
        "max": float(arr.max()),
        "samples": samples,
    }


def axis_swap_3dl_text() -> str:
    """与 tests/film_engine/test_color.py::test_parse_3dl_axis_order_swap_rb 同构造：
    2³ 网格，输出 (b, g, r)（R/B 互换），8 位。"""
    lines = ["3DMESH", "Mesh 8 8"]
    for b in (0, 255):
        for g in (0, 255):
            for r in (0, 255):
                lines.append(f"{b} {g} {r}")
    return "\n".join(lines) + "\n"


def headerless_3dl_text(size: int, peak: int) -> str:
    """无 3DMESH/Mesh 头的变体：按数值上限推断 8/10 位（parse_3dl 契约）。"""
    lines = []
    for b in range(size):
        for g in range(size):
            for r in range(size):
                lines.append(
                    f"{round(r * peak / (size - 1))} "
                    f"{round(g * peak / (size - 1))} "
                    f"{round(b * peak / (size - 1))}"
                )
    return "\n".join(lines) + "\n"


THREEDL_VECTORS = {
    # 恒等生成器（含 3DMESH + Mesh 8 10 + 输入刻度行）
    "identity4_10bit": identity_3dl_text(4),
    "identity17_10bit": identity_3dl_text(17),
    # 16 位输出位深（Mesh 位深上限）
    "identity4_16bit": identity_3dl_text(4, out_bits=16),
    # 无头变体：≤255 推断 8 位 / >255 推断 10 位
    "identity4_headerless_8bit": headerless_3dl_text(4, 255),
    "identity4_headerless_10bit": headerless_3dl_text(4, 1023),
    # 轴序互换：R/B 交换语义验证
    "axis_swap_rb_8bit": axis_swap_3dl_text(),
}


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    THREEDL_DIR.mkdir(parents=True, exist_ok=True)

    cube_files = sorted(FILMS_DIR.glob("*.cube"))
    if not cube_files:
        raise SystemExit(f"未找到内置 .cube：{FILMS_DIR}")

    cube_entries = {}
    for path in cube_files:
        arr = parse_cube(path.read_text(encoding="utf-8"))
        entry = dump_lut(arr)
        entry["file_sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        cube_entries[path.name] = entry
        print(f".cube {path.name}: size={entry['size']} "
              f"hash={entry['data_sha256_f32le'][:12]}…")

    threedl_entries = {}
    for name, text in THREEDL_VECTORS.items():
        (THREEDL_DIR / f"{name}.3dl").write_text(text, encoding="utf-8")
        arr = parse_3dl(text)
        entry = dump_lut(arr)
        entry["file"] = f"threedl/{name}.3dl"
        entry["file_sha256"] = hashlib.sha256(text.encode("utf-8")).hexdigest()
        threedl_entries[name] = entry
        print(f".3dl {name}: size={entry['size']} "
              f"hash={entry['data_sha256_f32le'][:12]}…")

    meta = {
        "generated_by": "scripts/dump_lut_baseline.py",
        "parser": "app/film_engine/color.py (parse_cube / parse_3dl)",
        "layout": "索引约定 [b, g, r]（R 最快），每格 3 通道连续；"
                  "data_sha256_f32le 为展平 float32 小端字节序列的 SHA256；"
                  "samples 为确定性抽点（8 角 + 中心 + 均匀跨度，含坐标与三通道值）",
        "tolerance": 1e-6,
        "python": sys.version.split()[0],
        "numpy": np.__version__,
    }
    (OUT_DIR / "cube_baseline.json").write_text(
        json.dumps({"meta": meta, "files": cube_entries}, ensure_ascii=False),
        encoding="utf-8")
    (OUT_DIR / "threedl_baseline.json").write_text(
        json.dumps({"meta": meta, "vectors": threedl_entries}, ensure_ascii=False),
        encoding="utf-8")
    print(f"\n写出 {len(cube_entries)} 个 .cube 基准、{len(threedl_entries)} 个 .3dl 向量 → "
          f"{OUT_DIR.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
