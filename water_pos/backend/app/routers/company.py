"""Company profile and logo; branch details."""
import base64
import binascii
import re

from fastapi import APIRouter, Depends, HTTPException, Response

from .. import db
from ..config import get_settings
from ..schemas import BranchDetailsIn, CompanyIn, LogoIn, PhotoIn, PrintLayoutIn, ProfileIn, ThemeIn
from ..security import CurrentUser, branch_user, forget_access, get_current_user

router = APIRouter(tags=["company"])
DATA_URL = re.compile(r"^data:(image/(?:png|jpeg|webp));base64,(.+)$", re.S)
# first bytes of each allowed picture type: a renamed file is refused
MAGIC = {"image/png": b"\x89PNG\r\n\x1a\n", "image/jpeg": b"\xff\xd8\xff", "image/webp": b"RIFF"}


@router.get("/public/company")
async def public_company():
    """Name, tagline, logo version and help phone for the sign-in page (no sign-in needed)."""
    public = await db.call("SELECT api.company_public()")
    extra = await db.row("SELECT phone, city FROM api.v_company")
    out = {**public, **(extra or {})}
    s = get_settings()
    if s.demo_mode:
        out["demo"] = {
            "contact": s.demo_contact,
            "accounts": [
                {"role": "Owner", "username": "owner", "password": "owner12345", "note": "Everything, all branches, settings"},
                {"role": "Manager", "username": "manager1", "password": "manager123", "note": "Deliveries, riders, khata, closing"},
                {"role": "Cashier", "username": "cashier1", "password": "cashier123", "note": "Counter sales and payments"},
                {"role": "Rider", "username": "rider1", "password": "rider1234", "note": "Open on a phone: the rider app"},
            ],
        }
    return out


@router.get("/public/company/logo")
async def logo():
    row = await db.row("SELECT * FROM api.company_logo()")
    if not row:
        raise HTTPException(404, "No logo")
    # the screens add ?v=<version>, so the picture can be cached for a long time
    return Response(content=bytes(row["data"]), media_type=row["mime"],
                    headers={"Cache-Control": "public, max-age=31536000, immutable",
                             "X-Content-Type-Options": "nosniff"})


@router.get("/company")
async def get_company(_: CurrentUser = Depends(get_current_user)):
    return await db.row("SELECT * FROM api.v_company")


@router.put("/company")
async def update_company(body: CompanyIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.update_company($1,$2)", user.user_id, body.model_dump())


def read_picture(data_url: str | None) -> tuple[bytes | None, str | None]:
    """data: URL -> (bytes, mime). Only real PNG / JPG / WebP pictures are accepted."""
    if not data_url:
        return None, None
    m = DATA_URL.match(data_url)
    if not m:
        raise HTTPException(422, "The picture must be a PNG, JPG or WebP file")
    mime = m.group(1)
    try:
        data = base64.b64decode(m.group(2), validate=True)
    except binascii.Error:
        raise HTTPException(422, "The picture could not be read")
    if not data.startswith(MAGIC[mime]):
        raise HTTPException(422, "The picture could not be read")
    return data, mime


@router.put("/company/logo")
async def set_logo(body: LogoIn, user: CurrentUser = Depends(get_current_user)):
    data, mime = read_picture(body.data_url)
    return await db.call("SELECT api.set_company_logo($1,$2,$3)", user.user_id, data, mime)


# ---------------- my profile ----------------
@router.get("/auth/profile")
async def my_profile(user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.my_profile($1)", user.user_id)


@router.put("/auth/profile")
async def update_my_profile(body: ProfileIn, user: CurrentUser = Depends(get_current_user)):
    result = await db.call("SELECT api.update_my_profile($1,$2,$3,$4)", user.user_id, body.full_name, body.phone, body.email)
    forget_access(user.user_id)          # menu shows the new name straight away
    return result


@router.put("/auth/profile/photo")
async def set_my_photo(body: PhotoIn, user: CurrentUser = Depends(get_current_user)):
    data, mime = read_picture(body.data_url)
    result = await db.call("SELECT api.set_my_photo($1,$2,$3)", user.user_id, data, mime)
    forget_access(user.user_id)
    return result


@router.get("/public/avatars/{key}")
async def avatar(key: str):
    """A person's photo. The key is random and changes on every upload."""
    if not re.fullmatch(r"[0-9a-f]{32}", key):
        raise HTTPException(404, "No photo")
    row = await db.row("SELECT * FROM api.user_photo($1)", key)
    if not row:
        raise HTTPException(404, "No photo")
    return Response(content=bytes(row["data"]), media_type=row["mime"],
                    headers={"Cache-Control": "public, max-age=31536000, immutable", "X-Content-Type-Options": "nosniff"})


@router.get("/branches/{branch_id}/details")
async def branch_details(branch_id: int, _: CurrentUser = Depends(branch_user)):
    return await db.row("SELECT * FROM api.v_branch_details WHERE branch_id = $1", branch_id)


@router.put("/branches/{branch_id}/details")
async def update_branch_details(branch_id: int, body: BranchDetailsIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.update_branch_details($1,$2,$3,$4,$5,$6,$7)", user.user_id, branch_id,
                         body.name, body.address, body.phone, body.email, body.receipt_footer)



@router.put("/company/print-layout")
async def set_print_layout(body: PrintLayoutIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.set_print_layout($1,$2,$3)", user.user_id, body.receipt_print, body.bill_print)


@router.put("/company/rider-stock")
async def set_rider_stock(body: dict, user: CurrentUser = Depends(get_current_user)):
    """VEHICLE: riders load and unload. SHOP: deliveries take full bottles from the shop and empties come straight back."""
    mode = str(body.get("mode", ""))
    return {"mode": await db.call("SELECT api.set_rider_stock_mode($1,$2)", user.user_id, mode)}


@router.put("/company/theme")
async def set_theme(body: ThemeIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.set_company_theme($1,$2)", user.user_id, body.theme)
