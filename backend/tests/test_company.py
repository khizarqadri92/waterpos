"""Company profile, logo and branch details."""
import base64

import pytest
from fastapi.testclient import TestClient

from app.main import app

PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def test_company_and_logo(client):
    pub = client.get("/api/v1/public/company").json()          # no sign-in
    assert pub["name"]
    o, m = login(client, "owner", "owner12345"), login(client, "manager1", "manager123")
    assert client.put("/api/v1/company", headers=m, json={"name": "Hacked"}).status_code == 403
    r = client.put("/api/v1/company", headers=o, json={"name": "Pure Drop Water", "ntn": "123-4", "tagline": "Fresh"})
    assert r.status_code == 200 and r.json()["ntn"] == "123-4"

    url = "data:image/png;base64," + base64.b64encode(PNG).decode()
    assert client.put("/api/v1/company/logo", headers=o, json={"data_url": "data:image/png;base64,AAAA"}).status_code == 422
    r = client.put("/api/v1/company/logo", headers=o, json={"data_url": url})
    assert r.status_code == 200 and r.json()["has_logo"]
    img = client.get("/api/v1/public/company/logo")
    assert img.status_code == 200 and img.headers["content-type"] == "image/png" and img.content == PNG
    client.put("/api/v1/company/logo", headers=o, json={"data_url": None})
    assert client.get("/api/v1/public/company/logo").status_code == 404


def test_branch_details(client):
    m, c = login(client, "manager1", "manager123"), login(client, "cashier1", "cashier123")
    body = {"name": "Johar Town", "address": "Block G", "phone": "042-1", "receipt_footer": "Return bottles"}
    r = client.put("/api/v1/branches/1/details", headers=m, json=body)
    assert r.status_code == 200 and r.json()["receipt_footer"] == "Return bottles"
    assert client.put("/api/v1/branches/2/details", headers=m, json=body).status_code == 403
    assert client.put("/api/v1/branches/1/details", headers=c, json=body).status_code == 403


def test_my_branches(client):
    o, c = login(client, "owner", "owner12345"), login(client, "rider1", "rider1234")
    rows = client.get("/api/v1/auth/my-branches", headers=o).json()
    assert {r["code"] for r in rows} >= {"LHR1", "LHR2"} and rows[0]["sales_today"] is not None
    rider = client.get("/api/v1/auth/my-branches", headers=c).json()
    assert len(rider) == 1 and rider[0]["sales_today"] is None


def test_print_layout(client):
    r = client.post("/api/v1/auth/login", json={"username": "owner", "password": "owner12345"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    res = client.put("/api/v1/company/print-layout", headers=h, json={"receipt_print": "SMALL_58", "bill_print": "SMALL_80"})
    assert res.status_code == 200 and res.json()["receipt_print"] == "SMALL_58"
    assert client.get("/api/v1/public/company").json()["bill_print"] == "SMALL_80"
    assert client.put("/api/v1/company/print-layout", headers=h, json={"receipt_print": "HUGE"}).status_code == 422
    client.put("/api/v1/company/print-layout", headers=h, json={"receipt_print": "SMALL_80", "bill_print": "A4"})


def test_rider_stock_mode(client):
    r = client.post("/api/v1/auth/login", json={"username": "owner", "password": "owner12345"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    assert client.put("/api/v1/company/rider-stock", headers=h, json={"mode": "SHOP"}).json()["mode"] == "SHOP"
    assert client.get("/api/v1/public/company").json()["rider_stock"] == "SHOP"
    vs = client.get("/api/v1/branches/1/vehicle-stock", headers=h)
    assert vs.status_code == 200 and "items" in vs.json()
    assert client.put("/api/v1/company/rider-stock", headers=h, json={"mode": "BOTH"}).status_code == 422
    client.put("/api/v1/company/rider-stock", headers=h, json={"mode": "VEHICLE"})


def test_android_app_download(client):
    import base64
    r = client.post("/api/v1/auth/login", json={"username": "owner", "password": "owner12345"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    assert client.put("/api/v1/admin/apps/STAFF", headers=h, json={"data_base64": base64.b64encode(b"not an apk").decode()}).status_code == 422
    fake = b"PK\x03\x04" + b"0" * 2000
    up = client.put("/api/v1/admin/apps/CUSTOMER", headers=h, json={"data_base64": base64.b64encode(fake).decode(), "version": "1.0.0",
                    "package_name": "pk.waterpos.customer", "fingerprints": "AB:CD"})
    assert up.status_code == 200, up.text
    apps = client.get("/api/v1/public/apps").json()
    assert apps[0]["url"] == "/download/my-water.apk" and apps[0]["version"] == "1.0.0"
    got = client.get("/download/my-water.apk")
    assert got.status_code == 200 and got.content == fake and "android" in got.headers["content-type"]
    assert client.get("/download/water-pos.apk").status_code == 404
    client.delete("/api/v1/admin/apps/CUSTOMER", headers=h)


def test_rider_app_download(client):
    import base64
    r = client.post("/api/v1/auth/login", json={"username": "owner", "password": "owner12345"})
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    fake = b"PK\x03\x04" + b"R" * 500
    up = client.put("/api/v1/admin/apps/RIDER", headers=h, json={"data_base64": base64.b64encode(fake).decode(), "version": "1.0.0",
                    "package_name": "pk.waterpos.rider"})
    assert up.status_code == 200, up.text
    assert any(a["kind"] == "RIDER" and a["url"] == "/download/water-pos-rider.apk" for a in client.get("/api/v1/public/apps").json())
    assert client.get("/download/water-pos-rider.apk").content == fake
    client.delete("/api/v1/admin/apps/RIDER", headers=h)
