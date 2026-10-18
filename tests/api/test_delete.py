from tests.api.conftest import make_png


def test_delete_photo_removes_files_and_row(client):
    pid = client.post("/api/photos",
                      files={"file": ("a.png", make_png(), "image/png")}).json()["id"]
    p = client.get(f"/api/photos/{pid}").json()
    assert client.delete(f"/api/photos/{pid}").status_code == 200
    assert client.get(f"/api/photos/{pid}").status_code == 404
    settings = client.app.state.settings
    assert not (settings.data_dir / p["url"]).exists()           # 原图删
    if p["rendered_url"]:
        assert not (settings.data_dir / p["rendered_url"]).exists()  # 成片删


def test_delete_404(client):
    assert client.delete("/api/photos/999").status_code == 404
