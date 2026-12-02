from datetime import date
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query

from .. import db
from ..schemas import (AssignIn, DeliveryCompleteIn, DeliveryOrderIn, ReasonIn, RecurringIn,
                       RescheduleIn, SettleIn, VehicleMoveIn)
from ..security import CurrentUser, branch_perm, branch_user, get_current_user, require_perm

router = APIRouter(tags=["deliveries"])


# ---------------- orders ----------------
@router.get("/branches/{branch_id}/deliveries")
async def list_deliveries(branch_id: int,
                          requested_date: date | None = Query(None, description="Defaults to today"),
                          status: str | None = Query(None, pattern="^(PENDING|ASSIGNED|DELIVERED|FAILED|CANCELLED)$"),
                          rider_user_id: int | None = None,
                          user: CurrentUser = Depends(branch_user)):
    # riders only ever see their own orders; everyone else needs permission to see deliveries
    if user.role == "RIDER":
        rider_user_id = user.user_id
    elif not user.can("deliveries.view"):
        raise HTTPException(403, "You do not have permission to see deliveries")
    return await db.rows(
        "SELECT * FROM api.v_delivery_orders WHERE branch_id = $1 "
        "AND requested_date = COALESCE($2, current_date) "
        "AND ($3::text IS NULL OR status::text = $3) AND ($4::int IS NULL OR rider_user_id = $4) "
        "ORDER BY CASE status WHEN 'ASSIGNED' THEN 0 WHEN 'PENDING' THEN 1 WHEN 'FAILED' THEN 2 "
        "WHEN 'DELIVERED' THEN 3 ELSE 4 END, (address_line IS NULL), area NULLS LAST, order_id",
        branch_id, requested_date, status, rider_user_id)


@router.post("/branches/{branch_id}/deliveries", status_code=201)
async def create_delivery(branch_id: int, body: DeliveryOrderIn, user: CurrentUser = Depends(branch_user)):
    lines = [l.model_dump(mode="json", exclude_none=True) for l in body.lines]
    order = await db.call("SELECT api.create_delivery_order($1,$2,$3,$4,$5,$6,$7,$8)",
                          user.user_id, branch_id, body.customer_id, lines,
                          body.requested_date or date.today(), body.time_slot, body.address_id, body.notes)
    if body.no_delivery_charge:
        await db.call("SELECT api.set_order_fee_waived($1,$2,true)", user.user_id, order["order_id"])
    if body.pickup_first:
        await db.call("SELECT api.set_order_pickup_first($1,$2,true)", user.user_id, order["order_id"])
    return order


@router.post("/branches/{branch_id}/deliveries/generate")
async def generate(branch_id: int, for_date: date | None = None, user: CurrentUser = Depends(branch_user)):
    """Create the day's orders for regular customers. Safe to press more than once."""
    return await db.call("SELECT api.generate_recurring_orders($1,$2,$3)",
                         user.user_id, branch_id, for_date or date.today())


@router.post("/branches/{branch_id}/deliveries/assign")
async def assign(branch_id: int, body: AssignIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.assign_deliveries($1,$2,$3,$4)",
                         user.user_id, branch_id, body.order_ids, body.rider_user_id)


async def _order(order_id: int, user: CurrentUser) -> dict:
    o = await db.row("SELECT * FROM api.v_delivery_orders WHERE order_id = $1", order_id)
    if o is None or not user.can_access(o["branch_id"]) or (
            user.role == "RIDER" and o["rider_user_id"] != user.user_id):
        raise HTTPException(404, "Delivery order not found")
    if user.role != "RIDER" and not user.can("deliveries.view"):
        raise HTTPException(403, "You do not have permission to see deliveries")
    return o


@router.get("/deliveries/{order_id}")
async def get_delivery(order_id: int, user: CurrentUser = Depends(get_current_user)):
    return await _order(order_id, user)


@router.post("/deliveries/{order_id}/complete")
async def complete(order_id: int, body: DeliveryCompleteIn,
                   idempotency_key: UUID = Header(..., alias="Idempotency-Key"),
                   user: CurrentUser = Depends(get_current_user)):
    await _order(order_id, user)
    lines = [l.model_dump(mode="json", exclude_none=True) for l in body.lines]
    payments = [p.model_dump(mode="json", exclude_none=True) for p in body.payments]
    return await db.call("SELECT api.complete_delivery($1,$2,$3,$4,$5,$6)",
                         user.user_id, order_id, idempotency_key, lines, payments, body.notes)


