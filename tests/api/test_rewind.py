"""Empty-roll rewind preserves the original and defers any leak to the final render."""

import time

import numpy as np

from app.film_engine.light_leak import apply_light_leak
from app.store.db import get_photo, get_roll
from tests.api.conftest import make_png, open_roll


def _wait_task(client, task_id):
    deadline = time.time() + 30
    while time.time() < deadline:
        state = client.get(f"/api/tasks/{task_id}").json()
        if state["status"] in ("done", "failed"):
            return state
        time.sleep(.05)
    raise AssertionError("develop task timeout")


def test_empty_roll_rewinds_to_mine_and_resumes(client):
    rid = open_roll(client)
    assert client.post(f"/api/rolls/{rid}/develop").status_code == 409
    rewound = client.post(f"/api/rolls/{rid}/rewind")
    assert rewound.status_code == 200
    assert rewound.json()["status"] == "rewound"
    assert any(r["id"] == rid and r["status"] == "rewound"
               for r in client.get("/api/rolls").json()["rolls"])
    saved = get_roll(client.app.state.db, rid)
    assert saved["rewound_at"]
    assert client.post(f"/api/rolls/{rid}/rewind").status_code == 200
    assert get_roll(client.app.state.db, rid)["rewound_at"] == saved["rewound_at"]
    assert client.post(f"/api/rolls/{rid}/shoot", files={
        "file": ("shot.png", make_png(), "image/png")}).status_code == 409
    assert client.post(f"/api/rolls/{rid}/develop").status_code == 409
    assert client.post(f"/api/rolls/{rid}/reload").json()["status"] == "shooting"
    assert client.post(f"/api/rolls/{rid}/reload").status_code == 409
    shot = client.post(f"/api/rolls/{rid}/shoot", files={
        "file": ("shot.png", make_png(), "image/png")})
    assert shot.status_code == 201
    assert client.post(f"/api/rolls/{rid}/rewind").status_code == 409


def test_rewind_leak_only_on_final_render_and_original_unchanged(client, monkeypatch):
    # Force the rare branch so preservation and application are testable.
    decisions = iter((0, 0, 12345))
    monkeypatch.setattr("app.api.rolls.secrets.randbelow", lambda _: next(decisions))
    leak_calls = []
    def tracked_leak(image, seed):
        leak_calls.append(seed)
        return apply_light_leak(image, seed)
    monkeypatch.setattr("app.api.rolls.apply_light_leak", tracked_leak)
    rid = open_roll(client)
    assert client.post(f"/api/rolls/{rid}/rewind").status_code == 200
    roll = get_roll(client.app.state.db, rid)
    assert (roll["light_leak_seq"], roll["light_leak_seed"]) == (1, 12345)
    assert client.post(f"/api/rolls/{rid}/reload").status_code == 200
    original_bytes = make_png((100, 100, 100))
    shot = client.post(f"/api/rolls/{rid}/shoot", files={
        "file": ("shot.png", original_bytes, "image/png")})
    assert shot.status_code == 201
    photo_id = client.app.state.db.execute(
        "SELECT photo_id FROM frames WHERE id = ?", (shot.json()["frame_id"],)
    ).fetchone()["photo_id"]
    before = get_photo(client.app.state.db, photo_id)
    source_path = client.app.state.settings.data_dir / before["file_path"]
    assert source_path.read_bytes() == original_bytes
    assert before["rendered_path"] is None
    task_id = client.post(f"/api/rolls/{rid}/develop").json()["task_id"]
    assert _wait_task(client, task_id)["status"] == "done"
    assert leak_calls == [12345]
    after = get_photo(client.app.state.db, photo_id)
    assert source_path.read_bytes() == original_bytes
    assert after["file_path"] == before["file_path"]
    assert after["rendered_path"] and after["rendered_path"] != before["file_path"]


def test_light_leak_is_small_and_repeatable():
    image = np.full((32, 40, 3), .45, dtype=np.float32)
    changed = apply_light_leak(image, 12345)
    assert np.array_equal(changed, apply_light_leak(image, 12345))
    assert not np.array_equal(changed, image)
    assert np.array_equal(image, np.full_like(image, .45))
    assert changed.min() >= 0 and changed.max() <= 1
