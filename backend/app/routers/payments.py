from uuid import UUID

from fastapi import APIRouter, Depends, Header

from .. import db
from ..schemas import AccountPaymentIn, BottleReturnIn
from ..security import CurrentUser, branch_user

router = APIRouter(tags=["payments"])


@router.post("/branches/{branch_id}/payments", status_code=201)
async def receive_payment(branch_id: int, body: AccountPaymentIn,
                          idempotency_key: UUID = Header(..., alias="Idempotency-Key"),
                          user: CurrentUser = Depends(branch_user)):
    """Customer pays against their account (khata), not tied to a sale."""
    return await db.call("SELECT api.receive_payment($1,$2,$3,$4,$5,$6,$7,$8)",
                         user.user_id, branch_id, body.customer_id, body.amount, body.method,
                         idempotency_key, body.reference, body.notes)


@router.post("/branches/{branch_id}/bottle-returns", status_code=201)
async def return_bottles(branch_id: int, body: BottleReturnIn,
                         idempotency_key: UUID = Header(..., alias="Idempotency-Key"),
                         user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.return_bottles($1,$2,$3,$4,$5,$6,$7,$8,$9)",
                         user.user_id, branch_id, body.customer_id, body.container_product_id,
                         body.qty, body.damaged_qty, body.refund_method, idempotency_key, body.notes)
