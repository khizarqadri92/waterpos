"""Khata sales, monthly bills, partial / full payment, write-off."""
import uuid
from datetime import date

import pytest
from fastapi.testclient import TestClient

from app.main import app


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def key():
    return {"Idempotency-Key": str(uuid.uuid4())}


def test_monthly_billing_cycle(client):
    c, m = login(client, "cashier1", "cashier123"), login(client, "manager1", "manager123")
    corp = client.get("/api/v1/branches/1/customers/search", params={"q": "bright"}, headers=c).json()[0]
    assert client.put(f"/api/v1/customers/{corp['customer_id']}/billing", headers=m, json={"mode": "MONTHLY"}).status_code == 204

    # two refills on khata (no payment)
    for _ in range(2):
        r = client.post("/api/v1/branches/1/sales", headers={**c, **key()},
                        json={"customer_id": corp["customer_id"], "lines": [{"product_id": 2, "qty": 5, "empties_returned": 5}]})
        assert r.status_code == 201, r.text
    start = date.today().replace(day=1).isoformat()
    assert client.post("/api/v1/branches/1/bills/generate", headers=c,
                       json={"period_from": start, "period_to": date.today().isoformat()}).status_code == 403
    g = client.post("/api/v1/branches/1/bills/generate", headers=m,
                    json={"period_from": start, "period_to": date.today().isoformat(), "scope": "CUSTOMER",
                          "customer_id": corp["customer_id"]}).json()
    assert g["created"] == 1

    bills = client.get("/api/v1/branches/1/bills", headers=c, params={"status": "UNPAID", "q": "bright"}).json()
    bill = bills[0]
    due = bill["remaining"]
    assert due > 0 and bill["status"] == "OPEN"
    detail = client.get(f"/api/v1/bills/{bill['bill_id']}", headers=c).json()
    assert len(detail["snapshot"]["sales"]) >= 2

    # partial, then the rest by another method
    r = client.post(f"/api/v1/bills/{bill['bill_id']}/payments", headers={**c, **key()}, json={"amount": 500, "method": "CASH"})
    assert r.json()["bill_status"] == "PARTIAL"
    r = client.post(f"/api/v1/bills/{bill['bill_id']}/payments", headers={**c, **key()},
                    json={"amount": due - 500, "method": "JAZZCASH", "reference": "TID-77"})
    assert r.json()["bill_status"] == "PAID" and r.json()["bill_remaining"] == 0
    assert client.post(f"/api/v1/bills/{bill['bill_id']}/payments", headers={**c, **key()},
                       json={"amount": 10, "method": "CASH"}).status_code == 409
    assert client.get("/api/v1/branches/1/bills/summary", headers=c).status_code == 200
    assert len(client.get(f"/api/v1/customers/{corp['customer_id']}/bills", headers=c).json()) >= 1


def test_khata_types(client):
    c, m = login(client, "cashier1", "cashier123"), login(client, "manager1", "manager123")
    new = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": "Pay Each Time", "phone": "03222222222"}).json()
    cid = new["customer_id"]
    sale = {"customer_id": cid, "lines": [{"product_id": 2, "qty": 2, "empties_returned": 2}]}
    assert client.post("/api/v1/branches/1/sales", headers={**c, **key()}, json=sale).status_code == 402   # no khata
    assert client.put(f"/api/v1/customers/{cid}/khata", headers=c, json={"mode": "MONTHLY"}).status_code == 403
    r = client.put(f"/api/v1/customers/{cid}/khata", headers=m, json={"mode": "CREDIT", "credit_limit": 200})
    assert r.status_code == 200 and r.json()["billing_mode"] == "CREDIT"
    r = client.post("/api/v1/branches/1/sales", headers={**c, **key()}, json=sale)
    assert r.status_code == 402 and "at least" in r.json()["error"]["message"]          # 300 > limit 200
    client.put(f"/api/v1/customers/{cid}/khata", headers=m, json={"mode": "MONTHLY"})
    assert client.post("/api/v1/branches/1/sales", headers={**c, **key()}, json=sale).status_code == 201
