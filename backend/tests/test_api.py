"""
End-to-end tests against a FRESH demo database:
    dropdb water_pos; createdb water_pos
    psql -d water_pos -f run_all.sql; psql -d water_pos -f 08_seed_demo.sql
    pytest -v
(Do not run 09_demo_scenarios.sql first - these tests expect the seed state.)
"""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.main import app


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, username, password):
    r = client.post("/api/v1/auth/login", json={"username": username, "password": password})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


@pytest.fixture(scope="module")
def cashier(client):
    return login(client, "cashier1", "cashier123")


@pytest.fixture(scope="module")
def manager(client):
    return login(client, "manager1", "manager123")


@pytest.fixture(scope="module")
def ids(client, cashier):
    products = {p["sku"]: p["product_id"] for p in client.get("/api/v1/products", headers=cashier).json()}
    ahmed = client.get("/api/v1/branches/1/customers/search", params={"q": "0300123"}, headers=cashier).json()[0]
    corp = client.get("/api/v1/branches/1/customers/search", params={"q": "bright"}, headers=cashier).json()[0]
    return {"refill": products["W19"], "bottle": products["BTL19"], "pack": products["P500X12"],
            "ahmed": ahmed["customer_id"], "corp": corp["customer_id"]}


def key():
    return {"Idempotency-Key": str(uuid.uuid4())}


def test_health(client):
    assert client.get("/health").json() == {"status": "ok", "db": True}


def test_bad_login(client):
    r = client.post("/api/v1/auth/login", json={"username": "cashier1", "password": "wrong"})
    assert r.status_code == 401 and r.json()["error"]["code"] == "WP401"


def test_no_token(client):
    assert client.get("/api/v1/products").status_code == 401


def test_other_branch_forbidden(client, cashier):
    r = client.get("/api/v1/branches/2/stock", headers=cashier)
    assert r.status_code == 403


def test_pos_products_customer_pricing(client, cashier, ids):
    std = client.get("/api/v1/branches/1/pos-products", headers=cashier).json()
    corp = client.get("/api/v1/branches/1/pos-products", params={"customer_id": ids["corp"]},
                      headers=cashier).json()
    price = lambda rows: next(p["unit_price"] for p in rows if p["product_id"] == ids["refill"])
    assert float(price(std)) == 150 and float(price(corp)) == 130


def test_walkin_sale_and_replay(client, cashier, ids):
    body = {"lines": [{"product_id": ids["refill"], "qty": 2, "empties_returned": 2},
                      {"product_id": ids["pack"], "qty": 1}],
            "payments": [{"method": "CASH", "amount": 660}]}
    h = {**cashier, **key()}
    r1 = client.post("/api/v1/branches/1/sales", json=body, headers=h)
    assert r1.status_code == 201, r1.text
    assert r1.json()["grand_total"] == 660
    r2 = client.post("/api/v1/branches/1/sales", json=body, headers=h)       # retry, same key
    assert r2.json()["sale_id"] == r1.json()["sale_id"] and r2.json()["replayed"] is True


def test_walkin_underpay(client, cashier, ids):
    body = {"lines": [{"product_id": ids["refill"], "qty": 1, "empties_returned": 1}],
            "payments": [{"method": "CASH", "amount": 100}]}
    r = client.post("/api/v1/branches/1/sales", json=body, headers={**cashier, **key()})
    assert r.status_code == 422 and r.json()["error"]["code"] == "WP422"


def test_missing_idempotency_key(client, cashier, ids):
    body = {"lines": [{"product_id": ids["refill"], "qty": 1, "empties_returned": 1}]}
    r = client.post("/api/v1/branches/1/sales", json=body, headers=cashier)
    assert r.status_code == 422


def test_customer_deposit_sale(client, cashier, ids):
    body = {"customer_id": ids["ahmed"],
            "lines": [{"product_id": ids["refill"], "qty": 3, "empties_returned": 1, "issue_mode": "DEPOSIT"}],
            "payments": [{"method": "CASH", "amount": 1000}]}
    r = client.post("/api/v1/branches/1/sales", json=body, headers={**cashier, **key()})
    assert r.status_code == 201, r.text
    d = r.json()
    assert (d["grand_total"], d["deposit_total"], d["balance_due"], d["bottles_held"]) == (1450, 1000, 450, 2)


def test_credit_limit(client, cashier, ids):
    body = {"customer_id": ids["ahmed"], "lines": [{"product_id": ids["refill"], "qty": 12}]}
    r = client.post("/api/v1/branches/1/sales", json=body, headers={**cashier, **key()})
    assert r.status_code == 402 and r.json()["error"]["code"] == "WP402"


