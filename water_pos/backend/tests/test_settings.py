"""Settings + customer management. Runs after the other test files on the same demo DB."""
from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient

from app.main import app

A = "/api/v1/admin"


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


@pytest.fixture(scope="module")
def h(client):
    return {"owner": login(client, "owner", "owner12345"), "manager": login(client, "manager1", "manager123"),
            "cashier": login(client, "cashier1", "cashier123")}


def test_users(client, h):
    users = client.get(f"{A}/users", headers=h["manager"]).json()
    cashier = next(u for u in users if u["username"] == "cashier1")
    assert client.get(f"{A}/users", headers=h["cashier"]).status_code == 403
    r = client.put(f"{A}/users/{cashier['user_id']}", headers=h["manager"],
                   json={"full_name": "Sara Ahmed", "role": "CASHIER", "branch_ids": [1], "is_active": True})
    assert r.status_code == 200 and r.json()["full_name"] == "Sara Ahmed"
    owner = next(u for u in client.get(f"{A}/users", headers=h["owner"]).json() if u["role"] == "OWNER")
    assert client.put(f"{A}/users/{owner['user_id']}", headers=h["manager"],
                      json={"full_name": "Xavier", "role": "OWNER", "branch_ids": [], "is_active": True}).status_code == 403
    assert client.post(f"{A}/users/{cashier['user_id']}/password", headers=h["manager"],
                       json={"new_password": "temp12345"}).status_code == 204
    c2 = login(client, "cashier1", "temp12345")
    assert client.post("/api/v1/auth/password", headers=c2,
                       json={"old_password": "temp12345", "new_password": "cashier123"}).status_code == 204


def test_branches_prices_materials(client, h):
    assert client.get(f"{A}/branches", headers=h["manager"]).status_code == 200
    assert client.put(f"{A}/branches/2", headers=h["manager"], json={"name": "Xavier"}).status_code == 403
    assert client.put(f"{A}/branches/2", headers=h["owner"],
                      json={"name": "DHA Phase 5", "default_price_list_id": 1}).status_code == 204
    pl = client.post(f"{A}/price-lists", headers=h["owner"], json={"name": "Wholesale"}).json()["price_list_id"]
    assert client.put(f"{A}/prices", headers=h["owner"],
                      json={"price_list_id": pl, "product_id": 2, "unit_price": 120}).status_code == 204
    lists = client.get(f"{A}/price-lists", headers=h["owner"]).json()
    assert next(x for x in lists if x["price_list_id"] == pl)["prices"][0]["unit_price"] == 120
    assert client.delete(f"{A}/price-lists/{pl}/products/2", headers=h["owner"]).status_code == 204
    assert client.put(f"{A}/products/1/materials", headers=h["owner"],
                      json={"items": [{"material_product_id": 3, "qty_per_unit": 1},
                                      {"material_product_id": 4, "qty_per_unit": 1}]}).status_code == 204
    assert len(client.get(f"{A}/materials", headers=h["owner"]).json()) == 2
    assert client.post(f"{A}/categories", headers=h["owner"], json={"name": "Dispensers"}).status_code == 201


def test_customers(client, h):
    rows = client.get("/api/v1/customers", headers=h["cashier"], params={"show": "all"}).json()
    ahmed = next(c for c in rows if c["phone"] == "03001234567")
    body = {"full_name": "Ahmed Khan", "phone": "03001234567", "credit_limit": ahmed["credit_limit"],
            "address_line": "House 12, Block G", "area": "Johar Town", "landmark": "Near mosque"}
    r = client.put(f"/api/v1/customers/{ahmed['customer_id']}", headers=h["cashier"], json=body)
    assert r.status_code == 200, r.text
    assert client.put(f"/api/v1/customers/{ahmed['customer_id']}", headers=h["cashier"],
                      json={**body, "credit_limit": 99999}).status_code == 403
    st = client.get(f"/api/v1/customers/{ahmed['customer_id']}/full-statement", headers=h["cashier"],
                    params={"date_from": (date.today() - timedelta(days=30)).isoformat(),
                            "date_to": date.today().isoformat()}).json()
    assert st["entries"] and st["closing_balance"] == st["customer"]["account_balance"]
