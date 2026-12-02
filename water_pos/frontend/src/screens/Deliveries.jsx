import { useCallback, useEffect, useState } from "react";
import { printDoc } from "../print.js";
import { api } from "../api.js";
import { can, rs, today } from "../format.js";
import { deliveryFee } from "../deliveryFee.js";
import { companyNow } from "../company.js";
import BottleIcon from "../components/BottleIcon.jsx";
import CustomerSearch from "../components/CustomerSearch.jsx";
import Modal from "../components/Modal.jsx";
import CustomerRequests from "../components/CustomerRequests.jsx";
import Icon from "../components/Icon.jsx";
import { AddressPicker } from "../components/AddressBook.jsx";
import { DeliverySheet } from "./RiderApp.jsx";

const STATUS = {
  PENDING: { label: "New order", tone: "owes" },
  ASSIGNED: { label: "With rider", tone: "bottles" },
  DELIVERED: { label: "Delivered", tone: "clear" },
  FAILED: { label: "Not delivered", tone: "void" },
  CANCELLED: { label: "Cancelled", tone: "muted" },
};
const SLOTS = ["", "Morning", "Afternoon", "Evening"];
const itemsText = (lines) => (lines || []).map((l) => `${l.qty} × ${l.product}`).join(", ");

// ---------------------------------------------------------------------------
function NewOrderModal({ branchId, defaultDate, canWaive, onClose, onCreated }) {
  const [customer, setCustomer] = useState(null);
  const [addr, setAddr] = useState(null);
  const [products, setProducts] = useState([]);
  const [lines, setLines] = useState([{ product_id: "", qty: 1 }]);
  const [date, setDate] = useState(defaultDate < today() ? today() : defaultDate);
  const [slot, setSlot] = useState("");
  const [notes, setNotes] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [fee, setFee] = useState(null);
  const [addFee, setAddFee] = useState(true);
  const [pickupFirst, setPickupFirst] = useState(false);
  useEffect(() => {
    if (customer) api.deliveryCharge(branchId, customer.customer_id).then(setFee).catch(() => setFee(null));
  }, [branchId, customer]);

  useEffect(() => {
    api.products().then((ps) => {
      const list = ps.filter((p) => ["WATER_RETURNABLE", "WATER_NEW_BOTTLE", "RETAIL"].includes(p.kind));
      setProducts(list);
      setLines([{ product_id: list[0]?.product_id ?? "", qty: 1 }]);
    });
  }, []);

  const setLine = (i, patch) => setLines((ls) => ls.map((l, j) => (j === i ? { ...l, ...patch } : l)));

  // home delivery charge, as it will be added on delivery
  const kindOf = new Map(products.map((p) => [p.product_id, p.kind]));
  const preview = deliveryFee(fee, lines.map((l) => ({ kind: kindOf.get(Number(l.product_id)), qty: l.qty })), !addFee);

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const r = await api.createDelivery(branchId, {
        customer_id: customer.customer_id,
        lines: lines.map((l) => ({ product_id: Number(l.product_id), qty: Number(l.qty) })),
        no_delivery_charge: !addFee,
        pickup_first: pickupFirst,
        address_id: addr?.address_id || null,
        requested_date: date, time_slot: slot || null, notes: notes || null,
      });
      onCreated(r);
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title="New delivery order" onClose={onClose} wide>
      {!customer ? (
        <CustomerSearch branchId={branchId} onPick={setCustomer} autoFocus />
      ) : (
        <form className="pay" onSubmit={submit}>
          <div className="picked">
            <div>
              <strong>{customer.full_name}</strong>
              <div className="muted">{customer.phone}</div>
            </div>
            <button type="button" className="link-btn" onClick={() => { setCustomer(null); setAddr(null); }}>Change</button>
          </div>
          <div className="field"><span>Deliver to</span>
            <AddressPicker customerId={customer.customer_id} value={addr} onChange={setAddr} /></div>

          {lines.map((l, i) => (
            <div className="order-line" key={i}>
              <select value={l.product_id} onChange={(e) => setLine(i, { product_id: e.target.value })} aria-label="Item">
                {products.map((p) => <option key={p.product_id} value={p.product_id}>{p.name}</option>)}
              </select>
              <input type="number" min="1" value={l.qty} aria-label="Quantity"
                     onChange={(e) => setLine(i, { qty: e.target.value })} />
              {lines.length > 1 && (
                <button type="button" className="icon-btn" aria-label="Remove item"
                        onClick={() => setLines((ls) => ls.filter((_, j) => j !== i))}>×</button>
              )}
            </div>
          ))}
          <button type="button" className="link-btn" style={{ justifySelf: "start" }}
                  onClick={() => setLines((ls) => [...ls, { product_id: products[0]?.product_id ?? "", qty: 1 }])}>
            Add another item
          </button>

          <label className="check-field">
            <input type="checkbox" checked={pickupFirst} onChange={(e) => setPickupFirst(e.target.checked)} />
            <span>Collect the empty bottles first, refill them, then deliver</span>
          </label>

          {preview.active && (
            <div className="fee-line">
              <span>Delivery charges {preview.rows.map((r) => `${r.label}${r.amount > 0 ? ` ${rs(r.amount)}` : ""}`).join(" + ")}
                {" = "}<strong>{rs(preview.amount)}</strong> <span className="muted">(added when delivered)</span></span>
              {canWaive && (
                <label className="check-field"><input type="checkbox" checked={!addFee} onChange={(e) => setAddFee(!e.target.checked)} />
                  <span>No delivery charge for this order</span></label>
              )}
            </div>
          )}

          <div className="form-grid">
            <label className="field">
              <span>Deliver on</span>
              <input type="date" value={date} min={today()} onChange={(e) => setDate(e.target.value)} required />
            </label>
            <label className="field">
              <span>Time</span>
              <select value={slot} onChange={(e) => setSlot(e.target.value)}>
                {SLOTS.map((s) => <option key={s} value={s}>{s || "Any time"}</option>)}
              </select>
            </label>
            <label className="field field--wide">
              <span>Note for rider</span>
              <input value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Gate code, call before coming…" />
            </label>
          </div>
          {error && <p className="alert alert--error">{error}</p>}
          <button className="btn btn--primary btn--charge" disabled={busy}>{busy ? "Saving…" : "Create order"}</button>
        </form>
      )}
    </Modal>
  );
}