def test_price_override_needs_manager(client, cashier, manager, ids):
    body = {"customer_id": ids["corp"],
            "lines": [{"product_id": ids["refill"], "qty": 1, "empties_returned": 1, "unit_price": 100}]}
    assert client.post("/api/v1/branches/1/sales", json=body, headers={**cashier, **key()}).status_code == 403
    r = client.post("/api/v1/branches/1/sales", json=body, headers={**manager, **key()})
    assert r.status_code == 201 and r.json()["grand_total"] == 100


def test_insufficient_stock(client, cashier, ids):
    body = {"lines": [{"product_id": ids["refill"], "qty": 500, "empties_returned": 500}],
            "payments": [{"method": "CASH", "amount": 75000}]}
    r = client.post("/api/v1/branches/1/sales", json=body, headers={**cashier, **key()})
    assert r.status_code == 409 and "Insufficient stock" in r.json()["error"]["message"]


def test_payment_and_statement(client, cashier, ids):
    r = client.post("/api/v1/branches/1/payments", headers={**cashier, **key()},
                    json={"customer_id": ids["ahmed"], "amount": 450, "method": "JAZZCASH", "reference": "TID-1"})
    assert r.status_code == 201 and r.json()["balance"] == 0
    st = client.get(f"/api/v1/customers/{ids['ahmed']}/statement", headers=cashier).json()
    assert float(st[0]["running_balance"]) == 0


def test_bottle_return(client, cashier, ids):
    r = client.post("/api/v1/branches/1/bottle-returns", headers={**cashier, **key()},
                    json={"customer_id": ids["ahmed"], "container_product_id": ids["bottle"],
                          "qty": 1, "refund_method": "CASH"})
    assert r.status_code == 201 and r.json()["deposit_refunded"] == 500
    c = client.get(f"/api/v1/customers/{ids['ahmed']}", headers=cashier).json()
    assert c["bottles_held"] == 1


def test_void_permissions(client, cashier, manager, ids):
    sale_id = client.get(f"/api/v1/customers/{ids['corp']}/sales", headers=cashier).json()[0]["sale_id"]
    assert client.post(f"/api/v1/sales/{sale_id}/void", json={"reason": "test"},
                       headers=cashier).status_code == 403
    r = client.post(f"/api/v1/sales/{sale_id}/void", json={"reason": "Wrong price"}, headers=manager)
    assert r.status_code == 200 and r.json()["status"] == "VOID"
    r = client.post(f"/api/v1/sales/{sale_id}/void", json={"reason": "again"}, headers=manager)
    assert r.status_code == 409


def test_refill_and_stock(client, cashier, ids):
    before = {s["product_name"]: s for s in client.get("/api/v1/branches/1/stock", headers=cashier).json()}
    r = client.post("/api/v1/branches/1/stock/refills", headers=cashier,
                    json={"container_product_id": ids["bottle"], "qty": 10})
    assert r.status_code == 201
    after = {s["product_name"]: s for s in client.get("/api/v1/branches/1/stock", headers=cashier).json()}
    assert after["19L Bottle"]["filled"] == before["19L Bottle"]["filled"] + 10
    assert after["19L Cap"]["good"] == before["19L Cap"]["good"] - 10


def test_receipt_reprint(client, cashier, ids):
    sale_id = client.get(f"/api/v1/customers/{ids['ahmed']}/sales", headers=cashier).json()[0]["sale_id"]
    r = client.get(f"/api/v1/sales/{sale_id}/receipt", headers=cashier)
    assert r.status_code == 200 and r.json()["invoice_no"].startswith("INV-")
    assert "bottles_owned" in r.json()


def test_cash_up(client, cashier):
    r = client.get("/api/v1/branches/1/reports/cash-up", headers=cashier)
    assert r.status_code == 200, r.text
    d = r.json()
    # walk-in 660 cash + Ahmed 1000 cash; 500 deposit refunded in cash
    assert d["cash_in"] == 1660 and d["cash_out"] == 500 and d["expected_cash_in_drawer"] == 1160
    assert d["by_method"]["JAZZCASH"] == 450


def test_reports(client, cashier, manager):
    assert client.get("/api/v1/branches/1/reports/daily-sales", headers=cashier).status_code == 200
    assert client.get("/api/v1/branches/1/reports/collections", headers=cashier).status_code == 200
    assert client.get("/api/v1/branches/1/reports/receivables", headers=cashier).status_code == 403
    assert client.get("/api/v1/branches/1/reports/receivables", headers=manager).status_code == 200
    assert client.post("/api/v1/admin/refresh-reports", headers=manager).status_code == 204
    assert client.get("/api/v1/branches/1/reports/monthly", headers=manager).status_code == 200


def test_login_lockout(client):
    for _ in range(5):
        assert client.post("/api/v1/auth/login", json={"username": "lockme", "password": "x"}).status_code == 401
    r = client.post("/api/v1/auth/login", json={"username": "lockme", "password": "x"})
    assert r.status_code == 429
