from fastapi import APIRouter, Depends, Query

from .. import db
from ..security import CurrentUser, branch_perm, get_current_user

router = APIRouter(tags=["catalog"])


@router.get("/branches/{branch_id}/pos-products")
async def pos_products(branch_id: int, customer_id: int | None = Query(None),
                       user: CurrentUser = Depends(branch_perm("sales.create", "deliveries.manage"))):
    """Sellable products with price resolved for this branch/customer and live stock."""
    return await db.rows("SELECT * FROM api.get_pos_products($1, $2, $3)",
                         user.user_id, branch_id, customer_id)


@router.get("/products")
async def products(include_inactive: bool = False, _: CurrentUser = Depends(get_current_user)):
    sql = "SELECT * FROM api.v_products"
    if not include_inactive:
        sql += " WHERE is_active"
    return await db.rows(sql + " ORDER BY sort_order NULLS LAST, name")
