#!/usr/bin/env python3
"""真机验收容器校验（交接文档/2026-10-22-真机验收清单.md 配套脚本）。

拉取 IFC Cam 数据容器到 tmp_verify/device/container/，校验：
  A. 主库 photos.sqlite：render_ev_bias 全为 0（F3 落盘不重复补偿）
  B. 实验室 lab-captures：记录数=文件数、无 tmp 残留（F1 零孤儿）
  C. 最新两张实验室照片亮度：EV+3 拍摄者显著亮于 EV-3（F3 硬件承载）
  D. 最新两张普通模式照片（广角/长焦档位各一）：中心视野内容显著不同（D3 真实镜头）

用法：python3 scripts/verify_device_container.py
"""
from __future__ import annotations

import json
import sqlite3
import subprocess
import sys
from pathlib import Path

DEVICE = "00008150-00016C5836E8C01C"
ROOT = Path(__file__).resolve().parent.parent
DEST = ROOT / "tmp_verify" / "device" / "container"


def run(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    return proc.stdout + proc.stderr


def pull_container() -> bool:
    DEST.mkdir(parents=True, exist_ok=True)
    out = run([
        "xcrun", "devicectl", "device", "copy", "from",
        "--device", DEVICE,
        "--domain-type", "appDataContainer",
        "--domain-identifier", "top.ifccam.app",
        "--source", "Documents",
        "--destination", str(DEST),
        "--remove-existing-content", "true",
    ])
    print(out.strip()[:400])
    return (DEST / "Documents").exists() or any(DEST.iterdir())


def luma(path: Path) -> float:
    """解码照片求中心区域平均亮度（HEIC 经 sips 转 PNG）。"""
    from PIL import Image
    png = path
    if path.suffix.lower() in (".heic", ".heif"):
        png = path.with_suffix(".sips.png")
        subprocess.run(["sips", "-s", "format", "png", str(path), "--out", str(png)],
                       capture_output=True)
    im = Image.open(png).convert("L")
    w, h = im.size
    im = im.crop((w // 4, h // 4, w * 3 // 4, h * 3 // 4)).resize((64, 64))
    return sum(im.getdata()) / (64 * 64)


def mean_abs_diff(a: Path, b: Path) -> float:
    from PIL import Image
    def grid(p: Path):
        png = p
        if p.suffix.lower() in (".heic", ".heif"):
            png = p.with_suffix(".sips.png")
            subprocess.run(["sips", "-s", "format", "png", str(p), "--out", str(png)],
                           capture_output=True)
        im = Image.open(png).convert("L").resize((32, 32))
        return list(im.getdata())
    ga, gb = grid(a), grid(b)
    return sum(abs(x - y) for x, y in zip(ga, gb)) / len(ga)


def photos_db_dir(base: Path) -> tuple[sqlite3.Connection | None, Path | None]:
    db = base / "photos.sqlite"
    if not db.exists():
        return None, None
    return sqlite3.connect(db), base


def main() -> int:
    if not pull_container():
        print("容器拉取失败")
        return 1

    docs = DEST
    for cand in [DEST / "Documents", DEST]:
        if (cand / "photos").exists() or (cand / "lab-captures").exists():
            docs = cand
            break
    report: dict[str, object] = {"docs": str(docs)}
    failures: list[str] = []

    # A. 主库 render_ev_bias
    main_db, main_dir = photos_db_dir(docs / "photos")
    if main_db:
        total = main_db.execute("SELECT COUNT(*) FROM photos").fetchone()[0]
        nonzero = main_db.execute(
            "SELECT COUNT(*) FROM photos WHERE render_ev_bias != 0").fetchone()[0]
        report["main_photos"] = {"total": total, "render_ev_bias_nonzero": nonzero}
        if nonzero:
            failures.append(f"主库存在 render_ev_bias != 0 的照片 {nonzero}/{total}")
        main_db.close()
    else:
        report["main_photos"] = "无主库（尚未拍过）"

    # B/C. 实验室
    lab_db, lab_dir = photos_db_dir(docs / "lab-captures")
    if lab_db and lab_dir:
        rows = lab_db.execute(
            "SELECT fileName, byteSize, render_ev_bias FROM photos ORDER BY createdAt").fetchall()
        files = {p.name for p in lab_dir.iterdir()
                 if p.is_file() and not p.name.endswith((".sqlite", ".sqlite-wal", ".sqlite-shm", ".sips.png"))}
        tmps = [f for f in files if f.startswith("tmp_")]
        names = {r[0] for r in rows}
        orphans = files - names - {"photos.sqlite"} - {n for n in files if n.endswith(".sqlite")}
        ev_nonzero = sum(1 for r in rows if r[2] != 0)
        report["lab"] = {"records": len(rows), "files": len(files), "tmp": tmps,
                         "orphans": sorted(orphans), "ev_nonzero": ev_nonzero}
        if tmps or orphans or len(rows) != len(files):
            failures.append(f"实验室一致性异常：tmp={tmps} orphans={sorted(orphans)} "
                            f"records={len(rows)} files={len(files)}")
        if ev_nonzero:
            failures.append(f"实验室 {ev_nonzero} 张 render_ev_bias != 0")

        # C. 最新两张 = F3 用例 EV-3 先拍、EV+3 后拍
        if len(rows) >= 2:
            older, newer = rows[-2][0], rows[-1][0]
            dark, bright = luma(lab_dir / older), luma(lab_dir / newer)
            report["f3_ev"] = {"ev_minus3_file": older, "ev_plus3_file": newer,
                               "luma_minus3": round(dark, 2), "luma_plus3": round(bright, 2)}
            if bright <= dark + 5:
                failures.append(f"EV+3 成片亮度 {bright:.1f} 未显著高于 EV-3 {dark:.1f}")
        lab_db.close()
    else:
        report["lab"] = "无实验室库"

    # D. 普通模式最新两张（testRealZoom 广角先拍、长焦后拍）
    if main_dir:
        conn = sqlite3.connect(main_dir / "photos.sqlite")
        rows = conn.execute(
            "SELECT fileName FROM photos ORDER BY createdAt DESC LIMIT 2").fetchall()
        conn.close()
        if len(rows) == 2:
            tele_file, wide_file = main_dir / rows[0][0], main_dir / rows[1][0]
            diff = mean_abs_diff(wide_file, tele_file)
            report["zoom"] = {"wide": rows[1][0], "tele": rows[0][0],
                              "mean_abs_diff": round(diff, 2)}
            if diff <= 4.0:
                failures.append(f"广角/长焦成片差异 {diff:.2f} 不显著（疑似同镜头数码放大）")
        else:
            report["zoom"] = f"主库照片数 {len(rows)} 不足 2 张"

    print(json.dumps(report, ensure_ascii=False, indent=2))
    if failures:
        print("\n未通过项：")
        for f in failures:
            print(" -", f)
        return 1
    print("\n容器校验全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
