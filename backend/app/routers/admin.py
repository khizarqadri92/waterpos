from fastapi import APIRouter, Depends

from .. import db
from ..schemas import (BottleSizeIn, BranchIn, BranchUpdateIn, CategoryIn, MaterialsIn, PasswordResetIn, PriceIn,
                       PriceListIn, ProductIn, SimpleProductIn, UserIn, UserUpdateIn)
from ..security import CurrentUser, forget_access, get_current_user, require_perm, superadmin

router = APIRouter(prefix="/admin", tags=["admin"])

# Changes are permission-checked again inside each database function.
signed_in = get_current_user


@router.post("/branches", status_code=201)
async def create_branch(body: BranchIn, user: CurrentUser = Depends(signed_in)):
    branch_id = await db.call("SELECT api.create_branch($1,$2,$3,$4,$5,$6)", user.user_id,
                              body.code, body.name, body.address, body.phone, body.default_price_list_id)
    return {"branch_id": branch_id, "note": "Log in again to see the new branch in your token"}


@router.post("/users", status_code=201)
async def create_user(body: UserIn, user: CurrentUser = Depends(signed_in)):
    user_id = await db.call("SELECT api.create_user($1,$2,$3,$4,$5,$6,$7)", user.user_id,
                            body.username, body.password, body.full_name, body.role,
                            body.branch_ids, body.phone)
    forget_access()
    return {"user_id": user_id}


@router.put("/products", status_code=200)
async def upsert_product(body: ProductIn, user: CurrentUser = Depends(signed_in)):
    product_id = await db.call("SELECT api.upsert_product($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)",
                               user.user_id, body.sku, body.name, body.kind, body.base_price,
                               body.category_id, body.container_product_id, body.default_deposit,
                               body.unit, body.barcode, body.is_active)
    return {"product_id": product_id}


@router.put("/prices", status_code=204)
async def set_price(body: PriceIn, user: CurrentUser = Depends(signed_in)):
    await db.call("SELECT api.set_price($1,$2,$3,$4,$5)", user.user_id, body.price_list_id,
                  body.product_id, body.unit_price, body.deposit_amount)


@router.post("/refresh-reports", status_code=204)
async def refresh_reports(_: CurrentUser = Depends(require_perm("reports.view"))):
    await db.call("SELECT api.refresh_reports()")


# ---------------- lists for the settings screens ----------------

@router.get("/users")
async def list_users(user: CurrentUser = Depends(require_perm("users.manage"))):
    rows = await db.rows("SELECT * FROM api.v_users ORDER BY is_active DESC, role, full_name")
    if not user.is_superadmin:   # others see the people in their own branches
        rows = [r for r in rows if set(r["branch_ids"]) & set(user.branch_ids)]
    return rows


@router.put("/users/{target_id}")
async def update_user(target_id: int, body: UserUpdateIn, user: CurrentUser = Depends(signed_in)):
    forget_access(target_id)
    return await db.call("SELECT api.update_user($1,$2,$3,$4,$5,$6,$7)", user.user_id, target_id,
                         body.full_name, body.phone, body.role, body.branch_ids, body.is_active)


@router.post("/users/{target_id}/password", status_code=204)
async def reset_password(target_id: int, body: PasswordResetIn, user: CurrentUser = Depends(signed_in)):
    await db.call("SELECT api.reset_password($1,$2,$3)", user.user_id, target_id, body.new_password)


@router.get("/branches")
async def list_branches(_: CurrentUser = Depends(require_perm("branches.manage", "users.manage"))):
    return await db.rows("SELECT * FROM api.v_branches ORDER BY is_active DESC, name")


@router.put("/branches/{branch_id}", status_code=204)
async def update_branch(branch_id: int, body: BranchUpdateIn, user: CurrentUser = Depends(signed_in)):
    await db.call("SELECT api.update_branch($1,$2,$3,$4,$5,$6,$7)", user.user_id, branch_id, body.name,
                  body.address, body.phone, body.default_price_list_id, body.is_active)


