"""Delivery + rider flow. Runs after test_api.py on the same fresh demo database."""
import uuid
from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient

from app.main import app

B = "/api/v1/branches/1"


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}, r.json()["user"]


@pytest.fixture(scope="module")
def ctx(client):
    cashier, _ = login(client, "cashier1", "cashier123")
    manager, _ = login(client, "manager1", "manager123")
    rider, rider_user = login(client, "rider1", "rider1234")
    products = {p["sku"]: p["product_id"] for p in client.get("/api/v1/products", headers=cashier).json()}
    ahmed = client.get(f"{B}/customers/search", params={"q": "0300123"}, headers=cashier).json()[0]
    corp = client.get(f"{B}/customers/search", params={"q": "bright"}, headers=cashier).json()[0]
    return dict(cashier=cashier, manager=manager, rider=rider, rider_id=rider_user["user_id"],
                refill=products["W19"], bottle=products["BTL19"], ahmed=ahmed["customer_id"], corp=corp["customer_id"])


def key():
    return {"Idempotency-Key": str(uuid.uuid4())}


def test_full_delivery_day(client, ctx):
    c, r, rid = ctx["cashier"], ctx["rider"], ctx["rider_id"]

    # a one-off order and a regular customer
    o = client.post(f"{B}/deliveries", headers=c,
                    json={"customer_id": ctx["ahmed"], "lines": [{"product_id": ctx["refill"], "qty": 2}],
                          "time_slot": "Morning"})
    assert o.status_code == 201, o.text
    s = client.put(f"/api/v1/customers/{ctx['corp']}/recurring", headers=c,
                   json={"product_id": ctx["refill"], "qty": 5, "weekdays": [1, 2, 3, 4, 5, 6, 7]})
    assert s.status_code == 200
    g = client.post(f"{B}/deliveries/generate", headers=c).json()
    assert g["created"] == 1
    assert client.post(f"{B}/deliveries/generate", headers=c).json()["created"] == 0

    orders = client.get(f"{B}/deliveries", headers=c).json()
    ids = [x["order_id"] for x in orders]
    assert len(ids) == 2
    assert client.post(f"{B}/deliveries/assign", headers=c,
                       json={"order_ids": ids, "rider_user_id": rid}).json()["updated"] == 2

    # rider only sees own orders and cannot load the vehicle
    mine = client.get(f"{B}/deliveries", headers=r).json()
    assert len(mine) == 2 and all(x["status"] == "ASSIGNED" for x in mine)
    assert client.post(f"{B}/riders/{rid}/vehicle", headers=r,
                       json={"direction": "LOAD", "items": [{"product_id": ctx["refill"], "qty": 10}]}).status_code == 403

    # cashier loads 10 full bottles
    ld = client.post(f"{B}/riders/{rid}/vehicle", headers=c,
                     json={"direction": "LOAD", "items": [{"product_id": ctx["refill"], "qty": 10}]})
    assert ld.status_code == 200, ld.text

    # deliver Ahmed: 2 out, 2 empties back, cash 300
    ahmed_order = next(x for x in mine if x["customer_id"] == ctx["ahmed"])
    body = {"lines": [{"product_id": ctx["refill"], "qty": 2, "empties_returned": 2}],
            "payments": [{"method": "CASH", "amount": 300}]}
    h = {**r, **key()}
    d1 = client.post(f"/api/v1/deliveries/{ahmed_order['order_id']}/complete", headers=h, json=body)
    assert d1.status_code == 200, d1.text
    assert d1.json()["grand_total"] == 300
    assert client.post(f"/api/v1/deliveries/{ahmed_order['order_id']}/complete", headers=h,
                       json=body).json()["replayed"] is True

    # corporate office closed
    corp_order = next(x for x in mine if x["customer_id"] == ctx["corp"])
    assert client.post(f"/api/v1/deliveries/{corp_order['order_id']}/fail", headers=r,
                       json={"reason": "Office closed"}).json()["status"] == "FAILED"
    tomorrow = (date.today() + timedelta(days=1)).isoformat()
    assert client.post(f"/api/v1/deliveries/{corp_order['order_id']}/reschedule", headers=c,
                       json={"requested_date": tomorrow}).json()["status"] == "PENDING"

    rider_row = client.get(f"{B}/riders", headers=c).json()[0]
    assert rider_row["filled_on_vehicle"] == 8 and rider_row["empty_on_vehicle"] == 2
    assert rider_row["cash_to_hand_in"] == 300

    # unload and settle (rider hands in 300)
    ul = client.post(f"{B}/riders/{rid}/vehicle", headers=c, json={"direction": "UNLOAD", "items": [
        {"product_id": ctx["bottle"], "qty": 8, "state": "FILLED"},
        {"product_id": ctx["bottle"], "qty": 2, "state": "EMPTY"}]})
    assert ul.status_code == 200, ul.text
    st = client.post(f"{B}/riders/{rid}/settle", headers=c, json={"cash_counted": 300})
    assert st.status_code == 200 and st.json()["difference"] == 0 and st.json()["vehicle_stock"] == []
    assert client.post(f"{B}/riders/{rid}/settle", headers=c, json={"cash_counted": 0}).status_code == 409

    cash = client.get(f"{B}/reports/cash-up", headers=c).json()
    assert cash["rider_cash_collected"] == 300 and cash["rider_cash_handed_in"] == 300
    assert client.get(f"{B}/rider-settlements", headers=c).json()[0]["cash_counted"] == 300


def test_rider_cannot_touch_others_orders(client, ctx):
    o = client.post(f"{B}/deliveries", headers=ctx["cashier"],
                    json={"customer_id": ctx["ahmed"], "lines": [{"product_id": ctx["refill"], "qty": 1}]}).json()
    # not assigned to the rider -> invisible to them
    assert client.get(f"/api/v1/deliveries/{o['order_id']}", headers=ctx["rider"]).status_code == 404
    assert client.post(f"/api/v1/deliveries/{o['order_id']}/cancel", headers=ctx["cashier"],
                       json={"reason": "Customer called"}).json()["status"] == "CANCELLED"
