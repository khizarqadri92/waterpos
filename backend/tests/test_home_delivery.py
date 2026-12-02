"""Home delivery: charges added on delivery, counter orders paid now / by the rider / on khata."""
import uuid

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


def test_counter_home_delivery(client):
    o, c, r = login(client, "owner", "owner12345"), login(client, "cashier1", "cashier123"), login(client, "rider1", "rider1234")
    assert client.put("/api/v1/admin/delivery-charges", headers=c, json={"fixed": 50}).status_code == 403
    fee = client.put("/api/v1/admin/delivery-charges", headers=o,
                     json={"fixed": 50, "per_bottle": 20, "free_from": 10, "active": True}).json()
    assert fee["active"] and fee["fixed"]["price"] == 50 and fee["per_bottle"]["price"] == 20

    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    ahmed = client.get("/api/v1/branches/1/customers/search", params={"q": "ahmed"}, headers=c).json()[0]
    body = {"customer_id": ahmed["customer_id"], "plan": "KHATA", "time_slot": "Evening",
            "lines": [{"product_id": refill["product_id"], "qty": 3}]}
    res = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()}, json=body)
    assert res.status_code == 201 and res.json()["payment_plan"] == "KHATA"
    oid = res.json()["order_id"]
    order = client.get(f"/api/v1/deliveries/{oid}", headers=c).json()
    assert order["payment_plan"] == "KHATA" and not any(l["kind"] == "SERVICE" for l in order["lines"])

    # rider delivers 4: charge = 50 + 4 x 20 added by the server
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=c,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 5}]})
    done = client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                       json={"lines": [{"product_id": refill["product_id"], "qty": 4, "empties_returned": 4}], "payments": []})
    assert done.status_code in (200, 201), done.text
    assert done.json()["grand_total"] == float(refill["unit_price"]) * 4 + 50 + 80

    # a pay-each-time customer cannot use khata
    new = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": "Cash Only", "phone": "03119998877"}).json()
    bad = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()},
                      json={**body, "customer_id": new["customer_id"]})
    assert bad.status_code == 402
    client.put("/api/v1/admin/delivery-charges", headers=o, json={"active": False})


def test_settlement_breakdown(client):
    o, c, r = login(client, "owner", "owner12345"), login(client, "cashier1", "cashier123"), login(client, "rider1", "rider1234")
    client.put("/api/v1/admin/delivery-charges", headers=o, json={"fixed": 50, "active": True})
    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    price = float(refill["unit_price"])
    cust = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": "Settle Test", "phone": "03007776655"}).json()
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=c,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 5}]})
    before = client.get(f"/api/v1/branches/1/riders/{rider_id}/settlement-preview", headers=c).json()["totals"]

    def order(plan, payment=None):
        body = {"customer_id": cust["customer_id"], "plan": plan, "lines": [{"product_id": refill["product_id"], "qty": 1}]}
        if payment:
            body["payment"] = payment
        oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()}, json=body).json()["order_id"]
        client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
        return oid

    a = order("PAID", {"method": "CASH", "amount": price + 50})
    b = order("COLLECT")
    for oid, pays in ((a, []), (b, [{"method": "CASH", "amount": price + 50}])):
        res = client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                          json={"lines": [{"product_id": refill["product_id"], "qty": 1, "empties_returned": 1}], "payments": pays})
        assert res.status_code in (200, 201), res.text

    p = client.get(f"/api/v1/branches/1/riders/{rider_id}/settlement-preview", headers=c).json()
    t = p["totals"]
    assert t["paid_at_counter"] - before["paid_at_counter"] == price + 50
    assert t["rider_cash"] - before["rider_cash"] == price + 50
    assert t["cash_to_hand_in"] - before["cash_to_hand_in"] == price + 50     # counter money is not the rider's
    done = client.post(f"/api/v1/branches/1/riders/{rider_id}/settle", headers=c, json={"cash_counted": t["cash_to_hand_in"]}).json()
    again = client.get(f"/api/v1/rider-settlements/{done['settlement_id']}", headers=c).json()
    assert again["breakdown"]["totals"]["orders"] >= 2
    client.put("/api/v1/admin/delivery-charges", headers=o, json={"active": False})


