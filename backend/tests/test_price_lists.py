"""Price lists: attach customers, see who uses a list, rename and delete."""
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
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def test_price_list_lifecycle(client):
    o, c = login(client, "owner", "owner12345"), login(client, "cashier1", "cashier123")
    lid = client.post(f"{A}/price-lists", headers=o, json={"name": "Wholesale"}).json()["price_list_id"]
    other = client.post(f"{A}/price-lists", headers=o, json={"name": "Schools"}).json()["price_list_id"]
    ahmed = client.get("/api/v1/branches/1/customers/search", params={"q": "ahmed"}, headers=c).json()[0]

    assert client.post(f"{A}/price-lists/customers", headers=c, json={"price_list_id": lid, "customer_ids": [ahmed["customer_id"]]}).status_code == 403
    r = client.post(f"{A}/price-lists/customers", headers=o, json={"price_list_id": lid, "customer_ids": [ahmed["customer_id"]]})
    assert r.json()["changed"] == 1
    used = client.get(f"{A}/price-lists/{lid}/customers", headers=o).json()
    assert [x["full_name"] for x in used] == ["Ahmed Khan"]

    assert client.put(f"{A}/price-lists/{lid}", headers=o, json={"name": "Schools"}).status_code == 409
    assert client.put(f"{A}/price-lists/{lid}", headers=o, json={"name": "Wholesale 2026"}).status_code == 204

    # delete: customers move to the other list
    res = client.delete(f"{A}/price-lists/{lid}", headers=o, params={"move_to": other}).json()
    assert res["customers_moved"] == 1
    assert [x["full_name"] for x in client.get(f"{A}/price-lists/{other}/customers", headers=o).json()] == ["Ahmed Khan"]
    # and back to normal prices
    client.delete(f"{A}/price-lists/{other}", headers=o)
    cust = client.get(f"/api/v1/customers/{ahmed['customer_id']}", headers=c).json()
    assert cust["price_list_id"] is None