@router.post("/deliveries/{order_id}/fail")
async def fail(order_id: int, body: ReasonIn, user: CurrentUser = Depends(get_current_user)):
    await _order(order_id, user)
    return await db.call("SELECT api.fail_delivery($1,$2,$3)", user.user_id, order_id, body.reason)


@router.post("/deliveries/{order_id}/cancel")
async def cancel(order_id: int, body: ReasonIn, user: CurrentUser = Depends(get_current_user)):
    await _order(order_id, user)
    return await db.call("SELECT api.cancel_delivery($1,$2,$3)", user.user_id, order_id, body.reason)


@router.post("/deliveries/{order_id}/reschedule")
async def reschedule(order_id: int, body: RescheduleIn, user: CurrentUser = Depends(get_current_user)):
    await _order(order_id, user)
    return await db.call("SELECT api.reschedule_delivery($1,$2,$3)", user.user_id, order_id, body.requested_date)


# ---------------- regular customers ----------------
@router.get("/customers/{customer_id}/recurring")
async def list_recurring(customer_id: int, _: CurrentUser = Depends(require_perm("deliveries.recurring", "customers.view"))):
    return await db.rows("SELECT * FROM api.v_recurring_orders WHERE customer_id = $1 "
                         "ORDER BY is_active DESC, schedule_id", customer_id)


@router.put("/customers/{customer_id}/recurring")
async def set_recurring(customer_id: int, body: RecurringIn, user: CurrentUser = Depends(get_current_user)):
    schedule_id = await db.call("SELECT api.set_recurring_order($1,$2,$3,$4,$5,$6,$7,$8)",
                                user.user_id, customer_id, body.product_id, body.qty, body.weekdays,
                                body.schedule_id, body.is_active, body.address_id)
    return {"schedule_id": schedule_id}


# ---------------- riders ----------------
@router.get("/branches/{branch_id}/riders")
async def riders(branch_id: int, user: CurrentUser = Depends(branch_user)):
    sql = "SELECT * FROM api.v_riders WHERE branch_id = $1"
    args = [branch_id]
    if user.role != "RIDER" and not user.can("deliveries.view", "riders.vehicle", "riders.settle"):
        raise HTTPException(403, "You do not have permission to see riders")
    if user.role == "RIDER":
        sql += " AND rider_user_id = $2"
        args.append(user.user_id)
    return await db.rows(sql + " ORDER BY rider_name", *args)


@router.get("/branches/{branch_id}/riders/{rider_user_id}/vehicle")
async def vehicle(branch_id: int, rider_user_id: int, user: CurrentUser = Depends(branch_perm("deliveries.view", "riders.vehicle"))):
    if user.role == "RIDER" and rider_user_id != user.user_id:
        raise HTTPException(403, "You can only see your own vehicle")
    return await db.rows("SELECT * FROM api.v_vehicle_stock WHERE branch_id = $1 AND rider_user_id = $2 "
                         "ORDER BY kind, product_name, stock_state", branch_id, rider_user_id)


@router.post("/branches/{branch_id}/riders/{rider_user_id}/vehicle")
async def move_vehicle(branch_id: int, rider_user_id: int, body: VehicleMoveIn,
                       user: CurrentUser = Depends(branch_user)):
    items = [i.model_dump(mode="json", exclude_none=True) for i in body.items]
    return await db.call("SELECT api.move_vehicle_stock($1,$2,$3,$4,$5,$6)",
                         user.user_id, branch_id, rider_user_id, body.direction, items, body.notes)


@router.post("/branches/{branch_id}/riders/{rider_user_id}/settle")
async def settle(branch_id: int, rider_user_id: int, body: SettleIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.settle_rider($1,$2,$3,$4,$5)",
                         user.user_id, branch_id, rider_user_id, body.cash_counted, body.notes)


@router.get("/branches/{branch_id}/rider-settlements")
async def settlements(branch_id: int, business_date: date | None = None, _: CurrentUser = Depends(branch_perm("riders.settle", "reports.view"))):
    return await db.rows("SELECT * FROM api.v_rider_settlements WHERE branch_id = $1 "
                         "AND business_date = COALESCE($2, current_date) ORDER BY settlement_id DESC",
                         branch_id, business_date)


# ---------------- home delivery from the counter ----------------


from ..schemas import CounterDeliveryIn, DeliveryChargesIn  # noqa: E402


@router.get("/branches/{branch_id}/delivery-charge")
async def delivery_charge(branch_id: int, customer_id: int | None = None, user: CurrentUser = Depends(branch_user)):
    """Is a home delivery charge on, per order or per bottle, and its price for this customer."""
    return await db.call("SELECT api.delivery_charge($1,$2,$3)", user.user_id, branch_id, customer_id)


