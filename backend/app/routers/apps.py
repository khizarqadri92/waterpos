"""Android apps (.apk) on the shop's own website: upload in Settings, download from /download/... ."""
import base64
import binascii

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel, Field

from .. import db
from ..security import CurrentUser, get_current_user

router = APIRouter(tags=["android apps"])
FILES = {"STAFF": "water-pos.apk", "CUSTOMER": "my-water.apk", "RIDER": "water-pos-rider.apk"}


class AppIn(BaseModel):
    data_base64: str | None = Field(default=None, max_length=70_000_000)    # up to about 50 MB
    version: str | None = Field(default=None, max_length=30)
    package_name: str | None = Field(default=None, max_length=120)
    fingerprints: str | None = Field(default=None, max_length=1000)        # SHA-256, several separated by commas


@router.get("/public/apps")
async def public_apps():
    """What can be downloaded (no sign-in)."""
    apps = await db.call("SELECT api.app_downloads()")
    for a in apps:
        a["url"] = f"/download/{FILES[a['kind']]}"
    return apps


@router.put("/admin/apps/{kind}")
async def upload_app(kind: str, body: AppIn, user: CurrentUser = Depends(get_current_user)):
    kind = kind.upper()
    if kind not in FILES:
        raise HTTPException(404, "Unknown app")
    data = None
    if body.data_base64:
        raw = body.data_base64.split(",", 1)[1] if body.data_base64.startswith("data:") else body.data_base64
        try:
            data = base64.b64decode(raw, validate=True)
        except binascii.Error:
            raise HTTPException(422, "The file could not be read")
        if not data.startswith(b"PK\x03\x04"):                      # an .apk is a zip file
            raise HTTPException(422, "This is not an Android .apk file")
    fp = (body.fingerprints or "").upper().replace(" ", "") or None
    return await db.call("SELECT api.set_app_download($1,$2,$3,$4,$5,$6,$7)", user.user_id, kind, FILES[kind], data,
                         body.version, body.package_name, fp)


@router.delete("/admin/apps/{kind}")
async def remove_app(kind: str, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.remove_app_download($1,$2)", user.user_id, kind.upper())


async def apk_response(kind: str) -> Response:
    row = await db.row("SELECT * FROM api.app_download_file($1)", kind)
    if not row:
        raise HTTPException(404, "This app is not available for download yet")
    return Response(row["data"], media_type="application/vnd.android.package-archive",
                    headers={"Content-Disposition": f'attachment; filename="{row["filename"]}"',
                             "Cache-Control": "no-cache", "X-Content-Type-Options": "nosniff"})
