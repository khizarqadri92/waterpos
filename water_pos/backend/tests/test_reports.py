"""Report engine: every report runs, money reports need permission."""
import pytest
from fastapi.testclient import TestClient

from app.main import app

R = "/api/v1/branches/1/reports/run"
CODES = ["daily_sales", "sales_by_product", "sales_by_customer", "sales_register", "sales_by_user", "sales_by_hour",
         "voided_sales", "collections", "collections_by_method", "day_closings", "expenses", "expenses_by_category",
         "profit_loss", "receivables", "deposits_held", "bottles_outstanding", "bottle_movement", "bottle_returns",
         "stock_on_hand", "stock_summary", "stock_movements", "refills", "transfers", "low_stock",
         "deliveries_by_day", "deliveries_by_rider", "rider_settlements", "new_customers"]


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def login(client, u, p):
    r = client.post("/api/v1/auth/login", json={"username": u, "password": p})
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def test_all_reports_run(client):
    h = login(client, "manager1", "manager123")
    for code in CODES:
        r = client.get(f"{R}/{code}", headers=h, params={"date_from": "2026-01-01", "date_to": "2026-12-31"})
        assert r.status_code == 200, (code, r.text)
        assert isinstance(r.json(), list)
    daily = client.get(f"{R}/daily_sales", headers=h, params={"date_from": "2026-10-01", "date_to": "2026-10-07"}).json()
    assert len(daily) == 7
    assert client.get(f"{R}/lookups", headers=h).json()["products"]


def test_filters_and_permissions(client):
    h = login(client, "manager1", "manager123")
    r = client.get(f"{R}/sales_register", headers=h, params={"status": "VOID", "date_from": "2026-01-01", "date_to": "2026-12-31"})
    assert all(x["status"] == "VOID" for x in r.json())
    c = login(client, "cashier1", "cashier123")
    assert client.get(f"{R}/daily_sales", headers=c).status_code == 200
    assert client.get(f"{R}/profit_loss", headers=c).status_code == 403
    assert client.get(f"{R}/nonsense", headers=h).status_code == 404
