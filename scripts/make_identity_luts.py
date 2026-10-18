"""生成恒等占位 LUT：python scripts/make_identity_luts.py data/luts nuanyang400 qingri100 moji400"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.film_engine.color import identity_cube_text


def main() -> None:
    out_dir = Path(sys.argv[1])
    out_dir.mkdir(parents=True, exist_ok=True)
    for film_id in sys.argv[2:]:
        (out_dir / f"{film_id}.cube").write_text(identity_cube_text(17), encoding="utf-8")
        print(f"wrote {out_dir / (film_id + '.cube')}")


if __name__ == "__main__":
    main()
