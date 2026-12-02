"""Request bodies. Responses are passed through from the database as-is."""
from datetime import date
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field

PaymentMethod = Literal["CASH", "CARD", "JAZZCASH", "EASYPAISA", "BANK"]
IssueMode = Literal["DEPOSIT", "LOAN", "SOLD"]
CustomerType = Literal["WALK_IN", "HOME", "CORPORATE"]
StockState = Literal["FILLED", "EMPTY", "DAMAGED", "GOOD"]
Money = Decimal


# ---------- auth ----------
class LoginIn(BaseModel):
    username: str = Field(min_length=1, max_length=50)
    password: str = Field(min_length=1, max_length=200)


# ---------- customers ----------
class CustomerIn(BaseModel):
    full_name: str = Field(min_length=2, max_length=120)
    phone: str = Field(min_length=7, max_length=20)
    customer_type: CustomerType = "HOME"
    address_line: str | None = None
    area: str | None = None
    landmark: str | None = None
    credit_limit: Money = Field(default=Decimal(0), ge=0)
    price_list_id: int | None = None
    route_id: int | None = None
    alt_phone: str | None = None
    notes: str | None = None


class CustomerOpeningIn(BaseModel):
    balance: Money = Decimal(0)
    container_product_id: int | None = None
    bottles_held: int = Field(default=0, ge=0)
    deposit_held: Money = Field(default=Decimal(0), ge=0)


# ---------- sales ----------
class SaleLineIn(BaseModel):
    product_id: int
    qty: int = Field(gt=0)
    empties_returned: int = Field(default=0, ge=0)
    issue_mode: IssueMode | None = None
    discount: Money = Field(default=Decimal(0), ge=0)
    unit_price: Money | None = Field(default=None, ge=0, description="Override, manager only")


class PaymentIn(BaseModel):
    method: PaymentMethod
    amount: Money = Field(gt=0)
    reference: str | None = None


class SaleIn(BaseModel):
    customer_id: int | None = None
    lines: list[SaleLineIn] = Field(min_length=1, max_length=100)
    payments: list[PaymentIn] = Field(default_factory=list, max_length=5)
    discount: Money = Field(default=Decimal(0), ge=0)
    channel: Literal["COUNTER", "DELIVERY"] = "COUNTER"
    location_id: int | None = None
    notes: str | None = None


class VoidIn(BaseModel):
    reason: str = Field(min_length=3, max_length=300)


# ---------- payments & returns ----------
class AccountPaymentIn(BaseModel):
    customer_id: int
    amount: Money = Field(gt=0)
    method: PaymentMethod
    reference: str | None = None
    notes: str | None = None


class BottleReturnIn(BaseModel):
    customer_id: int
    container_product_id: int
    qty: int = Field(gt=0)
    damaged_qty: int = Field(default=0, ge=0)
    refund_method: Literal["NONE", "CASH", "ACCOUNT"] = "NONE"
    notes: str | None = None


# ---------- stock ----------
class RefillIn(BaseModel):
    container_product_id: int
    qty: int = Field(gt=0, le=100_000)
    notes: str | None = None


class StockItemIn(BaseModel):
    product_id: int
    qty: int = Field(gt=0)
    state: StockState | None = None


class StockReceiptIn(BaseModel):
    items: list[StockItemIn] = Field(min_length=1, max_length=200)
    reference: str | None = None
    notes: str | None = None


class StockAdjustIn(BaseModel):
    product_id: int
    state: StockState
    qty: int = Field(description="Signed for ADJUSTMENT/OPENING, positive for DAMAGE")
    reason: str = Field(min_length=3)
    type: Literal["ADJUSTMENT", "OPENING", "DAMAGE"] = "ADJUSTMENT"


# ---------- admin ----------
class BranchIn(BaseModel):
    code: str = Field(pattern=r"^[A-Za-z0-9]{2,8}$")
    name: str
    address: str | None = None
    phone: str | None = None
    default_price_list_id: int | None = None


class UserIn(BaseModel):
    username: str = Field(pattern=r"^[a-zA-Z0-9_.]{3,30}$")
    password: str = Field(min_length=8)
    full_name: str
    role: Literal["OWNER", "MANAGER", "CASHIER", "RIDER"]
    branch_ids: list[int] = Field(default_factory=list)
    phone: str | None = None


class ProductIn(BaseModel):
    sku: str
    name: str
    kind: Literal["WATER_RETURNABLE", "CONTAINER", "RETAIL", "MATERIAL"]
    base_price: Money = Field(ge=0)
    category_id: int | None = None
    container_product_id: int | None = None
    default_deposit: Money = Field(default=Decimal(0), ge=0)
    unit: str = "pcs"
    barcode: str | None = None
    is_active: bool = True


class PriceIn(BaseModel):
    price_list_id: int
    product_id: int
    unit_price: Money = Field(ge=0)
    deposit_amount: Money | None = Field(default=None, ge=0)


class DateRange(BaseModel):
    date_from: date
    date_to: date
