"""Build grain-free companions of the iOS colour references (F2 parity fallback).

The main manifest outputs include deterministic-but-platform-specific grain
(numpy PCG64 + PIL resize), which Swift cannot reproduce pixel-exact. Per plan
F2, parity is first checked on grain-free intermediates; grain is validated
statistically on the iOS side. This script reruns the identical pipeline with
grain_strength forced to 0 and writes its own manifest — it never touches the
primary manifest.json or its hashes.

Run: .venv/bin/python scripts/build_ios_reference_nograin.py
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import platform
import sys

import numpy as np
from PIL import Image, __version__ as pillow_version

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from app.film_engine.color import parse_cube
from app.film_engine.pipeline import process
from app.film_engine.profiles import load_profile

BASE = ROOT / "交接文档" / "iOS基准"
OUT = BASE / "nograin"


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    primary = json.loads((BASE / "manifest.json").read_text(encoding="utf-8"))
    cases = [item["case"] for item in primary["inputs"]]
    inputs = []
    for item in primary["inputs"]:
        p = ROOT / item["path"]
        inputs.append(np.asarray(Image.open(p).convert("RGB"), dtype=np.float32) / 255.0)
    manifest = {"schema": 1, "generated": "2026-10-20", "grain": "disabled (grain_strength=0)",
                    "purpose": "F2 iOS parity comparison on grain-free intermediates",
                    "python": platform.python_version(), "numpy": np.__version__,
                    "pillow": pillow_version, "profiles": []}
    for film_id in ("nuanyang400", "qingri100", "moji400"):
        profile = load_profile(ROOT / "data" / "films" / f"{film_id}.yaml")
        profile.grain_strength = 0.0   # 仅此覆盖；EV/曲线/LUT 与主基准完全一致
        lut = parse_cube((ROOT / "data" / "luts" / str(profile.lut_file)).read_text(encoding="utf-8"))
        item = {"id": film_id, "outputs": []}
        (OUT / film_id).mkdir(parents=True, exist_ok=True)
        for i, (name, image) in enumerate(zip(cases, inputs)):
            result = process(image, profile, lut=lut, ev=0.0, seed=primary["seed"])
            p = OUT / film_id / f"{i:02d}_{name}.png"
            Image.fromarray((np.clip(result.image, 0, 1) * 255).astype(np.uint8), "RGB").save(p)
            item["outputs"].append({"case": name, "path": str(p.relative_to(ROOT)),
                                    "sha256": sha(p), "status": result.status,
                                    "qc_reasons": result.qc_reasons})
        manifest["profiles"].append(item)
    (OUT / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("built grain-free references:", OUT)


if __name__ == "__main__":
    main()