def test_settle_by_part(client):
    o, c, r = login(client, "owner", "owner12345"), login(client, "cashier1", "cashier123"), login(client, "rider1", "rider1234")
    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    ahmed = client.get("/api/v1/branches/1/customers/search", params={"q": "ahmed"}, headers=c).json()[0]
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=c,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 2}]})
    oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()},
                      json={"customer_id": ahmed["customer_id"], "plan": "KHATA",
                            "lines": [{"product_id": refill["product_id"], "qty": 1}]}).json()["order_id"]
    client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
    client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                json={"lines": [{"product_id": refill["product_id"], "qty": 1, "empties_returned": 1}], "payments": []})
    p = client.get(f"/api/v1/branches/1/riders/{rider_id}/settlement-preview", headers=c).json()
    item = next(i for i in p["khata_items"] if i["order_id"] == oid)
    res = client.post(f"/api/v1/branches/1/riders/{rider_id}/settle-part", headers=c, json={"part": "KHATA", "ids": [oid]})
    assert res.status_code == 200 and res.json()["amount"] == item["amount"]
    p2 = client.get(f"/api/v1/branches/1/riders/{rider_id}/settlement-preview", headers=c).json()
    assert not any(i["order_id"] == oid for i in p2["khata_items"])
    assert not any(d["order_id"] == oid for d in p2["deliveries"])        # fully settled: nothing else was open
    assert client.post(f"/api/v1/branches/1/riders/{rider_id}/settle-part", headers=c, json={"part": "KHATA", "ids": [oid]}).status_code == 409


def test_bought_bottle_rule(client):
    o = login(client, "owner", "owner12345")
    r = client.put("/api/v1/admin/delivery-charges", headers=o,
                   json={"fixed": 50, "per_bottle": 20, "active": True, "new_bottle": "FREE_ORDER"})
    assert r.status_code == 200 and r.json()["new_bottle"] == "FREE_ORDER"
    assert client.put("/api/v1/admin/delivery-charges", headers=o, json={"fixed": 50, "new_bottle": "MAYBE"}).status_code == 422
    client.put("/api/v1/admin/delivery-charges", headers=o, json={"active": False})


def test_settle_ticked_customers(client):
    o, c, r = login(client, "owner", "owner12345"), login(client, "cashier1", "cashier123"), login(client, "rider1", "rider1234")
    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    price = float(refill["unit_price"])
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=c,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 2}]})
    ids = []
    for name in ("Tick One", "Tick Two"):
        cust = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": name, "phone": "0300" + str(abs(hash(name)))[:7]}).json()
        oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()},
                          json={"customer_id": cust["customer_id"], "plan": "COLLECT",
                                "lines": [{"product_id": refill["product_id"], "qty": 1}]}).json()["order_id"]
        client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
        client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                    json={"lines": [{"product_id": refill["product_id"], "qty": 1, "empties_returned": 1}],
                          "payments": [{"method": "CASH", "amount": price}]})
        ids.append(oid)
    p = client.get(f"/api/v1/branches/1/riders/{rider_id}/settlement-preview", headers=c).json()
    row = next(d for d in p["deliveries"] if d["order_id"] == ids[0])
    assert row["phone"] and row["cash_open"] == price
    res = client.post(f"/api/v1/branches/1/riders/{rider_id}/settle-orders", headers=c,
                      json={"order_ids": [ids[0]], "cash_counted": price}).json()
    assert res["customers"] == 1 and res["cash_expected"] == price and res["difference"] == 0
    left = [d["order_id"] for d in client.get(f"/api/v1/branches/1/riders/{rider_id}/settlement-preview", headers=c).json()["deliveries"]]
    assert ids[0] not in left and ids[1] in left


def test_collect_refill_deliver(client):
    o, c, r = login(client, "owner", "owner12345"), login(client, "cashier1", "cashier123"), login(client, "rider1", "rider1234")
    client.put("/api/v1/admin/delivery-charges", headers=o, json={"active": False})
    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    cust = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": "Collect First", "phone": "03001239876"}).json()
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()},
                      json={"customer_id": cust["customer_id"], "plan": "COLLECT", "pickup_first": True,
                            "lines": [{"product_id": refill["product_id"], "qty": 2}]}).json()["order_id"]
    assert client.get(f"/api/v1/deliveries/{oid}", headers=c).json()["pickup_first"] is True
    client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
    res = client.post(f"/api/v1/deliveries/{oid}/pickup", headers=r, json={"qty": 2})
    assert res.status_code == 200, res.text
    order = client.get(f"/api/v1/deliveries/{oid}", headers=c).json()
    assert order["status"] == "PENDING" and order["empties_picked"] == 2
    assert client.post(f"/api/v1/deliveries/{oid}/pickup", headers=r, json={"qty": 2}).status_code == 409

    client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=c,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 2}]})
    done = client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                       json={"lines": [{"product_id": refill["product_id"], "qty": 2}], "payments": [{"method": "CASH", "amount": float(refill["unit_price"]) * 2}]})
    assert done.status_code in (200, 201), done.text
    after = client.get(f"/api/v1/customers/{cust['customer_id']}", headers=c).json()
    assert after["bottles_held"] == 0 and float(after["deposit_held"]) == 0      # an exchange: nothing owed for bottles


