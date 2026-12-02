from fastapi import APIRouter, Depends

from .. import db
from ..schemas import RefillIn, StockAdjustIn, StockReceiptIn
from ..security import CurrentUser, branch_perm, branch_user

router = APIRouter(prefix="/branches/{branch_id}/stock", tags=["stock"])


@router.get("")
async def stock_summary(branch_id: int, _: CurrentUser = Depends(
        branch_perm("stock.view", "products.manage", "riders.vehicle", "stock.transfer_send"))):
    """Filled / empty / damaged / good per product for the branch."""
    return await db.rows("SELECT * FROM api.v_branch_stock_summary WHERE branch_id = $1 "
                         "ORDER BY product_name", branch_id)


@router.get("/by-location")
async def stock_by_location(branch_id: int, _: CurrentUser = Depends(branch_perm("stock.view"))):
    return await db.rows("SELECT * FROM api.v_stock_levels WHERE branch_id = $1 "
                         "ORDER BY location_name, product_name, stock_state", branch_id)


@router.post("/refills", status_code=201)
async def refill(branch_id: int, body: RefillIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.record_refill($1,$2,$3,$4,$5)",
                         user.user_id, branch_id, body.container_product_id, body.qty, body.notes)


@router.post("/receipts", status_code=201)
async def receive(branch_id: int, body: StockReceiptIn, user: CurrentUser = Depends(branch_user)):
    items = [i.model_dump(mode="json", exclude_none=True) for i in body.items]
    if body.amount_paid:
        return await db.call("SELECT api.receive_stock_paid($1,$2,$3,$4,$5,$6,$7)",
                             user.user_id, branch_id, items, body.reference, body.notes,
                             body.amount_paid, body.paid_from)
    return await db.call("SELECT api.receive_stock($1,$2,$3,$4,$5)",
                         user.user_id, branch_id, items, body.reference, body.notes)


@router.post("/adjustments", status_code=201)
async def adjust(branch_id: int, body: StockAdjustIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.adjust_stock($1,$2,$3,$4,$5,$6,$7)",
                         user.user_id, branch_id, body.product_id, body.state, body.qty,
                         body.reason, body.type)


@router.get("/low")
async def low_stock(branch_id: int, _: CurrentUser = Depends(branch_perm("stock.view", "products.manage"))):
    """Items at or below their minimum stock level in this branch's shop."""
    return await db.rows("SELECT * FROM api.v_low_stock WHERE branch_id = $1 ORDER BY qty, product_name", branch_id)
