"""Transfers between branches, expenses, day closing and profit."""
from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query

from .. import db
from ..schemas import CloseDayIn, ExpenseCategoryIn, ExpenseIn, ReasonIn, TransferIn, TransferReceiveIn
from ..security import CurrentUser, branch_perm, branch_user, get_current_user, require_perm

router = APIRouter(tags=["money"])


@router.get("/branch-names")
async def branch_names(_: CurrentUser = Depends(get_current_user)):
    """Every open branch (for 'send to' lists)."""
    return await db.rows("SELECT * FROM api.v_branch_names ORDER BY name")


# ---------------- transfers ----------------
@router.get("/branches/{branch_id}/transfers")
async def transfers(branch_id: int, status: str | None = Query(None, pattern="^(DISPATCHED|RECEIVED|CANCELLED)$"),
                    limit: int = Query(50, le=200), _: CurrentUser = Depends(branch_perm("stock.view", "stock.transfer_send", "stock.transfer_receive"))):
    """Transfers in or out of this branch, newest first. `direction` is 'in' or 'out' on each row."""
    rows = await db.rows(
        "SELECT *, CASE WHEN to_branch_id = $1 THEN 'in' ELSE 'out' END AS direction FROM api.v_transfers "
        "WHERE (from_branch_id = $1 OR to_branch_id = $1) AND ($2::text IS NULL OR status::text = $2) "
        "ORDER BY (status = 'DISPATCHED') DESC, transfer_id DESC LIMIT $3", branch_id, status, limit)
    return rows


@router.post("/branches/{branch_id}/transfers", status_code=201)
async def send(branch_id: int, body: TransferIn, user: CurrentUser = Depends(branch_user)):
    items = [i.model_dump(mode="json", exclude_none=True) for i in body.items]
    return await db.call("SELECT api.send_transfer($1,$2,$3,$4,$5)",
                         user.user_id, branch_id, body.to_branch_id, items, body.notes)


async def _transfer(transfer_id: int, user: CurrentUser) -> dict:
    t = await db.row("SELECT * FROM api.v_transfers WHERE transfer_id = $1", transfer_id)
    if t is None or not (user.can_access(t["from_branch_id"]) or user.can_access(t["to_branch_id"])):
        raise HTTPException(404, "Transfer not found")
    return t


@router.post("/transfers/{transfer_id}/receive")
async def receive(transfer_id: int, body: TransferReceiveIn, user: CurrentUser = Depends(get_current_user)):
    await _transfer(transfer_id, user)
    items = [i.model_dump(mode="json") for i in body.items] if body.items is not None else None
    return await db.call("SELECT api.receive_transfer($1,$2,$3,$4)", user.user_id, transfer_id, items, body.notes)


@router.post("/transfers/{transfer_id}/cancel")
async def cancel(transfer_id: int, body: ReasonIn, user: CurrentUser = Depends(get_current_user)):
    await _transfer(transfer_id, user)
    return await db.call("SELECT api.cancel_transfer($1,$2,$3)", user.user_id, transfer_id, body.reason)


# ---------------- expenses ----------------
@router.get("/expense-categories")
async def expense_categories(include_inactive: bool = False, _: CurrentUser = Depends(require_perm("expenses.view", "expenses.create"))):
    sql = "SELECT * FROM api.v_expense_categories"
    if not include_inactive:
        sql += " WHERE is_active"
    return await db.rows(sql + " ORDER BY sort_order, name")


@router.post("/expense-categories", status_code=201)
async def add_category(body: ExpenseCategoryIn, user: CurrentUser = Depends(get_current_user)):
    return {"category_id": await db.call("SELECT api.upsert_expense_category($1,NULL,$2,$3)",
                                         user.user_id, body.name, body.is_active)}


@router.put("/expense-categories/{category_id}")
async def edit_category(category_id: int, body: ExpenseCategoryIn,
                        user: CurrentUser = Depends(get_current_user)):
    return {"category_id": await db.call("SELECT api.upsert_expense_category($1,$2,$3,$4)",
                                         user.user_id, category_id, body.name, body.is_active)}


@router.get("/branches/{branch_id}/expenses")
async def expenses(branch_id: int, date_from: date | None = None, date_to: date | None = None,
                   _: CurrentUser = Depends(branch_perm("expenses.view"))):
    d1 = date_from or date.today()
    d2 = date_to or d1
    return await db.rows("SELECT * FROM api.v_expenses WHERE branch_id = $1 AND business_date BETWEEN $2 AND $3 "
                         "ORDER BY business_date DESC, expense_id DESC", branch_id, d1, d2)


@router.post("/branches/{branch_id}/expenses", status_code=201)
async def add_expense(branch_id: int, body: ExpenseIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.add_expense($1,$2,$3,$4,$5,$6,$7,NULL)",
                         user.user_id, branch_id, body.category_id, body.amount, body.paid_from,
                         body.description, body.business_date or date.today())


@router.post("/expenses/{expense_id}/void", status_code=204)
async def void_expense(expense_id: int, body: ReasonIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.void_expense($1,$2,$3)", user.user_id, expense_id, body.reason)


# ---------------- day summary, closing, profit ----------------
@router.get("/branches/{branch_id}/day-summary")
async def day_summary(branch_id: int, business_date: date | None = None, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.daily_summary($1,$2,$3)", user.user_id, branch_id, business_date or date.today())


@router.post("/branches/{branch_id}/day-closing")
async def close_day(branch_id: int, body: CloseDayIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.close_day($1,$2,$3,$4,$5,$6)", user.user_id, branch_id,
                         body.business_date or date.today(), body.cash_counted, body.notes, body.cash_left)


@router.get("/branches/{branch_id}/profit")
async def profit(branch_id: int, date_from: date, date_to: date,
                 _: CurrentUser = Depends(require_perm("reports.money")), __: CurrentUser = Depends(branch_user)):
    """Sales minus expenses per day (deposits are not income)."""
    return await db.rows("SELECT * FROM api.v_daily_profit WHERE branch_id = $1 "
                         "AND business_date BETWEEN $2 AND $3 ORDER BY business_date", branch_id, date_from, date_to)
