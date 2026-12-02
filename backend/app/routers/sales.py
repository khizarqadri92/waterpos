from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query

from .. import db
from ..schemas import SaleIn, VoidIn
from ..security import CurrentUser, branch_perm, branch_user, get_current_user, require_perm

router = APIRouter(tags=["sales"])


@router.post("/branches/{branch_id}/sales", status_code=201)
async def create_sale(branch_id: int, body: SaleIn,
                      idempotency_key: UUID = Header(..., alias="Idempotency-Key"),
                      user: CurrentUser = Depends(branch_user)):
    """
    The POS generates ONE UUID per checkout and re-sends the same key on retry.
    A retried request returns the original receipt with "replayed": true.
    """
    lines = [l.model_dump(mode="json", exclude_none=True) for l in body.lines]
    payments = [p.model_dump(mode="json", exclude_none=True) for p in body.payments]
    return await db.call(
        "SELECT api.create_sale($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)",
        user.user_id, branch_id, idempotency_key, lines, body.customer_id, payments,
        body.discount, body.channel, body.location_id, body.notes)


@router.get("/branches/{branch_id}/sales")
async def list_sales(branch_id: int,
                     business_date: date | None = Query(None, description="Defaults to today"),
                     status: str | None = Query(None, pattern="^(COMPLETED|VOID)$"),
                     limit: int = Query(200, le=1000),
                     _: CurrentUser = Depends(branch_perm("sales.view"))):
    sql = ("SELECT * FROM api.v_sales WHERE branch_id = $1 "
           "AND business_date = COALESCE($2, current_date) AND ($3::text IS NULL OR status::text = $3) "
           "ORDER BY sale_id DESC LIMIT $4")
    return await db.rows(sql, branch_id, business_date, status, limit)


async def _load_sale(sale_id: int, user: CurrentUser) -> dict:
    sale = await db.row("SELECT * FROM api.v_sales WHERE sale_id = $1", sale_id)
    if sale is None or not user.can_access(sale["branch_id"]):
        raise HTTPException(404, "Sale not found")       # don't reveal other branches' sales
    return sale


@router.get("/sales/{sale_id}")
async def get_sale(sale_id: int, user: CurrentUser = Depends(require_perm("sales.view"))):
    sale = await _load_sale(sale_id, user)
    sale["lines"] = await db.rows("SELECT * FROM api.v_sale_lines WHERE sale_id = $1 ORDER BY line_no", sale_id)
    return sale


@router.get("/sales/{sale_id}/receipt")
async def get_receipt(sale_id: int, user: CurrentUser = Depends(get_current_user)):
    """Same JSON as create_sale returns - used to reprint."""
    await _load_sale(sale_id, user)
    return await db.call("SELECT api.get_sale_receipt($1, $2)", user.user_id, sale_id)


@router.post("/sales/{sale_id}/void")
async def void_sale(sale_id: int, body: VoidIn, user: CurrentUser = Depends(get_current_user)):
    await _load_sale(sale_id, user)
    return await db.call("SELECT api.void_sale($1, $2, $3)", user.user_id, sale_id, body.reason)