// ---------------------------------------------------------------------------
function OrderModal({ order, canManage, onClose, onChanged }) {
  const [mode, setMode] = useState(null); // "cancel" | "reschedule"
  const [reason, setReason] = useState("");
  const [date, setDate] = useState(today());
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const st = STATUS[order.status];
  const open = canManage && ["PENDING", "ASSIGNED", "FAILED"].includes(order.status);

  async function run(fn) {
    setBusy(true);
    setError("");
    try {
      await fn();
      onChanged();
      onClose();
    } catch (e) {
      setError(e.message);
      setBusy(false);
    }
  }

  return (
    <Modal title={order.order_no} onClose={onClose}
           footer={open && !mode && (
             <>
               <button className="btn btn--danger" onClick={() => setMode("cancel")}>Cancel order</button>
               <button className="btn btn--ghost" onClick={() => setMode("reschedule")}>Change date</button>
             </>
           )}>
      <div className="pay">
        <p><span className={`pill pill--${st.tone}`}>{st.label}</span>
          {order.rider_name && <span className="muted"> {order.rider_name}</span>}</p>
        <div>
          <strong>{order.customer_name}</strong>
          <div className="muted">{order.phone}</div>
          <div>{[order.address_line, order.area].filter(Boolean).join(", ") || "No address"}</div>
          {order.landmark && <div className="muted">Near {order.landmark}</div>}
        </div>
        <p>{itemsText(order.lines)}{order.time_slot ? `, ${order.time_slot.toLowerCase()}` : ""}</p>
        {order.notes && <p className="muted">Note: {order.notes}</p>}
        {order.failure_reason && <p className="alert alert--warn">Reason: {order.failure_reason}</p>}
        {order.invoice_no && <p>Invoice {order.invoice_no}: {rs(order.grand_total)}, paid {rs(order.paid_amount)}</p>}

        {mode === "cancel" && (
          <form className="pay" onSubmit={(e) => { e.preventDefault(); run(() => api.cancelDelivery(order.order_id, reason)); }}>
            <label className="field"><span>Why is it cancelled?</span>
              <input value={reason} onChange={(e) => setReason(e.target.value)} required minLength={3} autoFocus /></label>
            <div className="form-actions">
              <button type="button" className="btn btn--ghost" onClick={() => setMode(null)}>Back</button>
              <button className="btn btn--danger" disabled={busy}>Cancel order</button>
            </div>
          </form>
        )}
        {mode === "reschedule" && (
          <form className="pay" onSubmit={(e) => { e.preventDefault(); run(() => api.rescheduleDelivery(order.order_id, date)); }}>
            <label className="field"><span>New date</span>
              <input type="date" value={date} min={today()} onChange={(e) => setDate(e.target.value)} required autoFocus /></label>
            <p className="muted">The order goes back to "New orders" so you can give it to a rider.</p>
            <div className="form-actions">
              <button type="button" className="btn btn--ghost" onClick={() => setMode(null)}>Back</button>
              <button className="btn btn--primary" disabled={busy}>Change date</button>
            </div>
          </form>
        )}
        {error && <p className="alert alert--error">{error}</p>}
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
function VehicleModal({ branchId, rider, direction, onClose, onDone }) {
  const [rows, setRows] = useState([]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const loading = direction === "LOAD";

  const [needInfo, setNeedInfo] = useState(null);     // what his assigned orders need that is not on the vehicle yet
  useEffect(() => {
    if (loading) {
      Promise.all([
        api.products(), api.stock(branchId), api.vehicle(branchId, rider.rider_user_id),
        api.deliveries(branchId, { status: "ASSIGNED", rider_user_id: rider.rider_user_id }),
      ]).then(([ps, stock, onVan, orders]) => {
        const st = new Map(stock.map((s) => [s.product_id, s]));
        const byId = new Map(ps.map((p) => [p.product_id, p]));
        // stock needed by the orders, as (product, state)
        const need = new Map();
        const add = (pid, state, q) => { const k = `${pid}-${state}`; need.set(k, (need.get(k) || 0) + q); };
        for (const o of orders) {
          for (const l of o.lines) {
            const p = byId.get(l.product_id);
            if (!p) continue;
            if (p.kind === "WATER_RETURNABLE" || p.kind === "WATER_NEW_BOTTLE") add(p.container_product_id, "FILLED", l.qty);
            else if (p.kind === "CONTAINER") add(p.product_id, "EMPTY", l.qty);
            else if (p.kind === "RETAIL") add(p.product_id, "GOOD", l.qty);
          }
        }
        const have = new Map(onVan.map((v) => [`${v.product_id}-${v.stock_state}`, v.qty]));
        const rowsOut = [];
        for (const p of ps.filter((x) => x.is_active && (x.kind === "CONTAINER" || x.kind === "RETAIL"))) {
          const states = p.kind === "CONTAINER"
            ? [["FILLED", `${p.name}, filled (refills)`, st.get(p.product_id)?.filled ?? 0],
               ["EMPTY", `${p.name}, empty (to sell)`, st.get(p.product_id)?.empty ?? 0]]
            : [["GOOD", p.name, st.get(p.product_id)?.good ?? 0]];
          for (const [state, label, available] of states) {
            const k = `${p.product_id}-${state}`;
            const short = Math.max((need.get(k) || 0) - (have.get(k) || 0), 0);
            rowsOut.push({ product_id: p.product_id, label, state, available, qty: "", onVan: have.get(k) || 0, short });
          }
        }
        setRows(rowsOut);
        setNeedInfo({ orders: orders.length, short: rowsOut.filter((r) => r.short > 0) });
      }).catch((e) => setError(e.message));
    } else {
      api.vehicle(branchId, rider.rider_user_id).then((items) => {
        setRows(items.filter((i) => i.qty > 0).map((i) => ({
          product_id: i.product_id,
          label: i.kind === "CONTAINER" ? `${i.product_name}, ${i.stock_state.toLowerCase()}` : i.product_name,
          state: i.stock_state, available: i.qty, qty: String(i.qty),
        })));
      }).catch((e) => setError(e.message));
    }
  }, [branchId, rider.rider_user_id, loading]);

  const fillNeeded = () => setRows((rs_) => rs_.map((r) => ({ ...r, qty: r.short > 0 ? String(Math.min(r.short, r.available)) : r.qty })));

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const items = rows.filter((r) => Number(r.qty) > 0)
        .map((r) => ({ product_id: r.product_id, qty: Number(r.qty), state: r.state }));
      const res = await api.moveVehicle(branchId, rider.rider_user_id, { direction, items });
      onDone(res);
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title={`${loading ? "Load" : "Unload"} ${rider.rider_name}'s vehicle`} onClose={onClose}>
      <form className="pay" onSubmit={submit}>
        <p className="muted">{loading ? "Moves stock from the shop onto the vehicle." : "Moves everything counted back into the shop."}</p>
        {loading && companyNow().rider_stock === "SHOP" && (
          <p className="alert alert--warn">Simple mode is on (Settings &gt; Water products &gt; Rider bottles): deliveries take bottles straight from the shop,
            so loading is not needed.</p>
        )}
        {!rows.length && !error && <p className="muted">{loading ? "Loading…" : "The vehicle is empty."}</p>}
        {loading && needInfo && (
          needInfo.short.length > 0 ? (
            <div className="alert alert--warn load-need">
              <span>His {needInfo.orders} order{needInfo.orders === 1 ? "" : "s"} still need: {needInfo.short.map((r) => `${r.short} × ${r.label}`).join(", ")}</span>
              <button type="button" className="btn btn--ghost btn--sm" onClick={fillNeeded}>Fill in what is needed</button>
            </div>
          ) : needInfo.orders > 0 ? <p className="alert alert--ok">The vehicle already has everything his {needInfo.orders} order{needInfo.orders === 1 ? "" : "s"} need.</p> : null
        )}
        {rows.map((r, i) => (
          <label className={`vehicle-row ${r.short > 0 ? "is-short" : ""}`} key={`${r.product_id}-${r.state}`}>
            <span>{r.label}<small className="muted"> ({r.available} {loading ? "in shop" : "on vehicle"}{loading && r.onVan ? `, ${r.onVan} on vehicle` : ""})</small>
              {r.short > 0 && <small className="vehicle-row__need"> needs {r.short} more</small>}</span>
            <input type="number" min="0" max={r.available} value={r.qty} placeholder="0"
                   onChange={(e) => setRows((rs_) => rs_.map((x, j) => (j === i ? { ...x, qty: e.target.value } : x)))} />
          </label>
        ))}
        {error && <p className="alert alert--error">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy || !rows.some((r) => Number(r.qty) > 0)}>
          {busy ? "Saving…" : loading ? "Load vehicle" : "Unload vehicle"}
        </button>
      </form>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
const METHOD_NAMES = { JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", CARD: "Card", BANK: "Bank", CASH: "Cash" };
const PLAN = { PAID: "Paid at counter", COLLECT: "Rider collects", KHATA: "On khata" };

// Per delivery: who paid what (counter / rider / khata). Used before settling and on the printed slip.
function SettlementBreakdown({ bd, hideFigures = false }) {
  const t = bd.totals;
  const dash = (v) => (Number(v) ? rs(v) : "–");
  return (
    <>
      {!hideFigures && <div className="settle-figs">
        <div className="settle-fig settle-fig--main"><span>Cash to hand in</span><strong>{rs(t.cash_to_hand_in)}</strong>
          <small>Only cash the rider collected</small></div>
        <div className="settle-fig"><span>Digital to check</span><strong>{rs(t.digital_to_check)}</strong><small>JazzCash, Easypaisa, card, bank</small></div>
        <div className="settle-fig"><span>Paid at counter</span><strong>{rs(t.paid_at_counter)}</strong><small>Not the rider's money</small></div>
        <div className="settle-fig"><span>Put on khata</span><strong>{rs(t.on_khata)}</strong><small>Nothing to collect</small></div>
      </div>}

      <div className="table-wrap">
        <table className="table table--compact settle-table">
          <thead><tr><th>Order</th><th>Customer</th><th className="num">Bottles</th><th className="num">Bill</th>
            <th className="num">Paid at counter</th><th className="num">Rider cash</th><th className="num">Rider digital</th><th className="num">On khata</th></tr></thead>
          <tbody>
            {bd.deliveries.map((d) => (
              <tr key={d.order_no}>
                <td>{d.order_no}<div className="muted small">{PLAN[d.payment_plan] || ""}</div></td>
                <td>{d.customer}</td>
                <td className="num">{d.bottles} out<div className="muted small">{d.empties} empty back</div></td>
                <td className="num">{rs(d.bill)}{Number(d.delivery_charge) > 0 && <div className="muted small">incl. delivery {rs(d.delivery_charge)}</div>}</td>
                <td className="num">{dash(d.paid_at_counter)}</td>
                <td className="num"><strong>{dash(d.rider_cash)}</strong></td>
                <td className="num">{dash(d.rider_digital)}{d.digital_methods && <div className="muted small">{d.digital_methods.split(", ").map((m) => METHOD_NAMES[m] || m).join(", ")}</div>}</td>
                <td className="num">{dash(d.on_khata)}</td>
              </tr>
            ))}
            {!bd.deliveries.length && <tr><td colSpan={8} className="table__empty">No deliveries since the last settlement.</td></tr>}
            {bd.deliveries.length > 0 && (
              <tr className="table__total"><td colSpan={2}>{t.orders} deliveries</td><td className="num">{t.bottles} out</td>
                <td className="num">{rs(t.bills)}</td><td className="num">{rs(t.paid_at_counter)}</td><td className="num">{rs(t.rider_cash)}</td>
                <td className="num">{rs(t.rider_digital)}</td><td className="num">{rs(t.on_khata)}</td></tr>
            )}
          </tbody>
        </table>
      </div>

      {bd.other_collections.length > 0 && (
        <div>
          <h3 className="settle-sub">Other money the rider took (old khata, account payments)</h3>
          <table className="table table--compact">
            <tbody>
              {bd.other_collections.map((x, i) => (
                <tr key={i}><td>{x.customer}</td><td>{METHOD_NAMES[x.method] || x.method}{x.reference ? ` · ${x.reference}` : ""}</td><td className="num">{rs(x.amount)}</td></tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {(bd.not_delivered.length > 0 || bd.still_assigned > 0 || bd.vehicle.length > 0) && (
        <div className="alert alert--warn settle-notes">
          {bd.not_delivered.length > 0 && <div>Not delivered: {bd.not_delivered.map((o) => `${o.order_no} ${o.customer}${o.reason ? ` (${o.reason})` : ""}`).join("; ")}</div>}
          {bd.still_assigned > 0 && <div>{bd.still_assigned} order(s) still with the rider, not delivered yet. They are settled next time.</div>}
          {bd.vehicle.length > 0 && <div>On the vehicle: {bd.vehicle.map((v) => `${v.qty} ${v.product} (${v.state.toLowerCase()})`).join(", ")}. Unload what comes back.</div>}
        </div>
      )}
    </>
  );
}

const PARTS = [
  ["CASH", "Cash in hand", "cash_to_hand_in", "Count the cash the rider collected"],
  ["DIGITAL", "Digital", "digital_to_check", "Check JazzCash, Easypaisa, card and bank in your account"],
  ["COUNTER", "Paid at counter", "paid_at_counter", "Paid at the shop when ordered: not the rider's money"],
  ["KHATA", "On khata", "on_khata", "Went on the customers' khata: nothing to collect"],
];

// Rider card: the four amounts still open; each opens the settle window on that part
function RiderMoney({ branchId, rider, refreshKey, onOpen }) {
  const [t, setT] = useState(null);
  useEffect(() => {
    api.settlementPreview(branchId, rider.rider_user_id).then((d) => setT(d.totals)).catch(() => setT(null));
  }, [branchId, rider.rider_user_id, refreshKey]);
  if (!t) return null;
  return (
    <div className="rider-money">
      {PARTS.map(([id, label, key]) => (
        <button key={id} type="button" className={`rider-money__item ${Number(t[key]) > 0 ? "is-open" : ""}`}
                onClick={() => onOpen(id)} title={`Settle: ${label}`}>
          <span>{label}</span><strong>{Number(t[key]) > 0 ? rs(t[key]) : "✓"}</strong>
        </button>
      ))}
    </div>
  );
}

// Settle by customer: tick the deliveries (and other collections) to settle together
function CustomerSettle({ bd, busy, error, onSettle }) {
  const [sel, setSel] = useState(new Set());
  const [selOther, setSelOther] = useState(new Set());
  const [counted, setCounted] = useState("");
  const [notes, setNotes] = useState("");
  const rows = bd.deliveries;
  const others = bd.other_collections;
  const picked = rows.filter((d) => sel.has(d.order_id));
  const pickedOther = others.filter((x) => selOther.has(x.payment_id));
  const sum = (arr, k) => arr.reduce((a, x) => a + Number(x[k] || 0), 0);
  const cash = sum(picked, "cash_open") + pickedOther.filter((x) => x.method === "CASH").reduce((a, x) => a + Number(x.amount), 0);
  const digital = sum(picked, "digital_open") + pickedOther.filter((x) => x.method !== "CASH").reduce((a, x) => a + Number(x.amount), 0);
  const counter = sum(picked, "counter_open");
  const khata = sum(picked, "khata_open");
  const allOn = rows.length > 0 && sel.size === rows.length && selOther.size === others.length;
  const cashCounted = counted === "" ? cash : Number(counted) || 0;
  const diff = cashCounted - cash;
  const n = picked.length + pickedOther.length;
  const mark = (v, done) => (Number(v) > 0 ? rs(v) : done ? "✓" : "–");

  function toggleAll(on) {
    setSel(new Set(on ? rows.map((d) => d.order_id) : []));
    setSelOther(new Set(on ? others.map((x) => x.payment_id) : []));
    setCounted("");
  }
  const flip = (set, setter, id) => { const x = new Set(set); x.has(id) ? x.delete(id) : x.add(id); setter(x); setCounted(""); };

  return (
    <form className="pay" onSubmit={(e) => { e.preventDefault(); onSettle({ order_ids: [...sel], payment_ids: [...selOther], cash_counted: cash > 0 ? cashCounted : null, notes: notes || null }); }}>
      <div className="table-wrap">
        <table className="table table--compact settle-table settle-customers">
          <thead>
            <tr>
              <th><input type="checkbox" checked={allOn} onChange={(e) => toggleAll(e.target.checked)} aria-label="Select all customers" /></th>
              <th>Customer</th><th>Order</th><th className="num">Bottles</th><th className="num">Bill</th>
              <th className="num">Cash in hand</th><th className="num">Digital</th><th className="num">At counter</th><th className="num">On khata</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((d) => (
              <tr key={d.order_id} className={sel.has(d.order_id) ? "is-picked" : ""} onClick={() => flip(sel, setSel, d.order_id)}>
                <td><input type="checkbox" checked={sel.has(d.order_id)} onChange={() => flip(sel, setSel, d.order_id)} onClick={(e) => e.stopPropagation()}
                           aria-label={`Settle ${d.customer}`} /></td>
                <td><strong>{d.customer}</strong>
                  <div className="muted small">{d.phone}{d.address_line || d.area ? ` · ${[d.address_line, d.area].filter(Boolean).join(", ")}` : ""}</div></td>
                <td>{d.order_no}<div className="muted small">{PLAN[d.payment_plan] || ""}</div></td>
                <td className="num">{d.bottles} out<div className="muted small">{d.empties} empty back</div></td>
                <td className="num">{rs(d.bill)}</td>
                <td className="num"><strong>{mark(d.cash_open, d.cash_settled)}</strong></td>
                <td className="num">{mark(d.digital_open, d.digital_settled)}{Number(d.digital_open) > 0 && d.digital_methods && <div className="muted small">{d.digital_methods.split(", ").map((m) => METHOD_NAMES[m] || m).join(", ")}</div>}</td>
                <td className="num">{mark(d.counter_open, d.counter_done)}</td>
                <td className="num">{mark(d.khata_open, d.khata_done)}</td>
              </tr>
            ))}
            {others.map((x) => (
              <tr key={`p${x.payment_id}`} className={selOther.has(x.payment_id) ? "is-picked" : ""} onClick={() => flip(selOther, setSelOther, x.payment_id)}>
                <td><input type="checkbox" checked={selOther.has(x.payment_id)} onChange={() => flip(selOther, setSelOther, x.payment_id)}
                           onClick={(e) => e.stopPropagation()} aria-label={`Settle payment from ${x.customer}`} /></td>
                <td><strong>{x.customer}</strong><div className="muted small">Paid old khata / account to the rider</div></td>
                <td className="muted">Account payment</td><td></td><td></td>
                <td className="num"><strong>{x.method === "CASH" ? rs(x.amount) : "–"}</strong></td>
                <td className="num">{x.method !== "CASH" ? `${rs(x.amount)} ${METHOD_NAMES[x.method] || x.method}` : "–"}</td>
                <td></td><td></td>
              </tr>
            ))}
            {!rows.length && !others.length && (
              <tr><td colSpan={9} className="table__empty">
                {bd.with_rider?.length ? "No delivered orders to settle yet. Orders still with the rider are below: mark them delivered first."
                                       : "Nothing left to settle for this rider."}
              </td></tr>
            )}
          </tbody>
        </table>
      </div>

      {n > 0 && (
        <div className="settle-pick">
          <div className="settle-pick__sums">
            <span><small>Cash in hand</small><strong>{rs(cash)}</strong></span>
            <span><small>Digital to confirm</small><strong>{rs(digital)}</strong></span>
            <span><small>Paid at counter</small><strong>{rs(counter)}</strong></span>
            <span><small>On khata</small><strong>{rs(khata)}</strong></span>
          </div>
          {cash > 0 && (
            <div className="settle-count">
              <label className="field"><span>Cash counted for these {n} (should be {rs(cash)})</span>
                <input type="number" min="0" step="any" inputMode="decimal" value={counted === "" ? String(cash) : counted}
                       onChange={(e) => setCounted(e.target.value)} /></label>
              <div className={`settle-diff ${diff === 0 ? "is-ok" : diff < 0 ? "is-short" : "is-over"}`}>
                {diff === 0 ? "Matches" : diff < 0 ? `Short ${rs(-diff)}` : `${rs(diff)} extra`}</div>
            </div>
          )}
          <label className="field"><span>Note (optional)</span><input value={notes} onChange={(e) => setNotes(e.target.value)} /></label>
        </div>
      )}
      {error && <p className="alert alert--error" role="alert">{error}</p>}
      {(rows.length > 0 || others.length > 0) && (
        <button className="btn btn--primary btn--charge" disabled={busy || n === 0}>
          {busy ? "Saving…" : n === 0 ? "Tick the customers to settle" : `Settle ${n} selected${cash > 0 ? `: ${rs(cashCounted)} cash` : ""}`}
        </button>
      )}
    </form>
  );
}

// A short message to a rider: it appears under the bell in his app
function MessageRider({ branchId, rider, onClose }) {
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState("");
  async function send() {
    setBusy(true); setError("");
    try { await api.messageRider(branchId, rider.rider_user_id, text.trim()); setDone(true); }
    catch (e) { setError(e.message); } finally { setBusy(false); }
  }
  return (
    <Modal title={`Message ${rider.rider_name}`} onClose={onClose}
           footer={done ? <button className="btn btn--primary" onClick={onClose}>Done</button>
                        : <><button className="btn btn--ghost" onClick={onClose}>Cancel</button>
                            <button className="btn btn--primary" disabled={busy || !text.trim()} onClick={send}>{busy ? "Sending…" : "Send"}</button></>}>
      {done ? <p className="alert alert--ok">Sent. {rider.rider_name} sees it under the bell in his app.</p> : (
        <div className="pay">
          <div className="chips">
            {["Please come back to the shop", "Call the shop", "New orders added for you", "Collect cash from the customer"].map((q) => (
              <button key={q} type="button" className="chip" onClick={() => setText(q)}>{q}</button>
            ))}
          </div>
          <label className="field"><span>Message</span>
            <textarea rows={3} maxLength={500} value={text} onChange={(e) => setText(e.target.value)} placeholder="Type a message for the rider" /></label>
          {error && <p className="alert alert--error">{error}</p>}
        </div>
      )}
    </Modal>
  );
}

function SettleModal({ branchId, rider, part: startPart = "ALL", onClose, onDone, onUnload }) {
  const [bd, setBd] = useState(null);
  const [part, setPart] = useState(startPart);
  const [counted, setCounted] = useState("");
  const [picked, setPicked] = useState(new Set());
  const [notes, setNotes] = useState("");
  const [result, setResult] = useState(null);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const load = useCallback(() => api.settlementPreview(branchId, rider.rider_user_id).then((d) => {
    setBd(d);
    setCounted(String(Number(d.totals.cash_to_hand_in)));
    return d;
  }).catch((e) => setError(e.message)), [branchId, rider.rider_user_id]);
  useEffect(() => { load(); }, [load]);

  const items = (p) => (bd ? bd[`${p.toLowerCase()}_items`] || [] : []);
  const idOf = (i) => i.payment_id ?? i.order_id;
  // tick everything when a part is opened
  useEffect(() => { if (bd && part !== "ALL" && part !== "CASH") setPicked(new Set(items(part).map(idOf))); }, [bd, part]); // eslint-disable-line react-hooks/exhaustive-deps

  const expected = bd ? Number(bd.totals.cash_to_hand_in) : 0;
  const diff = (Number(counted) || 0) - expected;

  async function settlePart(e) {
    e.preventDefault();
    setBusy(true); setError(""); setMsg("");
    try {
      const body = part === "CASH" ? { part, cash_counted: Number(counted), notes: notes || null }
                                   : { part, ids: [...picked], notes: notes || null };
      const r = await api.settlePart(branchId, rider.rider_user_id, body);
      const label = PARTS.find((x) => x[0] === part)[1];
      setMsg(part === "CASH"
        ? `${r.settlement_no}: ${rs(r.cash_counted)} cash received.${r.difference < 0 ? ` Short by ${rs(-r.difference)}.` : r.difference > 0 ? ` ${rs(r.difference)} extra.` : " Matches."}`
        : `${r.settlement_no}: ${label} ${rs(r.amount)} confirmed (${r.items}).`);
      setNotes("");
      await load();
      onDone();
    } catch (err) { setError(err.message); } finally { setBusy(false); }
  }

  const [sheet, setSheet] = useState(null);
  async function openSheet(orderId) {
    setError("");
    try { setSheet(await api.delivery(orderId)); } catch (e) { setError(e.message); }
  }

  async function settleOrders(body) {
    setBusy(true); setError(""); setMsg("");
    try {
      const r = await api.settleOrders(branchId, rider.rider_user_id, body);
      setResult(await api.riderSettlement(r.settlement_id));
      await load();
      onDone();
    } catch (err) { setError(err.message); } finally { setBusy(false); }
  }

  if (result) {
    const d = Number(result.difference);
    return (
      <Modal title="Rider settled" onClose={onClose} xl
             footer={<>
               <button className="btn btn--ghost" onClick={() => printDoc("bill")}>Print settlement</button>
               {bd && (bd.deliveries.length > 0 || bd.other_collections.length > 0) &&
                 <button className="btn btn--ghost" onClick={() => { setResult(null); setPart("ALL"); }}>Settle more customers</button>}
               <button className="btn btn--primary" onClick={onClose}>Done</button>
             </>}>
        <div className="pay" id="print-area">
          <div className="settle-head">
            <div><strong>{result.settlement_no}</strong> · {result.rider_name} · {result.branch_name}</div>
            <div className="muted">{new Date(result.created_at).toLocaleString("en-PK")} · settled by {result.settled_by}</div>
          </div>
          <p className="big-confirm">{rs(result.cash_counted)} cash received from {result.rider_name}</p>
          <p className={d < 0 ? "pay__change is-short" : "muted"}>
            {d < 0 ? `Short by ${rs(-d)}` : d > 0 ? `${rs(d)} more than expected` : "Cash matches exactly."}
            {" "}Expected {rs(result.cash_expected)}.</p>
          {bd?.vehicle?.length > 0 && (
            <div className="alert alert--warn load-need">
              <span>Money is settled. Bottles still on the vehicle: {bd.vehicle.map((v) => `${v.qty} ${v.product} (${v.state.toLowerCase()})`).join(", ")}.
                Unload them so the shop stock is right.</span>
              {onUnload && <button type="button" className="btn btn--ghost btn--sm" onClick={onUnload}>Unload now</button>}
            </div>
          )}
          {result.breakdown && <SettlementBreakdown bd={result.breakdown} />}
          {result.notes && <p>Note: {result.notes}</p>}
        </div>
      </Modal>
    );
  }

  const t = bd?.totals;
  const list = part === "ALL" ? [] : items(part);
  const pickedTotal = list.filter((i) => picked.has(idOf(i))).reduce((a, i) => a + Number(i.amount), 0);

  if (sheet) {
    return (
      <DeliverySheet order={sheet} branchId={branchId} onClose={() => { setSheet(null); load(); }}
                     onDone={() => { load(); onDone(); }} />
    );
  }

  return (
    <Modal title={`Settle ${rider.rider_name}`} onClose={busy ? null : onClose} xl>
      {!bd ? (error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>) : (
        <div className="pay">
          <div className="settle-figs settle-figs--tabs" role="tablist" aria-label="What to settle">
            {PARTS.map(([id, label, key, hint]) => (
              <button key={id} type="button" role="tab" aria-selected={part === id}
                      className={`settle-fig ${part === id ? "is-on" : ""} ${Number(t[key]) > 0 ? "" : "is-done"}`}
                      onClick={() => { setPart(id); setMsg(""); setError(""); }}>
                <span>{label}</span><strong>{Number(t[key]) > 0 ? rs(t[key]) : "Settled ✓"}</strong><small>{hint}</small>
              </button>
            ))}
          </div>
          <div className="chips">
            <button type="button" className={`chip ${part === "ALL" ? "is-on" : ""}`} onClick={() => { setPart("ALL"); setMsg(""); }}>
              By customer ({bd.deliveries.length + bd.other_collections.length}){bd.with_rider?.length ? ` · ${bd.with_rider.length} not delivered yet` : ""}</button>
          </div>
          {msg && <p className="alert alert--ok">{msg}</p>}
          {part === "ALL" && bd.vehicle?.length > 0 && bd.with_rider?.length === 0 && (
            <div className="alert alert--warn load-need">
              <span>On the vehicle: {bd.vehicle.map((v) => `${v.qty} ${v.product} (${v.state.toLowerCase()})`).join(", ")}.
                Settling is for money; unload the bottles into the shop as well.</span>
              {onUnload && <button type="button" className="btn btn--ghost btn--sm" onClick={onUnload}>Unload now</button>}
            </div>
          )}

          {part === "ALL" && bd.with_rider?.length > 0 && !bd.deliveries.length && !bd.other_collections.length && (
            <section className="with-rider">
              <h3>Still with {rider.rider_name}: not marked delivered ({bd.with_rider.length})</h3>
              <p className="muted">These cannot be settled yet. The rider marks them delivered on his phone, or you can do it here
                when he is back (the money he collected stays his to hand in).</p>
              <div className="table-wrap">
                <table className="table table--compact">
                  <thead><tr><th>Customer</th><th>Order</th><th>Items</th><th>Payment</th><th></th></tr></thead>
                  <tbody>
                    {bd.with_rider.map((o) => (
                      <tr key={o.order_id}>
                        <td><strong>{o.customer}</strong><div className="muted small">{o.phone}{o.address ? ` · ${o.address}` : ""}</div></td>
                        <td>{o.order_no}</td>
                        <td>{o.items}</td>
                        <td>{PLAN[o.payment_plan] || ""}</td>
                        <td className="num"><button type="button" className="btn btn--ghost btn--sm" onClick={() => openSheet(o.order_id)}>Mark delivered</button></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}

          {part === "ALL" && (
            <CustomerSettle key={bd.deliveries.length + bd.other_collections.length} bd={bd} busy={busy} error={error} onSettle={settleOrders} />
          )}

          {part === "ALL" && bd.with_rider?.length > 0 && (bd.deliveries.length > 0 || bd.other_collections.length > 0) && (
            <section className="with-rider">
              <h3>Still with {rider.rider_name}: not marked delivered ({bd.with_rider.length})</h3>
              <p className="muted">These cannot be settled yet. The rider marks them delivered on his phone, or you can do it here
                when he is back (the money he collected stays his to hand in).</p>
              <div className="table-wrap">
                <table className="table table--compact">
                  <thead><tr><th>Customer</th><th>Order</th><th>Items</th><th>Payment</th><th></th></tr></thead>
                  <tbody>
                    {bd.with_rider.map((o) => (
                      <tr key={o.order_id}>
                        <td><strong>{o.customer}</strong><div className="muted small">{o.phone}{o.address ? ` · ${o.address}` : ""}</div></td>
                        <td>{o.order_no}</td>
                        <td>{o.items}</td>
                        <td>{PLAN[o.payment_plan] || ""}</td>
                        <td className="num"><button type="button" className="btn btn--ghost btn--sm" onClick={() => openSheet(o.order_id)}>Mark delivered</button></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}



          {part !== "ALL" && (
            <form className="pay" onSubmit={settlePart}>
              <div className="table-wrap">
                <table className="table table--compact">
                  <thead><tr>{part !== "CASH" && <th></th>}<th>Order</th><th>Customer</th>{part === "DIGITAL" && <th>Method</th>}<th className="num">Amount</th></tr></thead>
                  <tbody>
                    {list.map((i) => (
                      <tr key={idOf(i)}>
                        {part !== "CASH" && (
                          <td><input type="checkbox" checked={picked.has(idOf(i))} aria-label="Include"
                                     onChange={(e) => { const n = new Set(picked); e.target.checked ? n.add(idOf(i)) : n.delete(idOf(i)); setPicked(n); }} /></td>
                        )}
                        <td>{i.order_no || <span className="muted">Account payment</span>}</td>
                        <td>{i.customer}</td>
                        {part === "DIGITAL" && <td>{METHOD_NAMES[i.method] || i.method}{i.reference ? ` · ${i.reference}` : ""}</td>}
                        <td className="num">{rs(i.amount)}</td>
                      </tr>
                    ))}
                    {!list.length && <tr><td colSpan={5} className="table__empty">Nothing open here. This part is settled.</td></tr>}
                  </tbody>
                </table>
              </div>
              {list.length > 0 && part === "CASH" && (
                <div className="settle-count">
                  <label className="field"><span>Cash counted (should be {rs(expected)})</span>
                    <input type="number" min="0" step="any" inputMode="decimal" required autoFocus value={counted} onChange={(e) => setCounted(e.target.value)} /></label>
                  <div className={`settle-diff ${counted === "" ? "" : diff === 0 ? "is-ok" : diff < 0 ? "is-short" : "is-over"}`}>
                    {counted === "" ? "" : diff === 0 ? "Matches" : diff < 0 ? `Short ${rs(-diff)}` : `${rs(diff)} extra`}</div>
                </div>
              )}
              {list.length > 0 && (
                <>
                  <label className="field"><span>Note (optional)</span><input value={notes} onChange={(e) => setNotes(e.target.value)} /></label>
                  {error && <p className="alert alert--error" role="alert">{error}</p>}
                  <button className="btn btn--primary btn--charge" disabled={busy || (part !== "CASH" && !picked.size)}>
                    {busy ? "Saving…"
                      : part === "CASH" ? `Settle cash: ${rs(Number(counted) || 0)} received`
                      : part === "DIGITAL" ? `Confirm ${rs(pickedTotal)} received in the account`
                      : part === "COUNTER" ? `Confirm ${rs(pickedTotal)} was paid at the counter`
                      : `Confirm ${rs(pickedTotal)} is on khata`}
                  </button>
                </>
              )}
            </form>
          )}
        </div>
      )}
    </Modal>
  );
}
export default function Deliveries({ user, branch, onChanged }) {
  const canManage = can(user, "deliveries.manage");
  const canVehicle = can(user, "riders.vehicle");
  const canSettle = can(user, "riders.settle");
  const branchId = branch.branch_id;
  const [date, setDate] = useState(today());
  const [orders, setOrders] = useState([]);
  const [riders, setRiders] = useState([]);
  const [filter, setFilter] = useState("");
  const [selected, setSelected] = useState(new Set());
  const [assignTo, setAssignTo] = useState("");
  const [modal, setModal] = useState(null);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");

  const load = useCallback(() => {
    Promise.all([api.deliveries(branchId, { requested_date: date }), api.riders(branchId)])
      .then(([o, r]) => {
        setOrders(o);
        setRiders(r);
        setSelected((s) => new Set([...s].filter((id) => o.some((x) => x.order_id === id && ["PENDING", "ASSIGNED"].includes(x.status)))));
        setError("");
      })
      .catch((e) => setError(e.message));
  }, [branchId, date]);

  useEffect(() => { load(); }, [load]);
  useEffect(() => { if (!assignTo && riders[0]) setAssignTo(String(riders[0].rider_user_id)); }, [riders, assignTo]);

  const changed = (msg) => { if (msg) setMessage(msg); load(); onChanged?.(); };

  async function act(fn, msg) {
    setError("");
    setMessage("");
    try {
      const r = await fn();
      changed(typeof msg === "function" ? msg(r) : msg);
    } catch (e) {
      setError(e.message);
    }
  }

  const counts = orders.reduce((a, o) => ({ ...a, [o.status]: (a[o.status] || 0) + 1 }), {});
  const shown = filter ? orders.filter((o) => o.status === filter) : orders;
  const selectable = shown.filter((o) => ["PENDING", "ASSIGNED"].includes(o.status));
  const toggle = (id) => setSelected((s) => { const n = new Set(s); n.has(id) ? n.delete(id) : n.add(id); return n; });
  const allOn = selectable.length > 0 && selectable.every((o) => selected.has(o.order_id));

  return (
    <main className="page">
      <header className="page__head">
        <h1>Deliveries</h1>
        <div className="filters">
          <label className="field field--inline">
            <span>Date</span>
            <input type="date" value={date} onChange={(e) => { setDate(e.target.value); setSelected(new Set()); }} />
          </label>
          {canManage && <button className="btn btn--ghost" disabled={date < today()}
                  onClick={() => act(() => api.generateDeliveries(branchId, date),
                    (r) => r.created ? `${r.created} regular order${r.created > 1 ? "s" : ""} added` : "Regular orders are already in the list")}>
            Add regular orders
          </button>}
          {canManage && <button className="btn btn--primary" onClick={() => setModal({ type: "new" })}>New order</button>}
        </div>
      </header>

      {message && <p className="alert alert--ok" role="status">{message}</p>}
      {error && <p className="alert alert--error" role="alert">{error}</p>}

      <div className="deliveries">
        <section className="deliveries__orders">
          <CustomerRequests branchId={branchId} canManage={can(user, "deliveries.manage")} onChanged={changed} />
          <div className="chips" role="radiogroup" aria-label="Show">
            {[["", "All", orders.length], ["PENDING", "New orders", counts.PENDING || 0], ["ASSIGNED", "With rider", counts.ASSIGNED || 0],
              ["DELIVERED", "Delivered", counts.DELIVERED || 0], ["FAILED", "Not delivered", counts.FAILED || 0],
              ["CANCELLED", "Cancelled", counts.CANCELLED || 0]]
              .map(([id, label, n]) => (
                <button key={id} role="radio" aria-checked={filter === id}
                        className={`chip status-tab ${filter === id ? "is-on" : ""} ${n ? "" : "is-zero"}`} onClick={() => setFilter(id)}>
                  {label}<span className="status-tab__n">{n}</span></button>
              ))}
          </div>

          {canManage && selected.size > 0 && (
            <div className="assign-bar">
              <span><strong>{selected.size}</strong> selected</span>
              <select value={assignTo} onChange={(e) => setAssignTo(e.target.value)} aria-label="Rider">
                {riders.map((r) => <option key={r.rider_user_id} value={r.rider_user_id}>{r.rider_name}</option>)}
              </select>
              <button className="btn btn--primary" disabled={!assignTo}
                      onClick={() => act(() => api.assignDeliveries(branchId, [...selected], Number(assignTo)),
                        (r) => { setSelected(new Set()); return `${r.updated} order(s) given to rider`; })}>
                Give to rider
              </button>
              <button className="btn btn--ghost"
                      onClick={() => act(() => api.assignDeliveries(branchId, [...selected], null),
                        () => { setSelected(new Set()); return "Taken back from rider"; })}>
                Take back
              </button>
            </div>
          )}

          <div className="table-wrap">
            <table className="table table--click">
              <thead>
                <tr>
                  <th className="check">
                    <input type="checkbox" aria-label="Select all" checked={allOn} disabled={!canManage || !selectable.length}
                           onChange={() => setSelected(allOn ? new Set() : new Set(selectable.map((o) => o.order_id)))} />
                  </th>
                  <th>Customer</th><th>Items</th><th>Time</th><th>Rider</th><th>Status</th>
                </tr>
              </thead>
              <tbody>
                {shown.map((o) => {
                  const canSelect = canManage && ["PENDING", "ASSIGNED"].includes(o.status);
                  return (
                    <tr key={o.order_id} onClick={() => setModal({ type: "order", order: o })}>
                      <td className="check" onClick={(e) => e.stopPropagation()}>
                        {canSelect && <input type="checkbox" checked={selected.has(o.order_id)}
                                             onChange={() => toggle(o.order_id)} aria-label={`Select ${o.order_no}`} />}
                      </td>
                      <td className="wrap">
                        <strong>{o.customer_name}</strong>{o.source === "APP" && <span className="app-flag" title="Ordered in the customer app">App</span>}
                        <div className="muted">{[o.address_line, o.area].filter(Boolean).join(", ") || o.phone}</div>
                      </td>
                      <td className="wrap">{itemsText(o.lines)}
                        {o.pickup_first && (o.empties_picked > 0
                          ? <div className="pickup-note is-done">{o.empties_picked} empties collected: refill and send</div>
                          : <div className="pickup-note">Collect empties first</div>)}</td>
                      <td>{o.time_slot || ""}</td>
                      <td>{o.rider_name || ""}</td>
                      <td><span className={`pill pill--${STATUS[o.status].tone}`}>{STATUS[o.status].label}</span></td>
                    </tr>
                  );
                })}
                {!shown.length && (
                  <tr><td colSpan={6} className="table__empty">
                    No orders for this day. Add regular orders or create a new one.
                  </td></tr>
                )}
              </tbody>
            </table>
          </div>
        </section>

        <aside className="deliveries__riders" aria-label="Riders">
          <h2>Riders</h2>
          {!riders.length && <p className="muted">No riders in this branch. A manager can add one as a user with the rider role.</p>}
          {riders.map((r) => (
            <div className="rider" key={r.rider_user_id}>
              <div className="rider__head">
                <strong>{r.rider_name}</strong>
                <span className="muted">{r.delivered_today} done, {r.open_today} to go</span>
              </div>
              <div className="rider__stock">
                <span><BottleIcon size={18} /> {r.filled_on_vehicle} full</span>
                <span><BottleIcon size={18} full={false} /> {r.empty_on_vehicle} empty</span>
                {r.other_on_vehicle > 0 && <span>{r.other_on_vehicle} other</span>}
              </div>
              {Number(r.open_today) === 0 && (r.filled_on_vehicle > 0 || r.empty_on_vehicle > 0 || r.other_on_vehicle > 0) && (
                <button type="button" className="rider__unload" disabled={!canVehicle}
                        onClick={() => setModal({ type: "vehicle", rider: r, direction: "UNLOAD" })}>
                  Back at the shop? Unload {[r.filled_on_vehicle > 0 && `${r.filled_on_vehicle} full`, r.empty_on_vehicle > 0 && `${r.empty_on_vehicle} empty`,
                                             r.other_on_vehicle > 0 && `${r.other_on_vehicle} other`].filter(Boolean).join(" and ")}
                </button>
              )}
              {canSettle ? (
                <RiderMoney branchId={branchId} rider={r} refreshKey={riders}
                            onOpen={(part) => setModal({ type: "settle", rider: r, part })} />
              ) : (
                <p className={Number(r.cash_to_hand_in) > 0 ? "rider__cash" : "muted"}>
                  {Number(r.cash_to_hand_in) > 0 ? `Cash to hand in ${rs(r.cash_to_hand_in)}` : "No cash to hand in"}
                </p>
              )}
              <button type="button" className="rider__msg" onClick={() => setModal({ type: "message", rider: r })}>
                <Icon name="bell" size={14} /> Message {r.rider_name.split(" ")[0]}</button>
              <div className="rider__actions">
                {canVehicle && <button className="btn btn--ghost" onClick={() => setModal({ type: "vehicle", rider: r, direction: "LOAD" })}>Load</button>}
                {canVehicle && <button className="btn btn--ghost" onClick={() => setModal({ type: "vehicle", rider: r, direction: "UNLOAD" })}>Unload</button>}
                {canSettle && <button className="btn btn--ghost" onClick={() => setModal({ type: "settle", rider: r })}>Settle</button>}
              </div>
            </div>
          ))}
        </aside>
      </div>

      {modal?.type === "new" && (
        <NewOrderModal branchId={branchId} defaultDate={date} canWaive={can(user, "sales.discount")} onClose={() => setModal(null)}
                       onCreated={(r) => { setModal(null); changed(`Order ${r.order_no} created`); }} />
      )}
      {modal?.type === "order" && (
        <OrderModal order={modal.order} canManage={canManage} onClose={() => setModal(null)} onChanged={() => changed("Order updated")} />
      )}
      {modal?.type === "vehicle" && (
        <VehicleModal branchId={branchId} rider={modal.rider} direction={modal.direction} onClose={() => setModal(null)}
                      onDone={(r) => { setModal(null); changed(`${modal.direction === "LOAD" ? "Loaded" : "Unloaded"} (${r.doc_no})`); }} />
      )}
      {modal?.type === "message" && <MessageRider branchId={branchId} rider={modal.rider} onClose={() => setModal(null)} />}
      {modal?.type === "settle" && (
        <SettleModal branchId={branchId} rider={modal.rider} part={modal.part || "ALL"} onClose={() => setModal(null)} onDone={() => changed()}
                     onUnload={canVehicle ? () => setModal({ type: "vehicle", rider: modal.rider, direction: "UNLOAD" }) : null} />
      )}
    </main>
  );
}

