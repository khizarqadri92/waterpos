from datetime import date

from fastapi import APIRouter, Depends, Query

from .. import db
from ..security import CurrentUser, branch_perm, branch_user, require_perm

router = APIRouter(prefix="/branches/{branch_id}/reports", tags=["reports"])

Money = Depends(require_perm("reports.money"))


def _range(date_from: date | None, date_to: date | None) -> tuple[date, date]:
    today = date.today()
    return date_from or today, date_to or date_from or today


@router.get("/daily-sales")
async def daily_sales(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                      _: CurrentUser = Depends(branch_perm("reports.view"))):
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_daily_sales WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY business_date, channel",
                         branch_id, d1, d2)


@router.get("/collections")
async def collections(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                      _: CurrentUser = Depends(branch_perm("reports.view", "day.close"))):
    """Cash-up: money received per method and user."""
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_daily_collections WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY business_date, method",
                         branch_id, d1, d2)


@router.get("/bottle-returns")
async def bottle_returns(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                         _: CurrentUser = Depends(branch_perm("reports.view", "bottles.return"))):
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_bottle_returns WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY return_id DESC", branch_id, d1, d2)


@router.get("/cash-up")
async def cash_up(branch_id: int, business_date: date | None = None,
                  _: CurrentUser = Depends(branch_perm("reports.view", "day.close"))):
    """End-of-day: money in by method and user, cash paid out as deposit refunds,
    and the cash that should be in the drawer."""
    d = business_date or date.today()
    collections = await db.rows(
        "SELECT method, received_by, received_by_name, payments, amount FROM api.v_daily_collections "
        "WHERE branch_id = $1 AND business_date = $2 ORDER BY method, received_by_name", branch_id, d)
    refunds = await db.rows(
        "SELECT created_by_name, count(*) AS returns, sum(deposit_refunded) AS amount "
        "FROM api.v_bottle_returns WHERE branch_id = $1 AND business_date = $2 "
        "AND refund_method = 'CASH' AND deposit_refunded > 0 GROUP BY created_by_name", branch_id, d)
    riders = {r["rider_user_id"] for r in await db.rows(
        "SELECT rider_user_id FROM api.v_riders WHERE branch_id = $1", branch_id)}
    settled = await db.rows(
        "SELECT rider_name, cash_expected, cash_counted, difference FROM api.v_rider_settlements "
        "WHERE branch_id = $1 AND business_date = $2 ORDER BY settlement_id", branch_id, d)

    by_method: dict[str, float] = {}
    counter_cash = rider_cash = 0.0
    for c in collections:
        by_method[c["method"]] = by_method.get(c["method"], 0) + float(c["amount"])
        if c["method"] == "CASH":
            if c["received_by"] in riders:
                rider_cash += float(c["amount"])
            else:
                counter_cash += float(c["amount"])
    drawer_expenses = float(await db.call(
        "SELECT COALESCE(sum(amount), 0) FROM api.v_expenses WHERE branch_id = $1 AND business_date = $2 "
        "AND status = 'COMPLETED' AND paid_from = 'CASH_DRAWER'", branch_id, d))
    cash_out = sum(float(r["amount"]) for r in refunds) + drawer_expenses
    handed_in = sum(float(s["cash_counted"]) for s in settled)
    return {
        "business_date": d,
        "collections": collections,
        "by_method": by_method,
        "cash_refunds": refunds,
        "cash_in": counter_cash,                    # taken at the counter
        "rider_cash_collected": rider_cash,         # collected by riders on the road
        "rider_cash_handed_in": handed_in,          # counted at settlement
        "rider_settlements": settled,
        "cash_out": cash_out,                       # deposit refunds + expenses paid from the drawer
        "expenses_from_drawer": drawer_expenses,
        "expected_cash_in_drawer": counter_cash + handed_in - cash_out,
        "total_collected": sum(by_method.values()),
    }


@router.get("/bottles-outstanding")
async def bottles_outstanding(branch_id: int, min_qty: int = Query(1, ge=1),
                              _: CurrentUser = Depends(branch_perm("reports.view"))):
    return await db.rows("SELECT * FROM api.v_bottles_outstanding WHERE branch_id = $1 "
                         "AND qty_held >= $2 ORDER BY qty_held DESC, full_name", branch_id, min_qty)


@router.get("/receivables")
async def receivables(branch_id: int, _: CurrentUser = Depends(branch_user), __=Money):
    """Customers who owe money (home branch = this branch)."""
    return await db.rows("SELECT * FROM api.v_customer_overview WHERE branch_id = $1 "
                         "AND account_balance > 0 ORDER BY account_balance DESC", branch_id)


@router.get("/stock-activity")
async def stock_activity(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                         _: CurrentUser = Depends(branch_perm("reports.view", "stock.view"))):
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_daily_stock_activity WHERE branch_id = $1 "
                         "AND activity_date BETWEEN $2 AND $3 ORDER BY activity_date, product_name",
                         branch_id, d1, d2)


@router.get("/monthly")
async def monthly(branch_id: int, _: CurrentUser = Depends(branch_user), __=Money):
    """From the materialized view; refreshed by POST /admin/refresh-reports (or a nightly job)."""
    return await db.rows("SELECT * FROM api.mv_monthly_branch_summary WHERE branch_id = $1 "
                         "ORDER BY month DESC", branch_id)



# ---------------------------------------------------------------------------
# Report engine: every report in the Reports screen (permissions checked in the DB)
REPORT_FILTERS = ("channel", "user_id", "status", "method", "category_id", "paid_from", "product_id", "movement_type")


@router.get("/run/{code}")
async def run_report(branch_id: int, code: str, date_from: date | None = None, date_to: date | None = None,
                     channel: str | None = None, user_id: int | None = None, status: str | None = None,
                     method: str | None = None, category_id: int | None = None, paid_from: str | None = None,
                     product_id: int | None = None, movement_type: str | None = None,
                     user: CurrentUser = Depends(branch_user)):
    params = {k: v for k, v in {"channel": channel, "user_id": user_id, "status": status, "method": method,
                                "category_id": category_id, "paid_from": paid_from, "product_id": product_id,
                                "movement_type": movement_type}.items() if v not in (None, "")}
    d1 = date_from or date.today()
    return await db.call("SELECT api.run_report($1,$2,$3,$4,$5,$6)", user.user_id, branch_id, code,
                         d1, date_to or d1, params)
