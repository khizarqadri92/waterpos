from fastapi import APIRouter, Depends

from .. import db
from ..schemas import BranchIn, PriceIn, ProductIn, UserIn
from ..security import CurrentUser, require_roles

router = APIRouter(prefix="/admin", tags=["admin"])

owner = require_roles("OWNER")
owner_or_manager = require_roles("OWNER", "MANAGER")


@router.post("/branches", status_code=201)
async def create_branch(body: BranchIn, user: CurrentUser = Depends(owner)):
    branch_id = await db.call("SELECT api.create_branch($1,$2,$3,$4,$5,$6)", user.user_id,
                              body.code, body.name, body.address, body.phone, body.default_price_list_id)
    return {"branch_id": branch_id, "note": "Log in again to see the new branch in your token"}


@router.post("/users", status_code=201)
async def create_user(body: UserIn, user: CurrentUser = Depends(owner_or_manager)):
    user_id = await db.call("SELECT api.create_user($1,$2,$3,$4,$5,$6,$7)", user.user_id,
                            body.username, body.password, body.full_name, body.role,
                            body.branch_ids, body.phone)
    return {"user_id": user_id}


@router.put("/products", status_code=200)
async def upsert_product(body: ProductIn, user: CurrentUser = Depends(owner)):
    product_id = await db.call("SELECT api.upsert_product($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)",
                               user.user_id, body.sku, body.name, body.kind, body.base_price,
                               body.category_id, body.container_product_id, body.default_deposit,
                               body.unit, body.barcode, body.is_active)
    return {"product_id": product_id}


@router.put("/prices", status_code=204)
async def set_price(body: PriceIn, user: CurrentUser = Depends(owner)):
    await db.call("SELECT api.set_price($1,$2,$3,$4,$5)", user.user_id, body.price_list_id,
                  body.product_id, body.unit_price, body.deposit_amount)


@router.post("/refresh-reports", status_code=204)
async def refresh_reports(_: CurrentUser = Depends(owner_or_manager)):
    await db.call("SELECT api.refresh_reports()")
