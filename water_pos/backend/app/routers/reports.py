from datetime import date

from fastapi import APIRouter, Depends, Query

from .. import db
from ..security import CurrentUser, branch_user, require_roles

router = APIRouter(prefix="/branches/{branch_id}/reports", tags=["reports"])

Managers = Depends(require_roles("OWNER", "MANAGER"))


def _range(date_from: date | None, date_to: date | None) -> tuple[date, date]:
    today = date.today()
    return date_from or today, date_to or date_from or today


@router.get("/daily-sales")
async def daily_sales(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                      _: CurrentUser = Depends(branch_user)):
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_daily_sales WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY business_date, channel",
                         branch_id, d1, d2)


@router.get("/collections")
async def collections(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                      _: CurrentUser = Depends(branch_user)):
    """Cash-up: money received per method and user."""
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_daily_collections WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY business_date, method",
                         branch_id, d1, d2)


@router.get("/bottle-returns")
async def bottle_returns(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                         _: CurrentUser = Depends(branch_user)):
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_bottle_returns WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY return_id DESC", branch_id, d1, d2)


@router.get("/cash-up")
async def cash_up(branch_id: int, business_date: date | None = None,
                  _: CurrentUser = Depends(branch_user)):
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
    by_method: dict[str, float] = {}
    for c in collections:
        by_method[c["method"]] = by_method.get(c["method"], 0) + float(c["amount"])
    cash_out = sum(float(r["amount"]) for r in refunds)
    return {
        "business_date": d,
        "collections": collections,
        "by_method": by_method,
        "cash_refunds": refunds,
        "cash_in": by_method.get("CASH", 0),
        "cash_out": cash_out,
        "expected_cash_in_drawer": by_method.get("CASH", 0) - cash_out,
        "total_collected": sum(by_method.values()),
    }


@router.get("/bottles-outstanding")
async def bottles_outstanding(branch_id: int, min_qty: int = Query(1, ge=1),
                              _: CurrentUser = Depends(branch_user)):
    return await db.rows("SELECT * FROM api.v_bottles_outstanding WHERE branch_id = $1 "
                         "AND qty_held >= $2 ORDER BY qty_held DESC, full_name", branch_id, min_qty)


@router.get("/receivables")
async def receivables(branch_id: int, _: CurrentUser = Depends(branch_user), __=Managers):
    """Customers who owe money (home branch = this branch)."""
    return await db.rows("SELECT * FROM api.v_customer_overview WHERE branch_id = $1 "
                         "AND account_balance > 0 ORDER BY account_balance DESC", branch_id)


@router.get("/stock-activity")
async def stock_activity(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                         _: CurrentUser = Depends(branch_user)):
    d1, d2 = _range(date_from, date_to)
    return await db.rows("SELECT * FROM api.v_daily_stock_activity WHERE branch_id = $1 "
                         "AND activity_date BETWEEN $2 AND $3 ORDER BY activity_date, product_name",
                         branch_id, d1, d2)


@router.get("/monthly")
async def monthly(branch_id: int, _: CurrentUser = Depends(branch_user), __=Managers):
    """From the materialized view; refreshed by POST /admin/refresh-reports (or a nightly job)."""
    return await db.rows("SELECT * FROM api.mv_monthly_branch_summary WHERE branch_id = $1 "
                         "ORDER BY month DESC", branch_id)
