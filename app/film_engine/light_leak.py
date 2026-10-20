"""A restrained, deterministic edge light leak for an already rendered frame.

Only the saved final rendition receives this effect. The original photo file is
never opened for writing, so retries produce the same result without data loss.
"""
import random

import numpy as np


def apply_light_leak(image: np.ndarray, seed: int) -> np.ndarray:
    rng = random.Random(seed)
    height, width = image.shape[:2]
    edge = rng.choice((0.0, 1.0))
    center_y = rng.uniform(0.2, 0.8)
    spread_x = rng.uniform(0.22, 0.38)
    spread_y = rng.uniform(0.35, 0.65)
    strength = rng.uniform(0.19, 0.29)
    yy, xx = np.ogrid[0:height, 0:width]
    distance = (((xx / max(width - 1, 1) - edge) / spread_x) ** 2
                + ((yy / max(height - 1, 1) - center_y) / spread_y) ** 2)
    alpha = (np.exp(-2.2 * distance) * strength).astype(np.float32)[..., None]
    warm = np.array([1.0, 0.48, 0.17], dtype=np.float32)
    source = np.asarray(image, dtype=np.float32)
    return np.clip(source + (1.0 - source) * alpha * warm, 0, 1)
