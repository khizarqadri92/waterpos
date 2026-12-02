"""Request bodies. Responses are passed through from the database as-is."""
from datetime import date
from decimal import Decimal
from typing import Literal

from uuid import UUID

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
    device_token: str | None = Field(default=None, max_length=64)   # "trust this computer" token


class MfaLoginIn(BaseModel):
    challenge: UUID
    code: str = Field(min_length=6, max_length=12)
    trust_device: bool = False


class CodeIn(BaseModel):
    code: str = Field(min_length=6, max_length=12)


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
    amount_paid: Money | None = Field(default=None, ge=0, description="Also records a 'Stock purchases' expense")
    paid_from: Literal["CASH_DRAWER", "BANK", "OWNER"] = "CASH_DRAWER"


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


# ---------- deliveries ----------
class DeliveryLineIn(BaseModel):
    product_id: int
    qty: int = Field(gt=0)
    expected_empties: int | None = Field(default=None, ge=0)


class DeliveryOrderIn(BaseModel):
    customer_id: int
    lines: list[DeliveryLineIn] = Field(min_length=1, max_length=50)
    requested_date: date | None = None
    time_slot: str | None = Field(default=None, max_length=40)
    address_id: int | None = None
    notes: str | None = None
    no_delivery_charge: bool = False
    pickup_first: bool = False          # collect the empties first, refill, then deliver


class AssignIn(BaseModel):
    order_ids: list[int] = Field(min_length=1, max_length=500)
    rider_user_id: int | None = None          # null = unassign


class DeliveryCompleteIn(BaseModel):
    lines: list[SaleLineIn] = Field(min_length=1, max_length=50)
    payments: list[PaymentIn] = Field(default_factory=list, max_length=5)
    notes: str | None = None


class ReasonIn(BaseModel):
    reason: str = Field(min_length=3, max_length=300)


class RescheduleIn(BaseModel):
    requested_date: date


class RecurringIn(BaseModel):
    product_id: int
    qty: int = Field(ge=0)
    weekdays: list[int] = Field(default_factory=list, description="1=Mon .. 7=Sun")
    schedule_id: int | None = None
    is_active: bool = True
    address_id: int | None = None


class VehicleItemIn(BaseModel):
    product_id: int
    qty: int = Field(ge=0)
    state: Literal["FILLED", "EMPTY", "DAMAGED", "GOOD"] | None = None


class VehicleMoveIn(BaseModel):
    direction: Literal["LOAD", "UNLOAD"]
    items: list[VehicleItemIn] = Field(min_length=1, max_length=50)
    notes: str | None = None


class SettleIn(BaseModel):
    cash_counted: Money = Field(ge=0)
    notes: str | None = None


# ---------- settings ----------
class UserUpdateIn(BaseModel):
    full_name: str = Field(min_length=2)
    phone: str | None = None
    role: Literal["OWNER", "MANAGER", "CASHIER", "RIDER"]
    branch_ids: list[int] = Field(default_factory=list)
    is_active: bool = True


class PasswordResetIn(BaseModel):
    new_password: str = Field(min_length=8, max_length=200)


class PasswordChangeIn(BaseModel):
    old_password: str
    new_password: str = Field(min_length=8, max_length=200)


class BranchUpdateIn(BaseModel):
    name: str = Field(min_length=2)
    address: str | None = None
    phone: str | None = None
    default_price_list_id: int | None = None
    is_active: bool = True


class CategoryIn(BaseModel):
    name: str = Field(min_length=2, max_length=60)
    sort_order: int = 0


class PriceListIn(BaseModel):
    name: str = Field(min_length=2, max_length=60)


class MaterialItemIn(BaseModel):
    material_product_id: int
    qty_per_unit: int = Field(gt=0)


class MaterialsIn(BaseModel):
    items: list[MaterialItemIn] = Field(default_factory=list, max_length=20)


class CustomerUpdateIn(BaseModel):
    full_name: str = Field(min_length=2, max_length=120)
    phone: str = Field(min_length=7, max_length=20)
    alt_phone: str | None = None
    customer_type: CustomerType = "HOME"
    credit_limit: Money = Field(default=Decimal(0), ge=0)
    price_list_id: int | None = None
    route_id: int | None = None
    notes: str | None = None
    is_active: bool = True
    address_line: str | None = None
    area: str | None = None
    landmark: str | None = None


# ---------- transfers, expenses, closing ----------
ExpenseSource = Literal["CASH_DRAWER", "BANK", "OWNER"]


