"""Permission-based access: profiles, per-user changes, super admin only."""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.security import forget_access

A = "/api/v1/admin/access"


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}, r.json()["user"]


def test_login_returns_permissions(client):
    _, owner = login(client, "owner", "owner12345")
    assert owner["is_superadmin"] and "sales.void" in owner["permissions"]
    _, cashier = login(client, "cashier1", "cashier123")
    assert cashier["profile_name"] == "Cashier" and "sales.void" not in cashier["permissions"]


def test_only_superadmin_manages_access(client):
    mgr, _ = login(client, "manager1", "manager123")
    assert client.get(A, headers=mgr).status_code == 403
    own, _ = login(client, "owner", "owner12345")
    data = client.get(A, headers=own).json()
    assert len(data["permissions"]) > 30 and {p["name"] for p in data["profiles"]} >= {"Manager", "Cashier", "Rider"}


def test_grant_and_remove(client):
    own, _ = login(client, "owner", "owner12345")
    cash, cuser = login(client, "cashier1", "cashier123")
    data = client.get(A, headers=own).json()
    cashier_profile = next(p for p in data["profiles"] if p["name"] == "Cashier")["profile_id"]

    # remove "see sales", add "void sales": takes effect without signing in again
    r = client.put(f"{A}/users/{cuser['user_id']}", headers=own,
                   json={"profile_id": cashier_profile, "extra": ["sales.void"], "removed": ["sales.view"]})
    assert r.status_code == 200 and "sales.void" in r.json()["effective"]
    forget_access()
    me = client.get("/api/v1/auth/me", headers=cash).json()
    assert "sales.void" in me["permissions"] and "sales.view" not in me["permissions"]
    assert client.get("/api/v1/branches/1/sales", headers=cash).status_code == 403

    # new profile without the counter -> sales refused by the database too
    r = client.put(f"{A}/profiles", headers=own,
                   json={"name": "Accountant", "permissions": ["reports.view", "reports.money", "expenses.view"]})
    acc_id = r.json()["profile_id"]
    client.put(f"{A}/users/{cuser['user_id']}", headers=own, json={"profile_id": acc_id})
    forget_access()
    r = client.post("/api/v1/branches/1/sales", headers={**cash, "Idempotency-Key": str(uuid.uuid4())},
                    json={"lines": [{"product_id": 2, "qty": 1, "empties_returned": 1}],
                          "payments": [{"method": "CASH", "amount": 150}]})
    assert r.status_code == 403
    assert client.get("/api/v1/branches/1/reports/receivables", headers=cash).status_code == 200

    # profile in use cannot be deleted; put the cashier back
    assert client.delete(f"{A}/profiles/{acc_id}", headers=own).status_code == 409
    client.put(f"{A}/users/{cuser['user_id']}", headers=own, json={"profile_id": cashier_profile})
    assert client.delete(f"{A}/profiles/{acc_id}", headers=own).status_code == 204
    forget_access()
