"""
JWT auth. The token carries user_id, role and allowed branch ids.
The database re-checks the user (active? role? branch?) on EVERY call,
so deactivating a user in the DB takes effect immediately.
"""
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

import jwt
from fastapi import Depends, HTTPException, Path, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .config import get_settings

bearer = HTTPBearer(auto_error=False)


@dataclass(frozen=True)
class CurrentUser:
    user_id: int
    role: str
    branch_ids: frozenset[int]

    def can_access(self, branch_id: int) -> bool:
        return self.role == "OWNER" or branch_id in self.branch_ids


def create_token(user: dict) -> tuple[str, int]:
    s = get_settings()
    expires = datetime.now(timezone.utc) + timedelta(minutes=s.jwt_expire_minutes)
    payload = {
        "sub": str(user["user_id"]),
        "role": user["role"],
        "branches": [b["branch_id"] for b in user["branches"]],
        "exp": expires,
    }
    return jwt.encode(payload, s.jwt_secret, algorithm=s.jwt_algorithm), s.jwt_expire_minutes * 60


def get_current_user(creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> CurrentUser:
    if creds is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not authenticated", {"WWW-Authenticate": "Bearer"})
    s = get_settings()
    try:
        p = jwt.decode(creds.credentials, s.jwt_secret, algorithms=[s.jwt_algorithm])
    except jwt.ExpiredSignatureError:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Session expired, please log in again")
    except jwt.InvalidTokenError:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    return CurrentUser(user_id=int(p["sub"]), role=p["role"], branch_ids=frozenset(p.get("branches", [])))


def branch_user(branch_id: int = Path(..., gt=0), user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
    """For /branches/{branch_id}/... routes: fail fast before touching the DB.
    Needed above all for VIEWS, which do not check branch access themselves."""
    if not user.can_access(branch_id):
        raise HTTPException(status.HTTP_403_FORBIDDEN, f"No access to branch {branch_id}")
    return user


def require_roles(*roles: str):
    def checker(user: CurrentUser = Depends(get_current_user)) -> CurrentUser:
        if user.role not in roles:
            raise HTTPException(status.HTTP_403_FORBIDDEN, f"Role {user.role} cannot do this")
        return user
    return checker