@router.get("/categories")
async def list_categories(_: CurrentUser = Depends(require_perm("products.manage"))):
    return await db.rows("SELECT * FROM api.v_categories ORDER BY sort_order, name")


@router.post("/categories", status_code=201)
async def create_category(body: CategoryIn, user: CurrentUser = Depends(signed_in)):
    return {"category_id": await db.call("SELECT api.upsert_category($1,NULL,$2,$3)",
                                         user.user_id, body.name, body.sort_order)}


@router.put("/categories/{category_id}")
async def update_category(category_id: int, body: CategoryIn, user: CurrentUser = Depends(signed_in)):
    return {"category_id": await db.call("SELECT api.upsert_category($1,$2,$3,$4)",
                                         user.user_id, category_id, body.name, body.sort_order)}


@router.get("/price-lists")
async def price_lists(_: CurrentUser = Depends(require_perm("prices.manage", "customers.credit"))):
    lists = await db.rows("SELECT * FROM api.v_price_lists ORDER BY price_list_id")
    items = await db.rows("SELECT * FROM api.v_price_list_items")
    for pl in lists:
        pl["prices"] = [i for i in items if i["price_list_id"] == pl["price_list_id"]]
    return lists


@router.post("/price-lists", status_code=201)
async def create_price_list(body: PriceListIn, user: CurrentUser = Depends(signed_in)):
    return {"price_list_id": await db.call("SELECT api.create_price_list($1,$2)", user.user_id, body.name)}


@router.delete("/price-lists/{price_list_id}/products/{product_id}", status_code=204)
async def remove_price(price_list_id: int, product_id: int, user: CurrentUser = Depends(signed_in)):
    await db.call("SELECT api.remove_price($1,$2,$3)", user.user_id, price_list_id, product_id)


@router.get("/materials")
async def materials(_: CurrentUser = Depends(require_perm("products.manage"))):
    return await db.rows("SELECT * FROM api.v_product_materials ORDER BY container_name, material_name")


@router.put("/products/{product_id}/materials", status_code=204)
async def set_materials(product_id: int, body: MaterialsIn, user: CurrentUser = Depends(signed_in)):
    await db.call("SELECT api.set_product_materials($1,$2,$3)", user.user_id, product_id,
                  [i.model_dump() for i in body.items])


# ---------------- water products setup ----------------
@router.get("/water-products")
async def water_products(_: CurrentUser = Depends(require_perm("products.manage"))):
    """Bottle sizes (refill / new bottle + water / empty bottle / deposit) and all other products."""
    return {
        "bottle_sizes": await db.rows("SELECT * FROM api.v_bottle_sizes ORDER BY is_active DESC, size_label"),
        "products": await db.rows("SELECT * FROM api.v_products WHERE kind IN ('RETAIL', 'MATERIAL') "
                                  "ORDER BY is_active DESC, sort_order NULLS LAST, name"),
        "categories": await db.rows("SELECT * FROM api.v_categories ORDER BY sort_order, name"),
    }


@router.put("/bottle-sizes")
async def save_bottle_size(body: BottleSizeIn, user: CurrentUser = Depends(signed_in)):
    return await db.call("SELECT api.save_bottle_size($1,$2,$3,$4,$5,$6,$7,$8,$9)", user.user_id,
                         body.container_product_id, body.size_label, body.refill_price, body.deposit,
                         body.empty_bottle_price, body.new_bottle_price, body.min_stock, body.is_active)


@router.put("/simple-products")
async def save_simple_product(body: SimpleProductIn, user: CurrentUser = Depends(signed_in)):
    product_id = await db.call("SELECT api.save_product($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)", user.user_id,
                               body.product_id, body.name, body.kind, body.category, body.price, body.unit,
                               body.min_stock, body.is_active, body.barcode)
    return {"product_id": product_id}



# ---------------- access (super admin only) ----------------
from ..schemas import AccessProfileIn, UserAccessIn  # noqa: E402


