"""Build deterministic, shareable Web colour references for the iOS parity test.

Run: .venv/bin/python scripts/build_ios_reference.py
No personal photographs are copied into the handoff package.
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

OUT = ROOT / "交接文档" / "iOS基准"
SIZE = 128
SEED = 20261019


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def test_image(index: int) -> np.ndarray:
    y, x = np.mgrid[:SIZE, :SIZE].astype(np.float32)
    u, v = x / (SIZE - 1), y / (SIZE - 1)
    ramp = np.stack([u, v, (u + v) / 2], axis=-1)
    if index == 0: return ramp
    if index == 1: return np.clip(ramp * .18 + .03, 0, 1)
    if index == 2: return np.clip(ramp * .65 + .34, 0, 1)
    if index == 3: return np.where((u > .35)[..., None], .92, .08).astype(np.float32) * np.ones_like(ramp)
    if index == 4: return np.stack([.36 + .40*u, .20 + .30*v, .14 + .22*u], -1)
    if index == 5: return np.stack([.95*u, .12 + .1*v, .82*(1-u)], -1)
    if index == 6: return np.repeat(u[..., None], 3, axis=-1)
    if index == 7: return np.where(((x//16 + y//16) % 2)[..., None] == 0, .18, .82).astype(np.float32) * np.ones_like(ramp)
    if index == 8: return np.stack([.1 + .8*u, .48 + .1*v, .88 - .7*u], -1)
    return np.stack([.75 - .4*v, .58 - .2*v, .36 + .1*u], -1)


def main() -> None:
    (OUT / "inputs").mkdir(parents=True, exist_ok=True)
    manifest = {"schema": 1, "generated": "2026-10-19", "seed": SEED,
                "size": [SIZE, SIZE], "mode": "RGB8", "color_space": "sRGB",
                "python": platform.python_version(), "numpy": np.__version__,
                "pillow": pillow_version, "inputs": [], "profiles": []}
    cases = ["gradient", "low_light", "high_key", "backlight", "skin_tone_patch",
             "saturated", "grayscale", "checker", "cool_warm", "warm_patch"]
    inputs = []
    for i, name in enumerate(cases):
        p = OUT / "inputs" / f"{i:02d}_{name}.png"
        arr = np.clip(test_image(i), 0, 1).astype(np.float32)
        Image.fromarray((arr * 255).astype(np.uint8), "RGB").save(p)
        inputs.append(np.asarray(Image.open(p).convert("RGB"), dtype=np.float32) / 255.0)
        manifest["inputs"].append({"case": name, "path": str(p.relative_to(ROOT)),
                                   "sha256": sha(p), "source": "original deterministic synthetic chart"})
    for film_id in ("nuanyang400", "qingri100", "moji400"):
        profile_path = ROOT / "data" / "films" / f"{film_id}.yaml"
        profile = load_profile(profile_path)
        lut_path = ROOT / "data" / "luts" / str(profile.lut_file)
        lut = parse_cube(lut_path.read_text(encoding="utf-8"))
        item = {"id": film_id, "profile_sha256": sha(profile_path),
                "lut_sha256": sha(lut_path), "outputs": []}
        (OUT / film_id).mkdir(exist_ok=True)
        for i, (name, image) in enumerate(zip(cases, inputs)):
            result = process(image, profile, lut=lut, ev=0.0, seed=SEED)
            p = OUT / film_id / f"{i:02d}_{name}.png"
            Image.fromarray((np.clip(result.image, 0, 1) * 255).astype(np.uint8), "RGB").save(p)
            item["outputs"].append({"case": name, "path": str(p.relative_to(ROOT)),
                                    "sha256": sha(p), "status": result.status,
                                    "qc_reasons": result.qc_reasons})
        manifest["profiles"].append(item)
    (OUT / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("built 10 inputs and 30 outputs:", OUT)


if __name__ == "__main__":
    main()