@router.post("/branches/{branch_id}/delivery-orders/counter", status_code=201)
async def counter_delivery(branch_id: int, body: CounterDeliveryIn,
                           idempotency_key: UUID = Header(..., alias="Idempotency-Key"),
                           user: CurrentUser = Depends(branch_user)):
    order = await db.call("SELECT api.place_delivery_order($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)", user.user_id, branch_id,
                          body.customer_id, [l.model_dump(exclude_none=True) for l in body.lines],
                          body.requested_date or date.today(), body.time_slot, body.notes, body.plan,
                          body.payment.model_dump(mode="json") if body.payment else None, body.no_delivery_charge,
                          idempotency_key)
    if body.address_id and not order.get("replayed"):
        await db.call("SELECT api.set_delivery_order_address($1,$2,$3)", user.user_id, order["order_id"], body.address_id)
    if (body.pickup_first or body.empties_now) and not order.get("replayed"):
        await db.call("SELECT api.set_order_pickup_first($1,$2,true)", user.user_id, order["order_id"])
        if body.empties_now:
            # empties received at the counter: into the shop now; the order waits to be refilled and sent
            await db.call("SELECT api.pickup_empties($1,$2,$3,$4)", user.user_id, order["order_id"], body.empties_now,
                          "Empties given at the counter")
    return order


@router.put("/admin/delivery-charges")
async def set_delivery_charges(body: DeliveryChargesIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.set_delivery_charges($1,$2,$3,$4,$5,$6)", user.user_id, body.fixed, body.per_bottle,
                         body.free_from, body.active, body.new_bottle)


@router.put("/deliveries/{order_id}/delivery-charge", status_code=204)
async def set_order_fee(order_id: int, waived: bool = True, user: CurrentUser = Depends(get_current_user)):
    """No delivery charge for this order (or charge it again)."""
    await db.call("SELECT api.set_order_fee_waived($1,$2,$3)", user.user_id, order_id, waived)


# ---------------- rider settlement breakdown ----------------
@router.get("/branches/{branch_id}/riders/{rider_user_id}/settlement-preview")
async def settlement_preview(branch_id: int, rider_user_id: int, user: CurrentUser = Depends(branch_user)):
    """Per delivery: paid at counter, collected by the rider (cash / digital), on khata; and the cash to hand in."""
    return await db.call("SELECT api.rider_settlement_preview($1,$2,$3)", user.user_id, branch_id, rider_user_id)