@router.get("/access")
async def access(_: CurrentUser = Depends(superadmin)):
    """Permission catalogue, profiles and every user's access."""
    return {
        "permissions": await db.rows("SELECT * FROM api.v_permissions ORDER BY sort_order"),
        "profiles": await db.rows("SELECT * FROM api.v_access_profiles ORDER BY name"),
        "users": await db.rows("SELECT * FROM api.v_user_access ORDER BY is_active DESC, is_superadmin DESC, full_name"),
    }


@router.put("/access/profiles")
async def save_profile(body: AccessProfileIn, user: CurrentUser = Depends(superadmin)):
    profile_id = await db.call("SELECT api.save_access_profile($1,$2,$3,$4,$5)", user.user_id,
                               body.profile_id, body.name, body.description, body.permissions)
    forget_access()
    return {"profile_id": profile_id}


@router.delete("/access/profiles/{profile_id}", status_code=204)
async def delete_profile(profile_id: int, user: CurrentUser = Depends(superadmin)):
    await db.call("SELECT api.delete_access_profile($1,$2)", user.user_id, profile_id)
    forget_access()


@router.put("/access/users/{target_id}")
async def set_user_access(target_id: int, body: UserAccessIn, user: CurrentUser = Depends(superadmin)):
    result = await db.call("SELECT api.set_user_access($1,$2,$3,$4,$5)", user.user_id, target_id,
                           body.profile_id, body.extra, body.removed)
    forget_access(target_id)
    return result



# ---------------- security ----------------
from ..schemas import MfaPolicyIn  # noqa: E402


@router.get("/security")
async def security(_: CurrentUser = Depends(superadmin)):
    return await db.row("SELECT mfa_policy FROM api.v_company")


@router.put("/security/mfa-policy", status_code=204)
async def set_mfa_policy(body: MfaPolicyIn, user: CurrentUser = Depends(superadmin)):
    await db.call("SELECT api.set_mfa_policy($1,$2)", user.user_id, body.policy)


@router.post("/users/{target_id}/mfa-reset", status_code=204)
async def mfa_reset(target_id: int, user: CurrentUser = Depends(signed_in)):
    """Lost phone: turns two-step sign-in off for that person (they set it up again)."""
    await db.call("SELECT api.mfa_reset_user($1,$2)", user.user_id, target_id)



# ---------------- price lists: rename, delete, customers ----------------
from ..schemas import PriceListCustomersIn, PriceListIn  # noqa: E402,F811


@router.put("/price-lists/{price_list_id}", status_code=204)
async def rename_price_list(price_list_id: int, body: PriceListIn, user: CurrentUser = Depends(signed_in)):
    await db.call("SELECT api.rename_price_list($1,$2,$3)", user.user_id, price_list_id, body.name)


@router.delete("/price-lists/{price_list_id}")
async def delete_price_list(price_list_id: int, move_to: int | None = None, user: CurrentUser = Depends(signed_in)):
    """Deletes the list and its prices; its customers move to `move_to` (or normal prices)."""
    return await db.call("SELECT api.delete_price_list($1,$2,$3)", user.user_id, price_list_id, move_to)


@router.get("/price-lists/{price_list_id}/customers")
async def price_list_customers(price_list_id: int, user: CurrentUser = Depends(require_perm("prices.manage", "customers.credit"))):
    rows = await db.rows("SELECT * FROM api.v_price_list_customers WHERE price_list_id = $1 "
                         "ORDER BY is_active DESC, full_name", price_list_id)
    return [r for r in rows if user.can_access(r["branch_id"])]


@router.post("/price-lists/customers")
async def set_customers_price_list(body: PriceListCustomersIn, user: CurrentUser = Depends(signed_in)):
    changed = await db.call("SELECT api.set_customers_price_list($1,$2,$3)", user.user_id, body.price_list_id, body.customer_ids)
    return {"changed": changed}
