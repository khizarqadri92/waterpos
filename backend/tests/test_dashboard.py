"""Dashboard data and who may see what."""
import pytest
from fastapi.testclient import TestClient

from app.main import app


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def test_manager_sees_everything(client):
    h = login(client, "manager1", "manager123")
    d = client.get("/api/v1/branches/1/dashboard", params={"days": 7}, headers=h).json()
    assert d["full_access"] is True and len(d["daily"]) == 7 and len(d["hourly"]) == 24
    assert d["kpi"]["expenses_today"] is not None and d["top_customers"] is not None
    assert client.get("/api/v1/dashboard/branches", headers=h).status_code == 200


def test_cashier_limited(client):
    h = login(client, "cashier1", "cashier123")
    d = client.get("/api/v1/branches/1/dashboard", headers=h).json()
    assert d["full_access"] is False
    assert d["kpi"]["profit_today"] is None and d["kpi"]["money_owed"] is None and d["top_customers"] is None
    assert client.get("/api/v1/dashboard/branches", headers=h).status_code == 403
    assert client.get("/api/v1/branches/2/dashboard", headers=h).status_code == 403


def test_rider(client):
    h = login(client, "rider1", "rider1234")
    assert client.get("/api/v1/branches/1/dashboard", headers=h).status_code == 403
    d = client.get("/api/v1/me/dashboard", headers=h).json()
    assert len(d["daily"]) == 7