@router.get("/rider-settlements/{settlement_id}")
async def get_settlement(settlement_id: int, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.get_rider_settlement($1,$2)", user.user_id, settlement_id)


from ..schemas import SettlePartIn  # noqa: E402


@router.post("/branches/{branch_id}/riders/{rider_user_id}/settle-part")
async def settle_part(branch_id: int, rider_user_id: int, body: SettlePartIn, user: CurrentUser = Depends(branch_user)):
    """Settle one part: count the cash, confirm digital payments, counter-paid orders or khata orders."""
    return await db.call("SELECT api.settle_rider_part($1,$2,$3,$4,$5,$6,$7)", user.user_id, branch_id, rider_user_id,
                         body.part, body.cash_counted, body.ids, body.notes)


from ..schemas import SettleOrdersIn  # noqa: E402


@router.post("/branches/{branch_id}/riders/{rider_user_id}/settle-orders")
async def settle_orders(branch_id: int, rider_user_id: int, body: SettleOrdersIn, user: CurrentUser = Depends(branch_user)):
    """Settle the ticked customers: their cash and digital payments, counter-paid and khata amounts."""
    return await db.call("SELECT api.settle_rider_orders($1,$2,$3,$4,$5,$6,$7)", user.user_id, branch_id, rider_user_id,
                         body.order_ids, body.payment_ids, body.cash_counted, body.notes)



from ..schemas import PickupIn  # noqa: E402


@router.post("/deliveries/{order_id}/pickup")
async def pickup_empties(order_id: int, body: PickupIn, user: CurrentUser = Depends(get_current_user)):
    """Collect-first orders: the empties picked up from the customer (onto the rider's vehicle)."""
    return await db.call("SELECT api.pickup_empties($1,$2,$3,$4)", user.user_id, order_id, body.qty, body.notes)



# ---------------- customer addresses ----------------
from ..schemas import AddressIn, OrderAddressIn  # noqa: E402


@router.get("/customers/{customer_id}/addresses")
async def customer_addresses(customer_id: int, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.customer_addresses($1,$2)", user.user_id, customer_id)


@router.post("/customers/{customer_id}/addresses", status_code=201)
async def add_address(customer_id: int, body: AddressIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.save_customer_address($1,$2,NULL,$3,$4,$5,$6,$7,$8,$9)", user.user_id, customer_id,
                         body.label, body.address_line, body.area, body.landmark, body.latitude, body.longitude, body.make_default)


@router.put("/customers/{customer_id}/addresses/{address_id}")
async def update_address(customer_id: int, address_id: int, body: AddressIn, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.save_customer_address($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)", user.user_id, customer_id, address_id,
                         body.label, body.address_line, body.area, body.landmark, body.latitude, body.longitude, body.make_default)


@router.post("/addresses/{address_id}/default")
async def set_default_address(address_id: int, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.set_default_address($1,$2)", user.user_id, address_id)


@router.delete("/addresses/{address_id}")
async def delete_address(address_id: int, user: CurrentUser = Depends(get_current_user)):
    return await db.call("SELECT api.delete_customer_address($1,$2)", user.user_id, address_id)


@router.put("/deliveries/{order_id}/address", status_code=204)
async def set_order_address(order_id: int, body: OrderAddressIn, user: CurrentUser = Depends(get_current_user)):
    await db.call("SELECT api.set_delivery_order_address($1,$2,$3)", user.user_id, order_id, body.address_id)


@router.get("/branches/{branch_id}/riders/history")
async def rider_history(branch_id: int, rider_user_id: int | None = None, date_from: date | None = None,
                        date_to: date | None = None, user: CurrentUser = Depends(branch_user)):
    """Day by day: deliveries, bottles out, empties back, money; and customers still holding our bottles.
    A rider sees his own; managers can pass rider_user_id."""
    return await db.call("SELECT api.rider_history($1,$2,$3,$4,$5)", user.user_id, branch_id, rider_user_id, date_from, date_to)


from ..schemas import CollectBottlesIn  # noqa: E402


@router.post("/branches/{branch_id}/customers/{customer_id}/collect-bottles")
async def collect_bottles(branch_id: int, customer_id: int, body: CollectBottlesIn,
                          idempotency_key: UUID | None = Header(default=None, alias="Idempotency-Key"),
                          user: CurrentUser = Depends(branch_user)):
    """The rider picks up the shop's bottles still at a customer (onto his vehicle)."""
    return await db.call("SELECT api.rider_collect_bottles($1,$2,$3,$4,$5,$6,$7)", user.user_id, branch_id, customer_id,
                         body.qty, body.refund, idempotency_key, body.notes)


# ---------------- notifications for owners and managers ----------------
from pydantic import BaseModel  # noqa: E402


class _ReadIn(BaseModel):
    up_to: int | None = None


@router.get("/branches/{branch_id}/notifications")
async def notifications(branch_id: int, limit: int = 30, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.notifications($1,$2,$3)", user.user_id, branch_id, limit)


@router.post("/branches/{branch_id}/notifications/read", status_code=204)
async def notifications_read(branch_id: int, body: _ReadIn, user: CurrentUser = Depends(branch_user)):
    await db.call("SELECT api.mark_notifications_read($1,$2,$3)", user.user_id, branch_id, body.up_to)


@router.get("/notifications/{notification_id}")
async def notification_detail(notification_id: int, user: CurrentUser = Depends(get_current_user)):
    """What is behind a notification: order times, what was delivered, money and empties, or bottles collected."""
    return await db.call("SELECT api.notification_detail($1,$2)", user.user_id, notification_id)


# ---------------- the rider's own bell and messages from the shop ----------------
class _MessageIn(BaseModel):
    text: str


@router.get("/branches/{branch_id}/my-notifications")
async def my_notifications(branch_id: int, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.my_notifications($1,$2)", user.user_id, branch_id)


@router.post("/branches/{branch_id}/my-notifications/read", status_code=204)
async def my_notifications_read(branch_id: int, user: CurrentUser = Depends(branch_user)):
    await db.call("SELECT api.mark_my_notifications_read($1,$2)", user.user_id, branch_id)


@router.post("/branches/{branch_id}/riders/{rider_user_id}/message", status_code=201)
async def message_rider(branch_id: int, rider_user_id: int, body: _MessageIn, user: CurrentUser = Depends(branch_user)):
    return await db.call("SELECT api.send_rider_message($1,$2,$3,$4)", user.user_id, branch_id, rider_user_id, body.text)


@router.get("/branches/{branch_id}/vehicle-stock")
async def vehicle_stock(branch_id: int, user: CurrentUser = Depends(branch_user)):
    """Bottles on the riders' vehicles (full out for delivery, empties not unloaded yet)."""
    return await db.call("SELECT api.vehicle_stock($1,$2)", user.user_id, branch_id)
