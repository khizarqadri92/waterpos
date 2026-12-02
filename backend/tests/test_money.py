"""Transfers, expenses, day closing. Runs last on the shared demo DB."""
from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient

from app.main import app

B1 = "/api/v1/branches/1"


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


def filled(client, hdr, branch):
    rows = client.get(f"/api/v1/branches/{branch}/stock", headers=hdr).json()
    return next((r["filled"] for r in rows if r["product_name"] == "19L Bottle"), 0)


def test_transfer(client, h):
    before1, before2 = filled(client, h["owner"], 1), filled(client, h["owner"], 2)
    assert client.post(f"{B1}/transfers", headers=h["cashier"],
                       json={"to_branch_id": 2, "items": [{"product_id": 2, "qty": 5}]}).status_code == 403
    t = client.post(f"{B1}/transfers", headers=h["manager"],
                    json={"to_branch_id": 2, "items": [{"product_id": 2, "qty": 5}], "notes": "test"})
    assert t.status_code == 201, t.text
    tid = t.json()["transfer_id"]
    assert filled(client, h["owner"], 1) == before1 - 5
    rows = client.get("/api/v1/branches/2/transfers", headers=h["owner"]).json()
    assert rows[0]["direction"] == "in" and rows[0]["status"] == "DISPATCHED"
    r = client.post(f"/api/v1/transfers/{tid}/receive", headers=h["owner"],
                    json={"items": [{"product_id": 1, "state": "FILLED", "received_qty": 4}]})
    assert r.status_code == 200 and r.json()["short"] == 1
    assert filled(client, h["owner"], 2) == before2 + 4


def test_expenses_and_closing(client, h):
    cats = client.get("/api/v1/expense-categories", headers=h["cashier"]).json()
    fuel = next(c for c in cats if c["name"] == "Fuel")["category_id"]
    e = client.post(f"{B1}/expenses", headers=h["cashier"], json={"category_id": fuel, "amount": 700, "description": "Van"})
    assert e.status_code == 201
    yesterday = (date.today() - timedelta(days=1)).isoformat()
    assert client.post(f"{B1}/expenses", headers=h["cashier"],
                       json={"category_id": fuel, "amount": 1, "business_date": yesterday}).status_code == 403
    assert len(client.get(f"{B1}/expenses", headers=h["cashier"]).json()) >= 1

    stock = client.post(f"{B1}/stock/receipts", headers=h["manager"],
                        json={"items": [{"product_id": 3, "qty": 100}], "reference": "Bill 9", "amount_paid": 500})
    assert stock.status_code == 201 and stock.json()["expense_no"].startswith("EXP-")

    s = client.get(f"{B1}/day-summary", headers=h["cashier"]).json()
    assert s["expenses_from_drawer"] >= 1200
    c = client.post(f"{B1}/day-closing", headers=h["cashier"],
                    json={"cash_counted": s["expected_cash"] if s["expected_cash"] > 0 else 0, "cash_left": 0})
    assert c.status_code == 200, c.text
    assert client.post(f"{B1}/day-closing", headers=h["cashier"], json={"cash_counted": 0}).status_code == 403
    assert client.post(f"{B1}/day-closing", headers=h["manager"], json={"cash_counted": 0}).status_code == 200
    p = client.get(f"{B1}/profit", headers=h["manager"],
                   params={"date_from": date.today().isoformat(), "date_to": date.today().isoformat()}).json()
    assert p and p[0]["expenses"] >= 1200
    assert client.get(f"{B1}/profit", headers=h["cashier"],
                      params={"date_from": date.today().isoformat(), "date_to": date.today().isoformat()}).status_code == 403
