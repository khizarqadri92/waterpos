"""Water products setup. Runs on the shared demo DB after the other tests."""
import uuid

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


def test_bottle_sizes(client, h):
    assert client.get(f"{A}/water-products", headers=h["manager"]).status_code == 403   # manager profile: no products.manage
    data = client.get(f"{A}/water-products", headers=h["owner"]).json()
    size19 = next(b for b in data["bottle_sizes"] if b["size_label"] == "19L")
    assert size19["refill_price"] == 150 and size19["new_bottle_product_id"] is None

    body = {"container_product_id": size19["container_product_id"], "size_label": "19L", "refill_price": 150,
            "deposit": 500, "empty_bottle_price": 800, "new_bottle_price": 950, "min_stock": 30, "is_active": True}
    assert client.put(f"{A}/bottle-sizes", headers=h["manager"], json=body).status_code == 403
    r = client.put(f"{A}/bottle-sizes", headers=h["owner"], json=body)
    assert r.status_code == 200 and r.json()["new_bottle_product_id"]

    r = client.put(f"{A}/bottle-sizes", headers=h["owner"],
                   json={"size_label": "6L", "refill_price": 60, "deposit": 150, "empty_bottle_price": 250, "min_stock": 10})
    assert r.status_code == 200
    dup = client.put(f"{A}/bottle-sizes", headers=h["owner"], json={"size_label": "6l", "refill_price": 60})
    assert dup.status_code == 409


def test_new_bottle_sale_and_low_stock(client, h):
    pos = client.get("/api/v1/branches/1/pos-products", headers=h["cashier"]).json()
    nb = next(p for p in pos if p["kind"] == "WATER_NEW_BOTTLE")
    assert nb["unit_price"] == 950 and nb["min_stock"] == 30
    r = client.post("/api/v1/branches/1/sales", headers={**h["cashier"], "Idempotency-Key": str(uuid.uuid4())},
                    json={"lines": [{"product_id": nb["product_id"], "qty": 1}], "payments": [{"method": "CASH", "amount": 950}]})
    assert r.status_code == 201, r.text
    low = client.get("/api/v1/branches/1/stock/low", headers=h["cashier"]).json()
    assert any(x["product_name"] == "6L Empty Bottle" for x in low)


def test_other_products(client, h):
    r = client.put(f"{A}/simple-products", headers=h["owner"],
                   json={"name": "1.5L Bottle", "category": "Large bottled water", "price": 80, "unit": "pcs", "min_stock": 24})
    assert r.status_code == 200
    pid = r.json()["product_id"]
    r = client.put(f"{A}/simple-products", headers=h["owner"],
                   json={"product_id": pid, "name": "1.5L Bottle", "category": "Large bottled water", "price": 85,
                         "unit": "pcs", "min_stock": 24, "is_active": False})
    assert r.status_code == 200
    prods = client.get(f"{A}/water-products", headers=h["owner"]).json()["products"]
    p = next(x for x in prods if x["product_id"] == pid)
    assert p["base_price"] == 85 and p["is_active"] is False and p["category_name"] == "Large bottled water"
