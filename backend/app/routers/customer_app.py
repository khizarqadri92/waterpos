"""The shop's own customers: their app (sign in with mobile + PIN, order, see account),
and the staff side (give app access, handle the requests)."""
import time
from collections import defaultdict

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field

from .. import db
from ..security import (CurrentCustomer, CurrentUser, branch_user, create_customer_token,
                        get_current_customer, get_current_user)
from .auth import client_ip

router = APIRouter(tags=["customer app"])

_failures: dict[tuple[str, str], list[float]] = defaultdict(list)
MAX_FAILURES, WINDOW = 6, 15 * 60


class CustomerLoginIn(BaseModel):
    phone: str = Field(min_length=7, max_length=20)
    pin: str = Field(min_length=4, max_length=8)


class RequestLine(BaseModel):
    product_id: int
    qty: int = Field(ge=1, le=100)


class CustomerRequestIn(BaseModel):
    kind: str = Field(pattern="^(REFILL|BOTTLE_PICKUP|COMPLAINT|MESSAGE)$")
    lines: list[RequestLine] = []
    address_id: int | None = None
    wanted_date: str | None = None
    time_slot: str | None = Field(default=None, max_length=30)
    empties: str | None = Field(default=None, pattern="^(AT_DOOR|NONE)$")
    pay: str | None = Field(default=None, pattern="^(ON_DELIVERY|KHATA)$")
    bottles: int | None = Field(default=None, ge=1, le=100)
    notes: str | None = Field(default=None, max_length=500)


class PinChangeIn(BaseModel):
    old_pin: str
    new_pin: str = Field(pattern=r"^\d{4,8}$")


class ReplyIn(BaseModel):
    reply: str | None = Field(default=None, max_length=300)


# ---------------- the customer's app ----------------
@router.post("/customer/login")
async def customer_login(body: CustomerLoginIn, request: Request):
    key = ("".join(ch for ch in body.phone if ch.isdigit()), client_ip(request))
    now = time.monotonic()
    _failures[key] = [t for t in _failures[key] if now - t < WINDOW]
    if len(_failures[key]) >= MAX_FAILURES:
        raise HTTPException(429, "Too many wrong PINs. Try again in 15 minutes, or ask the shop for a new PIN.")
    try:
        c = await db.call("SELECT api.customer_login($1,$2)", body.phone, body.pin)
    except asyncpg.PostgresError as e:
        if e.sqlstate == "WP401":
            _failures[key].append(now)
        raise
    _failures.pop(key, None)
    token, expires_in = create_customer_token(c["customer_id"], c["branch_id"])
    return {"access_token": token, "token_type": "bearer", "expires_in": expires_in, "customer": c}


@router.get("/customer/home")
async def customer_home(me: CurrentCustomer = Depends(get_current_customer)):
    return await db.call("SELECT api.customer_home($1)", me.customer_id)


@router.post("/customer/requests", status_code=201)
async def customer_request(body: CustomerRequestIn, me: CurrentCustomer = Depends(get_current_customer)):
    return await db.call("SELECT api.customer_create_request($1,$2)", me.customer_id, body.model_dump(exclude_none=True))


@router.post("/customer/requests/{request_id}/cancel", status_code=204)
async def customer_cancel(request_id: int, me: CurrentCustomer = Depends(get_current_customer)):
    await db.call("SELECT api.customer_cancel_request($1,$2)", me.customer_id, request_id)


@router.post("/customer/pin", status_code=204)
async def customer_pin(body: PinChangeIn, me: CurrentCustomer = Depends(get_current_customer)):
    await db.call("SELECT api.customer_change_pin($1,$2,$3)", me.customer_id, body.old_pin, body.new_pin)


