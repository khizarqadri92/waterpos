"""
Authentication (JWT) and permissions.

The token only says WHO you are (user id). Your role, branches and permissions are
read from the database (api.my_access) and cached for a few seconds, so when the
super admin changes someone's access - or deactivates them - it takes effect almost
immediately, without signing in again. The database functions check the same
permissions again, so the API is never the only guard.
"""
import time
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

import jwt
from fastapi import Depends, HTTPException, Path, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from . import db
from .config import get_settings

bearer = HTTPBearer(auto_error=False)
ACCESS_TTL_SECONDS = 10
_access_cache: dict[int, tuple[float, dict]] = {}


def forget_access(user_id: int | None = None) -> None:
    """Drop cached permissions (after an access change)."""
    if user_id is None:
        _access_cache.clear()
    else:
        _access_cache.pop(user_id, None)


async def load_access(user_id: int) -> dict:
    hit = _access_cache.get(user_id)
    if hit and time.monotonic() - hit[0] < ACCESS_TTL_SECONDS:
        return hit[1]
    access = await db.call("SELECT api.my_access($1)", user_id)   # raises WP401 if inactive
    _access_cache[user_id] = (time.monotonic(), access)
    return access


@dataclass(frozen=True)
class CurrentUser:
    user_id: int
    role: str
    branch_ids: frozenset[int]
    perms: frozenset[str] = field(default_factory=frozenset)

    @property
    def is_superadmin(self) -> bool:
        return self.role == "OWNER"

    def can_access(self, branch_id: int) -> bool:
        return self.is_superadmin or branch_id in self.branch_ids

    def can(self, *codes: str) -> bool:
        return self.is_superadmin or any(c in self.perms for c in codes)


def create_token(user: dict) -> tuple[str, int]:
    s = get_settings()
    expires = datetime.now(timezone.utc) + timedelta(minutes=s.jwt_expire_minutes)
    payload = {"sub": str(user["user_id"]), "exp": expires}
    return jwt.encode(payload, s.jwt_secret, algorithm=s.jwt_algorithm), s.jwt_expire_minutes * 60


async def get_current_user(creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> CurrentUser:
    if creds is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not authenticated", {"WWW-Authenticate": "Bearer"})
    s = get_settings()
    try:
        p = jwt.decode(creds.credentials, s.jwt_secret, algorithms=[s.jwt_algorithm])
    except jwt.ExpiredSignatureError:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Session expired, please log in again")
    except jwt.InvalidTokenError:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    if p.get("typ") == "customer":                     # a customer-app session never works on staff screens
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    a = await load_access(int(p["sub"]))
    return CurrentUser(user_id=a["user_id"], role=a["role"],
                       branch_ids=frozenset(b["branch_id"] for b in a["branches"]),
                       perms=frozenset(a["permissions"]))


def _deny(codes: tuple[str, ...]):
    raise HTTPException(status.HTTP_403_FORBIDDEN, "You do not have permission to do this")


def branch_user(branch_id: int = Path(..., gt=0), user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
    """For /branches/{branch_id}/... routes: the user must work in that branch."""
    if not user.can_access(branch_id):
        raise HTTPException(status.HTTP_403_FORBIDDEN, f"No access to branch {branch_id}")
    return user


def require_perm(*codes: str):
    """User must have at least one of these permissions."""
    def checker(user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
        if not user.can(*codes):
            _deny(codes)
        return user
    return checker


def branch_perm(*codes: str):
    """Branch access + at least one of these permissions."""
    def checker(user: CurrentUser = Depends(branch_user)) -> CurrentUser:
        if not user.can(*codes):
            _deny(codes)
        return user
    return checker


def require_roles(*roles: str):
    """Only for user TYPES that change behaviour (super admin, rider) - everything else uses permissions."""
    def checker(user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
        if user.role not in roles:
            raise HTTPException(status.HTTP_403_FORBIDDEN, "This is not available for your account")
        return user
    return checker


superadmin = require_roles("OWNER")


# ---------------- customer app sessions (the shop's own customers) ----------------
CUSTOMER_TTL_DAYS = 60


@dataclass(frozen=True)
class CurrentCustomer:
    customer_id: int
    branch_id: int


def create_customer_token(customer_id: int, branch_id: int) -> tuple[str, int]:
    s = get_settings()
    expires = datetime.now(timezone.utc) + timedelta(days=CUSTOMER_TTL_DAYS)
    payload = {"sub": f"c{customer_id}", "typ": "customer", "cid": customer_id, "bid": branch_id, "exp": expires}
    return jwt.encode(payload, s.jwt_secret, algorithm=s.jwt_algorithm), CUSTOMER_TTL_DAYS * 86400


async def get_current_customer(creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> CurrentCustomer:
    if creds is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not signed in", {"WWW-Authenticate": "Bearer"})
    s = get_settings()
    try:
        p = jwt.decode(creds.credentials, s.jwt_secret, algorithms=[s.jwt_algorithm])
    except jwt.ExpiredSignatureError:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Please sign in again")
    except jwt.InvalidTokenError:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid session")
    if p.get("typ") != "customer":
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid session")
    return CurrentCustomer(customer_id=int(p["cid"]), branch_id=int(p["bid"]))
