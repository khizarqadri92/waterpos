from fastapi import APIRouter, Depends

from .. import db
from ..schemas import LoginIn
from ..security import CurrentUser, create_token, get_current_user

router = APIRouter(prefix="/auth", tags=["auth"])


@router.post("/login")
async def login(body: LoginIn):
    """Password is checked inside PostgreSQL (bcrypt via pgcrypto)."""
    user = await db.call("SELECT api.login($1, $2)", body.username, body.password)
    token, expires_in = create_token(user)
    return {"access_token": token, "token_type": "bearer", "expires_in": expires_in, "user": user}


@router.get("/me")
async def me(user: CurrentUser = Depends(get_current_user)):
    return {"user_id": user.user_id, "role": user.role, "branch_ids": sorted(user.branch_ids)}
