from app.film_engine.color import identity_cube_text


def _upload(client, name="我的卷", mode="direct", content=None):
    return client.post(
        "/api/films/custom",
        files={"file": ("mine.cube", content or identity_cube_text(17),
                        "application/octet-stream")},
        data={"name": name, "mode": mode, "grain": "true", "halation": "false"},
    )


def test_upload_custom_film_appears_in_list(client):
    resp = _upload(client)
    assert resp.status_code == 201, resp.text
    body = resp.json()
    assert body["kind"] == "custom" and body["name"] == "我的卷"
    # 计划 A 交付的 GET /api/films 返回裸列表（plan 此处的 ["films"] 取键为笔误，已更正）
    ids = [f["id"] for f in client.get("/api/films").json()]
    assert body["id"] in ids  # 立即出现在滤镜/选卷列表


def test_optimized_writes_protect_curve(client):
    body = _upload(client, mode="optimized").json()
    assert body["curve"] == [[0.0, 0.03], [0.5, 0.5], [1.0, 0.97]]


def test_direct_keeps_identity_curve(client):
    body = _upload(client, mode="direct").json()
    assert body["curve"] == [[0.0, 0.0], [1.0, 1.0]]


def test_bad_cube_400(client):
    resp = _upload(client, content=b"not a cube")
    assert resp.status_code == 400
    assert "无法解析" in resp.json()["detail"]


def test_1d_cube_rejected_400(client):
    """严格校验：1D LUT 拒绝，并提示中文原因。"""
    content = b"LUT_1D_SIZE 256\n" + b"0.0 0.0 0.0\n" * 256
    resp = _upload(client, content=content)
    assert resp.status_code == 400


def test_bad_mode_400(client):
    assert _upload(client, mode="weird").status_code == 400
