import numpy as np
from PIL import Image

from app.store.files import Storage


def test_save_original_and_path_for(tmp_path):
    st = Storage(tmp_path)
    rel = st.save_original(b"\x89PNG-fake", "png")
    assert rel.startswith("originals/")
    assert rel.endswith(".png")
    assert st.path_for(rel).read_bytes() == b"\x89PNG-fake"


def test_save_image_roundtrip(tmp_path):
    st = Storage(tmp_path)
    arr = (np.random.default_rng(1).random((16, 16, 3)) * 255).astype(np.uint8)
    rel = st.save_image(arr.astype(np.float32) / 255.0, "rendered")
    back = np.asarray(Image.open(st.path_for(rel)))
    assert back.shape == (16, 16, 3)