def test_empties_given_at_counter(client):
    c, r = login(client, "cashier1", "cashier123"), login(client, "rider1", "rider1234")
    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    cust = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": "Brought Empties", "phone": "03004561230"}).json()
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()},
                      json={"customer_id": cust["customer_id"], "plan": "COLLECT", "empties_now": 1,
                            "lines": [{"product_id": refill["product_id"], "qty": 1, "expected_empties": 1}]}).json()["order_id"]
    order = client.get(f"/api/v1/deliveries/{oid}", headers=c).json()
    assert order["status"] == "PENDING" and order["empties_picked"] == 1
    client.post("/api/v1/branches/1/deliveries/assign", headers=c, json={"order_ids": [oid], "rider_user_id": rider_id})
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=c,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 1}]})
    done = client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                       json={"lines": [{"product_id": refill["product_id"], "qty": 1, "empties_returned": 0}],
                             "payments": [{"method": "CASH", "amount": float(refill["unit_price"])}]})
    assert done.status_code in (200, 201), done.text
    assert done.json()["grand_total"] == float(refill["unit_price"])          # no deposit: the empty was given at the counter


def test_several_addresses(client):
    c = login(client, "cashier1", "cashier123")
    cust = client.post("/api/v1/branches/1/customers", headers=c, json={"full_name": "Two Places", "phone": "03007770001",
                                                                       "address_line": "House 1", "area": "Johar Town"}).json()
    cid = cust["customer_id"]
    res = client.post(f"/api/v1/customers/{cid}/addresses", headers=c, json={"label": "Office", "address_line": "Plot 9", "area": "Gulberg"})
    assert res.status_code == 201, res.text
    office = res.json()["saved_address_id"]
    lst = client.get(f"/api/v1/customers/{cid}/addresses", headers=c).json()
    assert [a["label"] for a in lst] == ["Home", "Office"] and lst[0]["is_default"]
    oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**c, **key()},
                      json={"customer_id": cid, "plan": "COLLECT", "address_id": office,
                            "lines": [{"product_id": 2, "qty": 1}]}).json()["order_id"]
    assert client.get(f"/api/v1/deliveries/{oid}", headers=c).json()["address_line"] == "Plot 9"
    m = login(client, "manager1", "manager123")
    lst = client.post(f"/api/v1/addresses/{office}/default", headers=m).json()
    assert next(a for a in lst if a["label"] == "Office")["is_default"]


def test_rider_history(client):
    r, c = login(client, "rider1", "rider1234"), login(client, "cashier1", "cashier123")
    mine = client.get("/api/v1/branches/1/riders/history", headers=r)
    assert mine.status_code == 200, mine.text
    body = mine.json()
    assert {"days", "deliveries", "pending", "totals"} <= set(body)
    rider_id = client.get("/api/v1/branches/1/riders", headers=c).json()[0]["rider_user_id"]
    assert client.get("/api/v1/branches/1/riders/history", headers=r, params={"rider_user_id": rider_id + 100}).status_code == 403


def test_rider_collects_pending_bottles(client):
    o, r = login(client, "owner", "owner12345"), login(client, "rider1", "rider1234")
    pos = client.get("/api/v1/branches/1/pos-products", headers=o).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    cust = client.post("/api/v1/branches/1/customers", headers=o, json={"full_name": "Has Our Bottles", "phone": "03007773331"}).json()
    sale = client.post("/api/v1/branches/1/sales", headers={**o, **key()},
                       json={"customer_id": cust["customer_id"], "lines": [{"product_id": refill["product_id"], "qty": 2,
                             "empties_returned": 0, "issue_mode": "LOAN"}], "payments": [{"method": "CASH", "amount": float(refill["unit_price"]) * 2}]})
    assert sale.status_code in (200, 201), sale.text
    res = client.post(f"/api/v1/branches/1/customers/{cust['customer_id']}/collect-bottles", headers={**r, **key()}, json={"qty": 2})
    assert res.status_code == 200, res.text
    assert res.json()["bottles_still_held"] == 0
    assert client.post(f"/api/v1/branches/1/customers/{cust['customer_id']}/collect-bottles", headers=r, json={"qty": 1}).status_code == 409


