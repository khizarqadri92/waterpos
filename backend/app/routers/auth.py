import time
from collections import defaultdict

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Request

from .. import db
from ..config import get_settings
from ..schemas import CodeIn, LoginIn, MfaLoginIn, PasswordChangeIn
from ..security import CurrentUser, create_token, get_current_user, load_access

router = APIRouter(prefix="/auth", tags=["auth"])


def client_ip(request: Request) -> str:
    """The caller's address. Behind the Cloudflare tunnel every request arrives from this computer,
    so the real address is taken from Cloudflare's header (only trusted when the request is local)."""
    host = request.client.host if request.client else "?"
    if host in ("127.0.0.1", "::1"):
        cf = request.headers.get("cf-connecting-ip")
        if cf:
            return cf.strip()
    return host


# Failed logins per (username, ip): timestamps. In memory: fine for one server process.
_failures: dict[tuple[str, str], list[float]] = defaultdict(list)


def _recent(key: tuple[str, str], window: float) -> list[float]:
    now = time.monotonic()
    _failures[key] = [t for t in _failures[key] if now - t < window]
    return _failures[key]


@router.post("/login")
async def login(body: LoginIn, request: Request):
    """Password is checked inside PostgreSQL (bcrypt via pgcrypto).
    Too many wrong passwords for one username from one computer locks it for a while."""
    s = get_settings()
    key = (body.username.strip().lower(), client_ip(request))
    window = s.login_lockout_minutes * 60
    if len(_recent(key, window)) >= s.login_max_failures:
        raise HTTPException(429, f"Too many wrong passwords. Try again in {s.login_lockout_minutes} minutes.")
    try:
        user = await db.call("SELECT api.login($1, $2, $3)", body.username, body.password, body.device_token)
    except asyncpg.PostgresError as e:
        if e.sqlstate == "WP401":
            _failures[key].append(time.monotonic())
        raise
    _failures.pop(key, None)
    if "mfa" in user:
        # password was right; a code from the authenticator app is still needed (or must be set up)
        return {"mfa_required": user.pop("mfa"), **user}
    return _session(user)


def _session(user: dict) -> dict:
    extra = {k: user.pop(k) for k in ("recovery_codes", "device_token", "recovery_codes_low") if k in user}
    token, expires_in = create_token(user)
    return {"access_token": token, "token_type": "bearer", "expires_in": expires_in, "user": user, **extra}


@router.post("/login/mfa")
async def login_mfa(body: MfaLoginIn):
    """Second step: the 6-digit code (or a recovery code). A challenge allows 5 tries and lasts 5 minutes."""
    result = await db.call("SELECT api.login_mfa($1, $2, $3)", body.challenge, body.code, body.trust_device)
    if "error" in result:
        if result["error"] == "TOO_MANY":
            raise HTTPException(401, "Too many wrong codes. Please sign in again.")
        left = result["attempts_left"]
        raise HTTPException(401, f"That code is not right. {left} {'try' if left == 1 else 'tries'} left.")
    return _session(result)


# ---------- my two-step sign-in ----------
@router.get("/mfa")
async def mfa_status(user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.mfa_status($1)", user.user_id)


@router.post("/mfa/setup")
async def mfa_setup(user: CurrentUser = Depends(get_current_user)):
    """A new secret for the authenticator app. Nothing changes until it is confirmed with a code."""
    return await db.call("SELECT api.mfa_begin_setup($1)", user.user_id)


@router.post("/mfa/confirm")
async def mfa_confirm(body: CodeIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.mfa_confirm_setup($1,$2)", user.user_id, body.code)


@router.post("/mfa/disable", status_code=204)
async def mfa_disable(body: CodeIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.mfa_disable($1,$2)", user.user_id, body.code)


@router.post("/mfa/recovery-codes")
async def mfa_recovery_codes(body: CodeIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.mfa_new_recovery_codes($1,$2)", user.user_id, body.code)


@router.delete("/mfa/devices")
async def mfa_forget_devices(user: CurrentUser = Depends(get_current_user)):
    return {"forgotten": await db.call("SELECT api.mfa_forget_devices($1)", user.user_id)}


@router.get("/me")
async def me(user: CurrentUser = Depends(get_current_user)):
    """Fresh role, branches and permissions (the screens call this regularly)."""
    return await load_access(user.user_id)


@router.post("/password", status_code=204)
async def change_password(body: PasswordChangeIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.change_own_password($1,$2,$3)", user.user_id, body.old_password, body.new_password)



@router.get("/my-branches")
async def my_branches(user: CurrentUser = Depends(get_current_user)):
    """Branches this person can open, with today's figures when they may see them."""
    return await db.call("SELECT api.my_branches_today($1)", user.user_id)
