"""Khata (monthly) billing: bills, payments against bills, write-offs."""
from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query

from .. import db
from ..schemas import BillingModeIn, BillPaymentIn, GenerateBillsIn, KhataIn, ReasonIn
from ..security import CurrentUser, branch_perm, get_current_user, require_perm

router = APIRouter(tags=["billing"])


@router.get("/branches/{branch_id}/bills")
async def list_bills(branch_id: int, period_from: date | None = None, period_to: date | None = None,
                     status: str | None = Query(None, pattern="^(OPEN|PARTIAL|PAID|CARRIED|CANCELLED|UNPAID)$"),
                     q: str | None = None, limit: int = Query(500, le=2000),
                     _: CurrentUser = Depends(branch_perm("billing.view"))):
    """Bills whose period ends between the dates. status UNPAID = open or partly paid."""
    where = ["branch_id = $1"]
    args: list = [branch_id]
    if period_from:
        args.append(period_from); where.append(f"period_to >= ${len(args)}")
    if period_to:
        args.append(period_to); where.append(f"period_to <= ${len(args)}")
    if status == "UNPAID":
        where.append("status IN ('OPEN', 'PARTIAL')")
    elif status:
        args.append(status); where.append(f"status = ${len(args)}")
    if q and q.strip():
        args.append(f"%{q.strip()}%")
        where.append(f"(customer_name ILIKE ${len(args)} OR phone LIKE ${len(args)} OR bill_no ILIKE ${len(args)})")
    args.append(limit)
    return await db.rows(f"SELECT * FROM api.v_bills WHERE {' AND '.join(where)} "
                         f"ORDER BY period_to DESC, customer_name LIMIT ${len(args)}", *args)


@router.get("/branches/{branch_id}/bills/summary")
async def summary(branch_id: int, _: CurrentUser = Depends(branch_perm("billing.view"))):
    unpaid = await db.row(
        "SELECT count(*) AS bills, COALESCE(sum(remaining), 0) AS amount, "
        "COALESCE(sum(remaining) FILTER (WHERE overdue), 0) AS overdue_amount, count(*) FILTER (WHERE overdue) AS overdue_bills "
        "FROM api.v_bills WHERE branch_id = $1 AND status IN ('OPEN', 'PARTIAL')", branch_id)
    khata = await db.row(
        "SELECT count(*) FILTER (WHERE billing_mode = 'MONTHLY' AND is_active) AS monthly_customers, "
        "COALESCE(sum(GREATEST(account_balance - open_bills_amount, 0)) FILTER (WHERE account_balance > 0), 0) AS not_yet_billed "
        "FROM api.v_customer_overview WHERE branch_id = $1", branch_id)
    return {**unpaid, **khata}


@router.post("/branches/{branch_id}/bills/generate")
async def generate(branch_id: int, body: GenerateBillsIn, user: CurrentUser = Depends(branch_perm("billing.generate"))):
    return await db.call("SELECT api.generate_bills($1,$2,$3,$4,$5,$6,$7)", user.user_id, branch_id,
                         body.period_from, body.period_to, body.scope, body.customer_id, body.due_days)


@router.get("/bills/{bill_id}")
async def get_bill(bill_id: int, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.get_bill($1,$2)", user.user_id, bill_id)


@router.post("/bills/{bill_id}/payments", status_code=201)
async def pay(bill_id: int, body: BillPaymentIn, idempotency_key: UUID = Header(..., alias="Idempotency-Key"),
              user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.receive_bill_payment($1,$2,$3,$4,$5,$6)", user.user_id, bill_id,
                         body.amount, body.method, idempotency_key, body.reference)


@router.post("/bills/{bill_id}/write-off")
async def write_off(bill_id: int, body: ReasonIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.write_off_bill($1,$2,$3)", user.user_id, bill_id, body.reason)


@router.post("/bills/{bill_id}/cancel", status_code=204)
async def cancel(bill_id: int, body: ReasonIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.cancel_bill($1,$2,$3)", user.user_id, bill_id, body.reason)


@router.get("/customers/{customer_id}/bills")
async def customer_bills(customer_id: int, _: CurrentUser = Depends(require_perm("billing.view"))):
    return await db.rows("SELECT * FROM api.v_bills WHERE customer_id = $1 ORDER BY period_to DESC, bill_id DESC", customer_id)


@router.put("/customers/{customer_id}/billing", status_code=204)
async def set_billing(customer_id: int, body: BillingModeIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.set_customer_billing($1,$2,$3)", user.user_id, customer_id, body.mode)


@router.put("/customers/{customer_id}/khata")
async def set_khata(customer_id: int, body: KhataIn, user: CurrentUser = Depends(get_current_user)):
    """Open, change or close a customer's khata. Returns the updated customer."""
    return await db.call("SELECT api.set_customer_khata($1,$2,$3,$4)", user.user_id, customer_id, body.mode, body.credit_limit)