def test_notifications_for_managers(client):
    m, r = login(client, "manager1", "manager123"), login(client, "rider1", "rider1234")
    first = client.get("/api/v1/branches/1/notifications", headers=m)
    assert first.status_code == 200 and "unread" in first.json()
    assert client.get("/api/v1/branches/1/notifications", headers=r).status_code == 403
    assert client.post("/api/v1/branches/1/notifications/read", headers=m, json={}).status_code == 204
    assert client.get("/api/v1/branches/1/notifications", headers=m).json()["unread"] == 0


def test_notification_detail(client):
    o, m, r = login(client, "owner", "owner12345"), login(client, "manager1", "manager123"), login(client, "rider1", "rider1234")
    pos = client.get("/api/v1/branches/1/pos-products", headers=o).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    cust = client.post("/api/v1/branches/1/customers", headers=o, json={"full_name": "Detail Check", "phone": "03007773399"}).json()
    rider_id = client.get("/api/v1/branches/1/riders", headers=o).json()[0]["rider_user_id"]
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=o,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 1}]})
    oid = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**o, **key()},
                      json={"customer_id": cust["customer_id"], "plan": "COLLECT", "lines": [{"product_id": refill["product_id"], "qty": 1}]}).json()["order_id"]
    client.post("/api/v1/branches/1/deliveries/assign", headers=o, json={"order_ids": [oid], "rider_user_id": rider_id})
    client.post(f"/api/v1/deliveries/{oid}/complete", headers={**r, **key()},
                json={"lines": [{"product_id": refill["product_id"], "qty": 1, "empties_returned": 1}], "payments": [{"method": "CASH", "amount": 9999}]})
    items = client.get("/api/v1/branches/1/notifications", headers=m).json()["items"]
    n = next(i for i in items if i["order_id"] == oid)
    d = client.get(f"/api/v1/notifications/{n['id']}", headers=m).json()
    assert d["order"]["assigned_at"] and d["order"]["delivered_at"] and d["sale"]["payments"]
    assert client.get(f"/api/v1/notifications/{n['id']}", headers=r).status_code == 403


def test_rider_bell_and_messages(client):
    m, r = login(client, "manager1", "manager123"), login(client, "rider1", "rider1234")
    rider_id = client.get("/api/v1/branches/1/riders", headers=m).json()[0]["rider_user_id"]
    client.post("/api/v1/branches/1/my-notifications/read", headers=r)
    res = client.post(f"/api/v1/branches/1/riders/{rider_id}/message", headers=m, json={"text": "Come back by 6 pm"})
    assert res.status_code == 201, res.text
    mine = client.get("/api/v1/branches/1/my-notifications", headers=r).json()
    assert mine["unread"] == 1 and mine["items"][0]["kind"] == "MESSAGE"
    assert client.post(f"/api/v1/branches/1/riders/{rider_id}/message", headers=r, json={"text": "hi"}).status_code == 403
    assert all(i["kind"] != "MESSAGE" for i in client.get("/api/v1/branches/1/notifications", headers=m).json()["items"])


def test_vehicle_stock_for_counter(client):
    c, o, r = login(client, "cashier1", "cashier123"), login(client, "owner", "owner12345"), login(client, "rider1", "rider1234")
    pos = client.get("/api/v1/branches/1/pos-products", headers=c).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    rider_id = client.get("/api/v1/branches/1/riders", headers=o).json()[0]["rider_user_id"]
    before = client.get("/api/v1/branches/1/vehicle-stock", headers=c).json()
    client.post(f"/api/v1/branches/1/riders/{rider_id}/vehicle", headers=o,
                json={"direction": "LOAD", "items": [{"product_id": refill["product_id"], "qty": 2}]})
    after = client.get("/api/v1/branches/1/vehicle-stock", headers=c).json()
    filled = lambda d: sum(i["qty"] for i in d["items"] if i["state"] == "FILLED")
    assert filled(after) - filled(before) == 2
    assert any(x["rider_user_id"] == rider_id for x in after["riders"])