# ---------------- staff ----------------
@router.get("/branches/{branch_id}/customer-requests")
async def staff_requests(branch_id: int, all: bool = False, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.customer_requests($1,$2,$3)", user.user_id, branch_id, not all)


@router.post("/customer-requests/{request_id}/accept")
async def staff_accept(request_id: int, body: ReplyIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.accept_customer_request($1,$2,$3)", user.user_id, request_id, body.reply)


@router.post("/customer-requests/{request_id}/reject", status_code=204)
async def staff_reject(request_id: int, body: ReplyIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.reject_customer_request($1,$2,$3)", user.user_id, request_id, body.reply)


@router.get("/customers/{customer_id}/app-access")
async def app_access_status(customer_id: int, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.customer_app_status($1,$2)", user.user_id, customer_id)


@router.post("/customers/{customer_id}/app-access")
async def app_access_give(customer_id: int, user: CurrentUser = Depends(get_current_user)):
    """Gives (or resets) app access; the new PIN is shown once."""
    return await db.call("SELECT api.set_customer_app_access($1,$2)", user.user_id, customer_id)


@router.delete("/customers/{customer_id}/app-access", status_code=204)
async def app_access_off(customer_id: int, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.disable_customer_app_access($1,$2)", user.user_id, customer_id)


@router.post("/customer/notifications/read", status_code=204)
async def customer_notifications_read(me: CurrentCustomer = Depends(get_current_customer)):
    await db.call("SELECT api.customer_notifications_read($1)", me.customer_id)


# ---------------- bills and paying them ----------------
class ClaimIn(BaseModel):
    bill_id: int | None = None
    method: str = Field(pattern="^(CASH|JAZZCASH|EASYPAISA|BANK)$")
    amount: float = Field(gt=0, le=1_000_000)
    reference: str | None = Field(default=None, max_length=60)
    note: str | None = Field(default=None, max_length=300)


class ConfirmIn(BaseModel):
    amount: float | None = Field(default=None, gt=0, le=1_000_000)


@router.get("/customer/bills/{bill_id}")
async def customer_bill(bill_id: int, me: CurrentCustomer = Depends(get_current_customer)):
    return await db.call("SELECT api.customer_get_bill($1,$2)", me.customer_id, bill_id)


@router.post("/customer/payments", status_code=201)
async def customer_claim(body: ClaimIn, me: CurrentCustomer = Depends(get_current_customer)):
    return await db.call("SELECT api.customer_claim_payment($1,$2)", me.customer_id, body.model_dump(exclude_none=True))


@router.post("/customer/payments/{claim_id}/cancel", status_code=204)
async def customer_claim_cancel(claim_id: int, me: CurrentCustomer = Depends(get_current_customer)):
    await db.call("SELECT api.customer_cancel_claim($1,$2)", me.customer_id, claim_id)


@router.get("/branches/{branch_id}/payment-claims")
async def staff_claims(branch_id: int, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.payment_claims($1,$2)", user.user_id, branch_id)


@router.post("/payment-claims/{claim_id}/confirm")
async def staff_confirm_claim(claim_id: int, body: ConfirmIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.confirm_payment_claim($1,$2,$3)", user.user_id, claim_id, body.amount)


@router.post("/payment-claims/{claim_id}/reject", status_code=204)
async def staff_reject_claim(claim_id: int, body: ReplyIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.reject_payment_claim($1,$2,$3)", user.user_id, claim_id, body.reply)


@router.get("/company/payment-accounts")
async def get_pay_accounts(user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.get_payment_accounts($1)", user.user_id)


@router.put("/company/payment-accounts")
async def set_pay_accounts(body: dict, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.set_payment_accounts($1,$2)", user.user_id, body)


# ---------------- the customer's own profile ----------------
class CustomerProfileIn(BaseModel):
    full_name: str = Field(min_length=2, max_length=80)
    alt_phone: str | None = Field(default=None, max_length=20)
    address_line: str | None = Field(default=None, max_length=200)
    area: str | None = Field(default=None, max_length=80)
    landmark: str | None = Field(default=None, max_length=120)


@router.get("/customer/profile")
async def customer_profile(me: CurrentCustomer = Depends(get_current_customer)):
    return await db.call("SELECT api.customer_profile($1)", me.customer_id)


@router.put("/customer/profile")
async def customer_profile_save(body: CustomerProfileIn, me: CurrentCustomer = Depends(get_current_customer)):
    return await db.call("SELECT api.customer_update_profile($1,$2)", me.customer_id, body.model_dump())
