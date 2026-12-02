from fastapi import APIRouter, Depends, HTTPException, Query

from .. import db
from datetime import date

from ..schemas import CustomerIn, CustomerOpeningIn, CustomerUpdateIn
from ..security import CurrentUser, branch_user, get_current_user, require_perm

router = APIRouter(tags=["customers"])


@router.get("/branches/{branch_id}/customers/search")
async def search(branch_id: int, q: str = Query(..., min_length=2), limit: int = Query(20, le=50),
                 user: CurrentUser = Depends(branch_user)):
    """Search by phone (prefix or last digits), code, name or area."""
    return await db.rows("SELECT * FROM api.search_customers($1, $2, $3, $4)",
                         user.user_id, branch_id, q, limit)


@router.post("/branches/{branch_id}/customers", status_code=201)
async def create(branch_id: int, body: CustomerIn, user: CurrentUser = Depends(branch_user)):
    return await db.call(
        "SELECT api.create_customer($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)",
        user.user_id, branch_id, body.full_name, body.phone, body.customer_type,
        body.address_line, body.area, body.landmark, body.credit_limit,
        body.price_list_id, body.route_id, body.alt_phone, body.notes)


# Customers are shared across branches (a customer can buy at any branch),
# so any logged-in user may view a profile.
@router.get("/customers/{customer_id}")
async def get_customer(customer_id: int, _: CurrentUser = Depends(
        require_perm("customers.view", "sales.create", "deliveries.manage", "payments.receive"))):
    c = await db.row("SELECT * FROM api.v_customer_overview WHERE customer_id = $1", customer_id)
    if c is None:
        raise HTTPException(404, "Customer not found")
    c["bottles"] = await db.rows(
        "SELECT container_product_id, container_name, qty_held, deposit_held "
        "FROM api.v_bottles_outstanding WHERE customer_id = $1", customer_id)
    return c


@router.get("/customers/{customer_id}/statement")
async def statement(customer_id: int, limit: int = Query(100, le=500),
                    _: CurrentUser = Depends(require_perm("customers.statement"))):
    """Latest entries first, with running balance."""
    return await db.rows(
        "SELECT * FROM api.v_customer_statement WHERE customer_id = $1 "
        "ORDER BY entry_id DESC LIMIT $2", customer_id, limit)


@router.get("/customers/{customer_id}/sales")
async def customer_sales(customer_id: int, limit: int = Query(50, le=200),
                         _: CurrentUser = Depends(require_perm("customers.view", "sales.view"))):
    return await db.rows("SELECT * FROM api.v_sales WHERE customer_id = $1 "
                         "ORDER BY sale_id DESC LIMIT $2", customer_id, limit)


@router.post("/customers/{customer_id}/opening")
async def opening(customer_id: int, body: CustomerOpeningIn,
                  user: CurrentUser = Depends(get_current_user)):
    """One-time import of an existing khata balance and bottles held."""
    return await db.call("SELECT api.set_customer_opening($1,$2,$3,$4,$5,$6)",
                         user.user_id, customer_id, body.balance, body.container_product_id,
                         body.bottles_held, body.deposit_held)


@router.get("/customers")
async def list_customers(q: str | None = None, branch_id: int | None = None,
                         show: str = Query("active", pattern="^(active|inactive|owes|bottles|all)$"),
                         limit: int = Query(100, le=500), offset: int = Query(0, ge=0),
                         _: CurrentUser = Depends(require_perm("customers.view"))):
    """Customer register with balances. `show`: active | inactive | owes | bottles | all."""
    where, args = [], []
    if q and q.strip():
        args.append(f"%{q.strip()}%")
        n = len(args)
        where.append(f"(full_name ILIKE ${n} OR phone LIKE ${n} OR code ILIKE ${n} OR area ILIKE ${n})")
    if branch_id:
        args.append(branch_id)
        where.append(f"branch_id = ${len(args)}")
    where.append({"active": "is_active", "inactive": "NOT is_active", "owes": "is_active AND account_balance > 0",
                  "bottles": "bottles_held > 0", "all": "TRUE"}[show])
    args += [limit, offset]
    sql = (f"SELECT * FROM api.v_customer_overview WHERE {' AND '.join(where)} "
           f"ORDER BY full_name LIMIT ${len(args) - 1} OFFSET ${len(args)}")
    return await db.rows(sql, *args)


@router.put("/customers/{customer_id}")
async def update_customer(customer_id: int, body: CustomerUpdateIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call(
        "SELECT api.update_customer($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)",
        user.user_id, customer_id, body.full_name, body.phone, body.alt_phone, body.customer_type,
        body.credit_limit, body.price_list_id, body.route_id, body.notes, body.is_active,
        body.address_line, body.area, body.landmark)


@router.get("/customers/{customer_id}/full-statement")
async def full_statement(customer_id: int, date_from: date, date_to: date,
                         user: CurrentUser = Depends(get_current_user)):
    """Printable statement: opening balance, every entry with running balance, bottles."""
    return await db.call("SELECT api.customer_statement($1,$2,$3,$4)", user.user_id, customer_id, date_from, date_to)