def test_customer_app_flow(client):
    o = login(client, "owner", "owner12345")
    cust = client.post("/api/v1/branches/1/customers", headers=o, json={"full_name": "App Customer", "phone": "0300-555-1212",
                                                                       "address_line": "House 7", "area": "Johar Town"}).json()
    access = client.post(f"/api/v1/customers/{cust['customer_id']}/app-access", headers=o).json()
    assert len(access["pin"]) == 6
    bad = client.post("/api/v1/customer/login", json={"phone": "03005551212", "pin": "999999" if access["pin"] != "999999" else "111111"})
    assert bad.status_code == 401
    ok = client.post("/api/v1/customer/login", json={"phone": "03005551212", "pin": access["pin"]})
    assert ok.status_code == 200, ok.text
    c = {"Authorization": f"Bearer {ok.json()['access_token']}"}
    assert client.get("/api/v1/branches/1/customer-requests", headers=c).status_code == 401   # not a staff session
    home = client.get("/api/v1/customer/home", headers=c).json()
    refill = next(p for p in home["products"] if p["kind"] == "WATER_RETURNABLE")
    rq = client.post("/api/v1/customer/requests", headers=c, json={"kind": "REFILL", "lines": [{"product_id": refill["product_id"], "qty": 2}],
                                                                 "time_slot": "Evening"})
    assert rq.status_code == 201, rq.text
    staff = client.get("/api/v1/branches/1/customer-requests", headers=o).json()
    mine = next(r for r in staff if r["request_id"] == rq.json()["request_id"])
    acc = client.post(f"/api/v1/customer-requests/{mine['request_id']}/accept", headers=o, json={})
    assert acc.status_code == 200 and acc.json()["order_id"]
    home = client.get("/api/v1/customer/home", headers=c).json()
    assert home["requests"][0]["status"] == "ACCEPTED" and home["requests"][0]["order_status"] == "PENDING"
    assert home["orders"][0]["source"] == "APP"
    assert all(r["request_id"] != mine["request_id"] for r in client.get("/api/v1/branches/1/customer-requests", headers=o).json())
    phone = client.post("/api/v1/branches/1/delivery-orders/counter", headers={**o, **key()},
                        json={"customer_id": cust["customer_id"], "plan": "COLLECT", "lines": [{"product_id": refill["product_id"], "qty": 1}]})
    assert phone.status_code in (200, 201)
    orders = client.get("/api/v1/customer/home", headers=c).json()["orders"]
    assert {x["source"] for x in orders} == {"APP", "SHOP"}
    client.delete(f"/api/v1/customers/{cust['customer_id']}/app-access", headers=o)
    assert client.get("/api/v1/customer/home", headers=c).status_code == 401


def test_customer_pays_bill_in_app(client):
    o = login(client, "owner", "owner12345")
    cust = client.post("/api/v1/branches/1/customers", headers=o, json={"full_name": "Bill Payer", "phone": "0300-777-8899"}).json()
    client.put(f"/api/v1/customers/{cust['customer_id']}/khata", headers=o, json={"mode": "MONTHLY"})
    pos = client.get("/api/v1/branches/1/pos-products", headers=o).json()
    refill = next(p for p in pos if p["kind"] == "WATER_RETURNABLE")
    client.post("/api/v1/branches/1/sales", headers={**o, **key()}, json={"customer_id": cust["customer_id"],
                "lines": [{"product_id": refill["product_id"], "qty": 2, "empties_returned": 2}], "payments": []})
    import datetime
    today = datetime.date.today()
    client.post("/api/v1/branches/1/bills/generate", headers=o, json={"period_from": today.replace(day=1).isoformat(),
                "period_to": today.isoformat(), "scope": "CUSTOMER", "customer_id": cust["customer_id"], "due_days": 10})
    pin = client.post(f"/api/v1/customers/{cust['customer_id']}/app-access", headers=o).json()["pin"]
    c = {"Authorization": "Bearer " + client.post("/api/v1/customer/login", json={"phone": "03007778899", "pin": pin}).json()["access_token"]}
    bill = client.get("/api/v1/customer/home", headers=c).json()["bills"][0]
    assert client.get(f"/api/v1/customer/bills/{bill['bill_id']}", headers=c).status_code == 200
    claim = client.post("/api/v1/customer/payments", headers=c, json={"bill_id": bill["bill_id"], "method": "JAZZCASH",
                        "amount": float(bill["remaining"]), "reference": "TID778899"})
    assert claim.status_code == 201, claim.text
    pending = client.get("/api/v1/branches/1/payment-claims", headers=o).json()
    mine = next(p for p in pending if p["customer_id"] == cust["customer_id"])
    done = client.post(f"/api/v1/payment-claims/{mine['claim_id']}/confirm", headers=o, json={})
    assert done.status_code == 200, done.text
    after = client.get("/api/v1/customer/home", headers=c).json()["bills"][0]
    assert after["status"] == "PAID" and float(after["remaining"]) == 0
