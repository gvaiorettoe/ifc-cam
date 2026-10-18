import uuid
from pathlib import Path

import numpy as np
from PIL import Image


class Storage:
    """文件存储：原图永不修改；rendered/thumbs/rolls 可随时重建。"""

    def __init__(self, root: Path):
        self.root = Path(root)

    def path_for(self, rel: str) -> Path:
        return self.root / rel

    def save_original(self, data: bytes, ext: str) -> str:
        rel = f"originals/{uuid.uuid4().hex}.{ext.lstrip('.')}"
        path = self.path_for(rel)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return rel

    def save_live(self, data: bytes, ext: str) -> str:
        rel = f"live/{uuid.uuid4().hex}.{ext.lstrip('.')}"
        path = self.path_for(rel)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return rel

    def save_image(self, arr: np.ndarray, kind: str) -> str:
        if kind not in ("rendered", "thumbs", "rolls"):
            raise ValueError(f"unknown kind {kind}")
        rel = f"{kind}/{uuid.uuid4().hex}.png"
        path = self.path_for(rel)
        path.parent.mkdir(parents=True, exist_ok=True)
        Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8)).save(path)
        return rel

    def save_thumbnail(self, arr: np.ndarray, photo_id: int, size: int = 384) -> str:
        img = Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8))
        img.thumbnail((size, size))
        rel = f"thumbs/{photo_id}.jpg"
        path = self.path_for(rel)
        path.parent.mkdir(parents=True, exist_ok=True)
        img.save(path, "JPEG", quality=82)
        return rel