class TransferItemIn(BaseModel):
    product_id: int
    qty: int = Field(ge=0)
    state: StockState | None = None


class TransferIn(BaseModel):
    to_branch_id: int
    items: list[TransferItemIn] = Field(min_length=1, max_length=50)
    notes: str | None = None


class TransferReceiveItemIn(BaseModel):
    product_id: int
    state: StockState
    received_qty: int = Field(ge=0)


class TransferReceiveIn(BaseModel):
    items: list[TransferReceiveItemIn] | None = None     # omit = everything arrived
    notes: str | None = None


class ExpenseIn(BaseModel):
    category_id: int
    amount: Money = Field(gt=0)
    paid_from: ExpenseSource = "CASH_DRAWER"
    description: str | None = Field(default=None, max_length=300)
    business_date: date | None = None


class ExpenseCategoryIn(BaseModel):
    name: str = Field(min_length=2, max_length=60)
    is_active: bool = True


class CloseDayIn(BaseModel):
    business_date: date | None = None
    cash_counted: Money = Field(ge=0)
    cash_left: Money = Field(default=Decimal(0), ge=0)
    notes: str | None = None


# ---------- water products setup ----------
class BottleSizeIn(BaseModel):
    container_product_id: int | None = None          # null = new bottle size
    size_label: str = Field(min_length=1, max_length=20)
    refill_price: Money = Field(ge=0)
    deposit: Money = Field(default=Decimal(0), ge=0)
    empty_bottle_price: Money = Field(default=Decimal(0), ge=0)
    new_bottle_price: Money | None = Field(default=None, ge=0)   # null = not sold as new bottle + water
    min_stock: int = Field(default=0, ge=0)
    is_active: bool = True


class SimpleProductIn(BaseModel):
    product_id: int | None = None
    name: str = Field(min_length=2, max_length=80)
    kind: Literal["RETAIL", "MATERIAL"] = "RETAIL"
    category: str | None = Field(default=None, max_length=60)
    price: Money = Field(ge=0)
    unit: str = Field(default="pcs", max_length=20)
    min_stock: int = Field(default=0, ge=0)
    is_active: bool = True
    barcode: str | None = None


# ---------- access ----------
class AccessProfileIn(BaseModel):
    profile_id: int | None = None
    name: str = Field(min_length=2, max_length=60)
    description: str | None = Field(default=None, max_length=300)
    permissions: list[str] = Field(default_factory=list, max_length=200)


class UserAccessIn(BaseModel):
    profile_id: int | None = None
    extra: list[str] = Field(default_factory=list, max_length=200)
    removed: list[str] = Field(default_factory=list, max_length=200)


# ---------- monthly billing ----------
class GenerateBillsIn(BaseModel):
    period_from: date
    period_to: date
    scope: Literal["MONTHLY", "ALL", "CUSTOMER"] = "MONTHLY"
    customer_id: int | None = None
    due_days: int = Field(default=10, ge=0, le=90)


class BillPaymentIn(BaseModel):
    amount: Money = Field(gt=0)
    method: PaymentMethod
    reference: str | None = None


class BillingModeIn(BaseModel):
    mode: Literal["PAY_NOW", "CREDIT", "MONTHLY"]


class KhataIn(BaseModel):
    """PAY_NOW: pays every time. CREDIT: khata up to credit_limit. MONTHLY: khata, no limit, monthly bill."""
    mode: Literal["PAY_NOW", "CREDIT", "MONTHLY"]
    credit_limit: Money | None = Field(default=None, ge=0)


# ---------- company profile ----------
class CompanyIn(BaseModel):
    name: str = Field(min_length=2, max_length=100)
    legal_name: str | None = Field(default=None, max_length=150)
    tagline: str | None = Field(default=None, max_length=150)
    address: str | None = Field(default=None, max_length=300)
    city: str | None = Field(default=None, max_length=60)
    phone: str | None = Field(default=None, max_length=40)
    phone2: str | None = Field(default=None, max_length=40)
    email: str | None = Field(default=None, max_length=120)
    website: str | None = Field(default=None, max_length=150)
    ntn: str | None = Field(default=None, max_length=30)
    strn: str | None = Field(default=None, max_length=30)
    receipt_footer: str | None = Field(default=None, max_length=300)


class LogoIn(BaseModel):
    """data:image/png;base64,... (null removes the logo)"""
    data_url: str | None = Field(default=None, max_length=1_500_000)


