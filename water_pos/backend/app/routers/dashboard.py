from fastapi import APIRouter, Depends, Query

from .. import db
from ..security import CurrentUser, branch_user, get_current_user, require_perm, require_roles

router = APIRouter(tags=["dashboard"])


@router.get("/branches/{branch_id}/dashboard")
async def dashboard(branch_id: int, days: int = Query(30, ge=1, le=366), user: CurrentUser = Depends(branch_user)):
    """Figures and chart data for one branch. Expenses, profit, money owed and top customers
    are only filled in for owners and managers."""
    return await db.call("SELECT api.dashboard($1,$2,$3)", user.user_id, branch_id, days)


@router.get("/dashboard/branches")
async def branches(days: int = Query(30, ge=1, le=366),
                   user: CurrentUser = Depends(require_perm("dashboard.branches"))):
    return await db.call("SELECT api.branch_comparison($1,$2)", user.user_id, days)


@router.get("/me/dashboard")
async def rider(days: int = Query(7, ge=1, le=90), user: CurrentUser = Depends(require_roles("RIDER"))):
    return await db.call("SELECT api.rider_dashboard($1,$2)", user.user_id, days)
