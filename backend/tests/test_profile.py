"""Everyone can update their own profile and photo."""
import base64

import pytest
from fastapi.testclient import TestClient

from app.main import app

PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def test_profile_and_photo(client):
    r = client.post("/api/v1/auth/login", json={"username": "rider1", "password": "rider1234"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    me = client.get("/api/v1/auth/profile", headers=h).json()
    assert me["username"] == "rider1" and me["photo_key"] is None

    assert client.put("/api/v1/auth/profile", headers=h, json={"full_name": "R", "email": None}).status_code == 422
    r = client.put("/api/v1/auth/profile", headers=h, json={"full_name": me["full_name"], "phone": "03009998888", "email": "rider@x.pk"})
    assert r.status_code == 200 and r.json()["phone"] == "03009998888"

    url = "data:image/png;base64," + base64.b64encode(PNG).decode()
    key = client.put("/api/v1/auth/profile/photo", headers=h, json={"data_url": url}).json()["photo_key"]
    img = client.get(f"/api/v1/public/avatars/{key}")
    assert img.status_code == 200 and img.content == PNG
    assert client.get("/api/v1/auth/me", headers=h).status_code == 200
    # a fake picture is refused; removing works
    assert client.put("/api/v1/auth/profile/photo", headers=h, json={"data_url": "data:image/jpeg;base64,AAAA"}).status_code == 422
    assert client.put("/api/v1/auth/profile/photo", headers=h, json={"data_url": None}).json()["photo_key"] is None
    assert client.get(f"/api/v1/public/avatars/{key}").status_code == 404