class BranchDetailsIn(BaseModel):
    name: str = Field(min_length=2, max_length=80)
    address: str | None = Field(default=None, max_length=300)
    phone: str | None = Field(default=None, max_length=40)
    email: str | None = Field(default=None, max_length=120)
    receipt_footer: str | None = Field(default=None, max_length=300)



# ---------- theme and security ----------
class ThemeIn(BaseModel):
    theme: Literal["ocean", "aqua", "teal", "emerald", "indigo", "violet", "rose", "amber", "slate"]


class MfaPolicyIn(BaseModel):
    policy: Literal["OFF", "ADMINS", "STAFF", "ALL"]


class PriceListCustomersIn(BaseModel):
    price_list_id: int | None = None          # None = back to normal prices
    customer_ids: list[int] = Field(min_length=1, max_length=500)


# ---------- my profile ----------
class ProfileIn(BaseModel):
    full_name: str = Field(min_length=2, max_length=80)
    phone: str | None = Field(default=None, max_length=30)
    email: str | None = Field(default=None, max_length=120)


class PhotoIn(BaseModel):
    """data:image/jpeg;base64,... (null removes the photo)"""
    data_url: str | None = Field(default=None, max_length=750_000)


# ---------- home delivery from the counter ----------
class CounterDeliveryIn(BaseModel):
    customer_id: int
    lines: list[DeliveryLineIn] = Field(min_length=1, max_length=50)
    requested_date: date | None = None
    time_slot: str | None = Field(default=None, max_length=40)
    notes: str | None = Field(default=None, max_length=300)
    plan: Literal["COLLECT", "PAID", "KHATA"] = "COLLECT"   # rider collects / paid now / on khata
    payment: PaymentIn | None = None          # with PAID (rider collects anything left)
    no_delivery_charge: bool = False
    pickup_first: bool = False                # collect the empties first, refill, then deliver
    empties_now: int | None = Field(default=None, ge=0, le=500)   # customer handed the empties in at the counter
    address_id: int | None = None             # another of the customer's addresses (default otherwise)


class DeliveryChargesIn(BaseModel):
    fixed: Money = Field(default=Decimal(0), ge=0)        # per delivery
    per_bottle: Money = Field(default=Decimal(0), ge=0)   # per bottle of water delivered
    free_from: int | None = Field(default=None, ge=1)     # free when at least this many bottles
    active: bool = True
    new_bottle: Literal["CHARGE", "FREE_ORDER", "FREE_BOTTLES"] = "CHARGE"   # when the customer buys a bottle


class SettlePartIn(BaseModel):
    part: Literal["CASH", "DIGITAL", "COUNTER", "KHATA"]
    cash_counted: Money | None = Field(default=None, ge=0)     # CASH
    ids: list[int] | None = None                                # payments (DIGITAL) or orders (COUNTER, KHATA); none = all
    notes: str | None = Field(default=None, max_length=300)


class SettleOrdersIn(BaseModel):
    order_ids: list[int] = Field(default_factory=list, max_length=500)     # ticked deliveries (customers)
    payment_ids: list[int] = Field(default_factory=list, max_length=500)   # ticked other collections
    cash_counted: Money | None = Field(default=None, ge=0)
    notes: str | None = Field(default=None, max_length=300)


class PickupIn(BaseModel):
    qty: int = Field(ge=1, le=500)            # empty bottles collected from the customer
    notes: str | None = Field(default=None, max_length=300)


PrintSize = Literal["SMALL_80", "SMALL_58", "A4"]


class PrintLayoutIn(BaseModel):
    receipt_print: PrintSize = "SMALL_80"     # sale receipts
    bill_print: PrintSize = "A4"              # monthly bills and statements


class AddressIn(BaseModel):
    label: str = Field(default="Home", max_length=40)          # Home, Office, Shop...
    address_line: str = Field(min_length=2, max_length=200)
    area: str | None = Field(default=None, max_length=80)
    landmark: str | None = Field(default=None, max_length=120)
    latitude: float | None = Field(default=None, ge=-90, le=90)
    longitude: float | None = Field(default=None, ge=-180, le=180)
    make_default: bool = False


class OrderAddressIn(BaseModel):
    address_id: int


class CollectBottlesIn(BaseModel):
    qty: int = Field(ge=1, le=500)
    refund: Literal["ACCOUNT", "NONE"] = "ACCOUNT"     # deposit back to the customer's account, or keep holding it
    notes: str | None = Field(default=None, max_length=300)
