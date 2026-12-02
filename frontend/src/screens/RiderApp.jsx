import { Suspense, lazy, useCallback, useEffect, useRef, useState } from "react";
import { api, newIdempotencyKey } from "../api.js";
import { cartTotals, isWater, lineMath } from "../cart.js";
import { balanceLabel, rs } from "../format.js";
import { BottleExchange, Stepper } from "../components/Cart.jsx";
import Modal from "../components/Modal.jsx";
import ChangePasswordModal from "../components/ChangePasswordModal.jsx";
import MfaModal from "../components/MfaModal.jsx";
import Icon from "../components/Icon.jsx";
import { BrandLogo, useCompanyName } from "../components/Brand.jsx";
import ModeSwitch from "../components/ModeSwitch.jsx";
import LangSwitch from "../components/LangSwitch.jsx";
import { useInstall } from "../pwa.js";
import DemoBanner from "../components/DemoBanner.jsx";
import { APP_VERSION } from "../version.js";
import ProfileModal from "../components/ProfileModal.jsx";
import Avatar from "../components/Avatar.jsx";
import { deliveryFee } from "../deliveryFee.js";
const RiderWeek = lazy(() => import("../components/RiderWeek.jsx"));

const METHODS = [["CASH", "Cash"], ["JAZZCASH", "JazzCash"], ["EASYPAISA", "Easypaisa"], ["NONE", "Put on khata"]];
const REASONS = ["Not at home", "Office closed", "Refused", "Wrong address", "No empties ready"];

function mapsLink(o) {
  if (o.latitude && o.longitude) return `https://www.google.com/maps/search/?api=1&query=${o.latitude},${o.longitude}`;
  const q = [o.address_line, o.area, o.landmark].filter(Boolean).join(", ");
  return q ? `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(q)}` : null;
}

// ---------------------------------------------------------------------------
export function DeliverySheet({ order, branchId, onClose, onDone }) {
  const [lines, setLines] = useState(null);
  const [feeInfo, setFeeInfo] = useState(null);
  const khata = order.payment_plan === "KHATA";
  const [method, setMethod] = useState(khata ? "NONE" : "CASH");
  const [amount, setAmount] = useState("");
  const [failing, setFailing] = useState(false);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [result, setResult] = useState(null);
  const key = useRef(null);

  useEffect(() => {
    api.posProducts(branchId, order.customer_id).then((products) => {
      const byId = new Map(products.map((p) => [p.product_id, p]));
      // delivery charges are not order lines: the server adds them from what is delivered
      setLines(order.lines.filter((l) => byId.has(l.product_id) && l.kind !== "SERVICE").map((l) => ({
        key: l.product_id, product: byId.get(l.product_id), qty: l.qty,
        empties: isWater(byId.get(l.product_id)) ? Math.max(l.expected_empties || 0, order.empties_picked || 0) : 0, mode: "DEPOSIT",
      })));
    }).catch((e) => setError(e.message));
    api.deliveryCharge(branchId, order.customer_id).then(setFeeInfo).catch(() => setFeeInfo(null));
  }, [branchId, order]);

  // changing the delivery means a new request key
  useEffect(() => { key.current = null; }, [lines, method, amount]);

  const fee = deliveryFee(feeInfo, (lines || []).map((l) => ({ kind: l.product.kind, qty: l.qty, mode: l.mode, empties: l.empties })), !!order.fee_waived);
  const total = lines ? cartTotals(lines).total + fee.amount : 0;
  const prepaid = Number(order.paid_in_advance) || 0;             // paid at the counter when ordered
  const due = Math.max(total - prepaid, 0);
  useEffect(() => { if (lines) setAmount(String(khata ? 0 : due)); }, [due]); // eslint-disable-line react-hooks/exhaustive-deps

  const paid = method === "NONE" ? 0 : Number(amount) || 0;
  const after = Number(order.customer_balance) + total - paid;
  const change = (k, patch) => setLines((ls) => ls.map((l) => (l.key === k ? { ...l, ...patch } : l)));

  async function deliver() {
    setBusy(true);
    setError("");
    key.current ||= newIdempotencyKey();
    try {
      const body = {
        lines: lines.map((l) => {
          const out = { product_id: l.product.product_id, qty: l.qty };
          if (isWater(l.product)) {
            out.empties_returned = l.empties;
            if (l.qty > l.empties) out.issue_mode = l.mode;
          }
          return out;
        }),
        payments: paid > 0 ? [{ method, amount: paid }] : [],
      };
      setResult(await api.completeDelivery(order.order_id, body, key.current));
      onDone();
    } catch (e) {
      setError(e.code === "NETWORK" ? "No signal. Press the button again when you have signal; it won't be saved twice." : e.message);
    } finally {
      setBusy(false);
    }
  }

  async function fail(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      await api.failDelivery(order.order_id, reason);
      onDone();
      onClose();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  if (result) {
    return (
      <Modal title="Delivered" onClose={onClose} footer={<button className="btn btn--primary btn--block" onClick={onClose}>Next delivery</button>}>
        <p className="big-confirm">{order.customer_name}</p>
        <p>Total {rs(result.grand_total)}, collected {rs(result.paid_amount)}</p>
        <p className="pay__after">Their account: <strong>{balanceLabel(result.customer_balance).text}</strong>,
          {" "}{result.bottles_held} of our bottles with them</p>
        <p className="muted">{result.invoice_no}</p>
      </Modal>
    );
  }

  return (
    <Modal title={order.customer_name} onClose={busy ? null : onClose} wide>
      <div className="pay sheet">
        <div className="sheet__contact">
          <div>
            <div>{[order.address_line, order.area].filter(Boolean).join(", ") || "No address saved"}</div>
            {order.landmark && <div className="muted">Near {order.landmark}</div>}
            {order.notes && <div className="muted">Note: {order.notes}</div>}
          </div>
          <div className="sheet__links">
            <a className="btn btn--ghost" href={`tel:${order.phone}`}>Call</a>
            {mapsLink(order) && <a className="btn btn--ghost" href={mapsLink(order)} target="_blank" rel="noreferrer">Map</a>}
          </div>
        </div>
        <p>
          <span className={`pill pill--${balanceLabel(order.customer_balance).tone}`}>{balanceLabel(order.customer_balance).text}</span>{" "}
          {Number(order.bottles_held) > 0 && <span className="pill pill--bottles">Has {order.bottles_held} of our bottles</span>}
          {Number(order.bottles_owned) > 0 && <span className="pill">Owns {order.bottles_owned} bottle{Number(order.bottles_owned) === 1 ? "" : "s"}</span>}
        </p>

        {!failing && (
          <>
            {!lines && !error && <p className="muted">Loading…</p>}
            {lines?.map((l) => (
              <div className="line" key={l.key}>
                <div className="line__top">
                  <strong>{l.product.name}</strong>
                  <span className="line__amount">{rs(lineMath(l).total)}</span>
                </div>
                {isWater(l.product)
                  ? <BottleExchange line={l} hasCustomer onChange={(p) => change(l.key, p)} />
                  : <Stepper label={`${l.product.name} quantity`} value={l.qty} min={1} onChange={(qty) => change(l.key, { qty })} />}
              </div>
            ))}

            {lines && (
              <>
                {fee.active && fee.rows.map((r) => (
                  <div key={r.label} className="sheet__fee"><span>{r.label}</span><span>{order.fee_waived ? "Free" : r.amount > 0 ? rs(r.amount) : "Free"}</span></div>
                ))}
                <div className="totals__grand sheet__total"><span>Total amount</span><strong>{rs(total)}</strong></div>
                {khata && <p className="alert alert--ok">On khata: collect nothing. It goes on {order.customer_name}'s account.</p>}
                {prepaid > 0 && (
                  <p className="alert alert--ok">Paid at the shop: {rs(prepaid)}. {due > 0 ? `Collect ${rs(due)}.` : "Collect nothing."}</p>
                )}
                <div className="pay__methods" role="radiogroup" aria-label="Payment">
                  {METHODS.map(([id, label]) => (
                    <button key={id} type="button" role="radio" aria-checked={method === id}
                            className={`chip ${method === id ? "is-on" : ""}`} onClick={() => setMethod(id)}>{label}</button>
                  ))}
                </div>
                {method !== "NONE" && (
                  <label className="field">
                    <span>Amount received</span>
                    <input type="number" min="0" step="any" inputMode="decimal" value={amount}
                           onChange={(e) => setAmount(e.target.value)} />
                  </label>
                )}
                <p className="pay__after">Account after: <strong>{balanceLabel(after).text}</strong></p>
              </>
            )}
            {error && <p className="alert alert--error" role="alert">{error}</p>}
            <button className="btn btn--primary btn--charge" disabled={busy || !lines?.length} onClick={deliver}>
              {busy ? "Saving…" : paid > 0 ? `Delivered, ${rs(paid)} received` : prepaid > 0 && due === 0 ? "Delivered (paid at the shop)" : "Delivered, on khata"}
            </button>
            <button className="btn btn--ghost btn--block" onClick={() => setFailing(true)} disabled={busy}>
              Couldn't deliver
            </button>
          </>
        )}

        {failing && (
          <form className="pay" onSubmit={fail}>
            <div className="pay__methods">
              {REASONS.map((r) => (
                <button key={r} type="button" className={`chip ${reason === r ? "is-on" : ""}`} onClick={() => setReason(r)}>{r}</button>
              ))}
            </div>
            <label className="field">
              <span>Reason</span>
              <input value={reason} onChange={(e) => setReason(e.target.value)} required minLength={3} />
            </label>
            {error && <p className="alert alert--error" role="alert">{error}</p>}
            <div className="form-actions">
              <button type="button" className="btn btn--ghost" onClick={() => setFailing(false)}>Back</button>
              <button className="btn btn--danger" disabled={busy || reason.trim().length < 3}>Mark not delivered</button>
            </div>
          </form>
        )}
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
const R_KIND = { NEW_ORDER: "truck", ORDER_TAKEN_BACK: "alert", ORDER_CANCELLED: "alert", ADDRESS_CHANGED: "map", MESSAGE: "bell" };
const rAgo = (iso) => {
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return new Date(iso).toLocaleDateString("en-PK", { day: "numeric", month: "short" });
};

// The rider's bell: new orders, orders taken back or cancelled, address changes, messages from the shop
function RiderBell({ branchId, onGoToday, onNew }) {
  const [data, setData] = useState(null);
  const [open, setOpen] = useState(false);
  const newest = useRef(null);
  const load = useCallback(() => api.myNotifications(branchId).then((d) => {
    const top = d.items[0]?.id || 0;
    if (newest.current !== null && top > newest.current) {
      const fresh = d.items.filter((i) => i.id > newest.current);
      const msg = fresh.find((i) => i.kind !== "NEW_ORDER");      // new orders already show their own banner
      if (msg) { onNew?.(`${msg.title}${msg.kind === "MESSAGE" ? `: ${msg.body}` : ""}`); try { navigator.vibrate?.([200, 100, 200]); } catch { /* no */ } }
    }
    newest.current = top;
    setData(d);
  }).catch(() => {}), [branchId, onNew]);
  useEffect(() => {
    load();
    const t = setInterval(load, 30000);
    const vis = () => document.visibilityState === "visible" && load();
    document.addEventListener("visibilitychange", vis);
    return () => { clearInterval(t); document.removeEventListener("visibilitychange", vis); };
  }, [load]);

  async function show() {
    setOpen(true);
    if (data?.unread) { await api.markMyNotificationsRead(branchId).catch(() => {}); setData((d) => d && { ...d, unread: 0 }); }
  }
  if (!data) return null;
  return (
    <>
      <button type="button" className="r-bar__icon r-bell" onClick={show} aria-label={`Messages${data.unread ? `, ${data.unread} new` : ""}`}>
        <Icon name="bell" size={21} />
        {data.unread > 0 && <span className="notif-bell__n">{data.unread > 99 ? "99+" : data.unread}</span>}
      </button>
      {open && (
        <Modal title="Messages and updates" onClose={() => setOpen(false)}>
          <ul className="notif-list r-bell__list">
            {data.items.map((i) => (
              <li key={i.id} className={`notif notif--${i.kind.toLowerCase()} ${i.unread ? "is-unread" : ""}`}>
                <button type="button" onClick={() => { if (i.order_id && i.kind !== "ORDER_CANCELLED" && i.kind !== "ORDER_TAKEN_BACK") { setOpen(false); onGoToday(); } }}>
                  <span className="notif__icon"><Icon name={R_KIND[i.kind] || "bell"} size={16} /></span>
                  <span className="notif__text"><strong>{i.title}</strong><span>{i.body}</span><small>{rAgo(i.at)}</small></span>
                </button>
              </li>
            ))}
            {!data.items.length && <li className="notif-empty">No messages yet. New orders and messages from the shop appear here.</li>}
          </ul>
        </Modal>
      )}
    </>
  );
}

const PLAN = {
  KHATA: ["On khata", "Collect nothing"],
  PAID: ["Paid at shop", "Collect the rest only"],
  COLLECT: ["Collect money", ""],
};

function telLink(phone) { return phone ? `tel:${phone.replace(/[^\d+]/g, "")}` : null; }

// One stop on today's list
function StopCard({ o, n, onDeliver, onPickup }) {
  const collectFirst = o.pickup_first && !(o.empties_picked > 0);
  const refills = o.lines.filter((l) => l.kind === "WATER_RETURNABLE").reduce((a, l) => a + l.qty, 0);
  const map = mapsLink(o);
  const tel = telLink(o.phone);
  const [plan] = PLAN[o.payment_plan] || PLAN.COLLECT;
  return (
    <li className="r-stop">
      <div className="r-stop__top">
        <span className="r-stop__n">{n}</span>
        <div className="r-stop__who">
          <strong>{o.customer_name}</strong>
          <span>{[o.address_line, o.area].filter(Boolean).join(", ") || "No address saved"}</span>
          {o.landmark && <span className="muted">{/^near\b/i.test(o.landmark) ? o.landmark : `Near ${o.landmark}`}</span>}
        </div>
        {o.time_slot && <span className="pill">{o.time_slot}</span>}
      </div>
      <div className="r-stop__items">
        {o.lines.filter((l) => l.kind !== "SERVICE").map((l) => `${l.qty} × ${l.product}`).join(", ")}
      </div>
      <div className="r-stop__tags">
        {collectFirst && <span className="r-tag r-tag--pickup">Collect {refills} empt{refills === 1 ? "y" : "ies"} first</span>}
        {o.empties_picked > 0 && <span className="r-tag r-tag--paid">{o.empties_picked} empties already collected</span>}
        <span className={`r-tag r-tag--${(o.payment_plan || "COLLECT").toLowerCase()}`}>{plan}</span>
        {Number(o.paid_in_advance) > 0 && <span className="r-tag r-tag--paid">Paid {rs(o.paid_in_advance)}</span>}
        {Number(o.customer_balance) > 0 && <span className="r-tag r-tag--owes">Owes {rs(o.customer_balance)}</span>}
        {Number(o.bottles_held) > 0 && <span className="r-tag">Has {o.bottles_held} of our bottles</span>}
        {Number(o.bottles_owned) > 0 && <span className="r-tag">Owns {o.bottles_owned} bottle{Number(o.bottles_owned) === 1 ? "" : "s"}</span>}
      </div>
      {o.notes && <p className="r-stop__note">{o.notes}</p>}
      <div className="r-stop__actions">
        {tel ? <a className="r-btn" href={tel}><Icon name="phone" size={18} />Call</a> : <span className="r-btn is-off"><Icon name="phone" size={18} />Call</span>}
        {map ? <a className="r-btn" href={map} target="_blank" rel="noreferrer"><Icon name="map" size={18} />Map</a> : <span className="r-btn is-off"><Icon name="map" size={18} />Map</span>}
        {collectFirst
          ? <button type="button" className="r-btn r-btn--go" onClick={() => onPickup(o)}><Icon name="bottle" size={18} />Picked up</button>
          : <button type="button" className="r-btn r-btn--go" onClick={() => onDeliver(o)}><Icon name="truck" size={18} />Deliver</button>}
      </div>
    </li>
  );
}

// Collect-first order: the rider records how many empty bottles he picked up
function PickupSheet({ order, onClose, onDone }) {
  const expected = order.lines.filter((l) => l.kind === "WATER_RETURNABLE").reduce((a, l) => a + l.qty, 0);
  const [qty, setQty] = useState(expected);
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function save() {
    setBusy(true); setError("");
    try { onDone(await api.pickupEmpties(order.order_id, qty, notes)); }
    catch (e) { setError(e.message); setBusy(false); }
  }
  return (
    <Modal title={`Collect empties: ${order.customer_name}`} onClose={busy ? null : onClose}>
      <div className="pay">
        <p className="muted">{[order.address_line, order.area].filter(Boolean).join(", ")}</p>
        <div className="field">
          <span>Empty bottles picked up</span>
          <div className="stepper stepper--big">
            <button type="button" onClick={() => setQty(Math.max(1, qty - 1))} aria-label="One less">−</button>
            <input type="number" min="1" value={qty} onChange={(e) => setQty(Math.max(1, Number(e.target.value) || 1))} aria-label="Empties" />
            <button type="button" onClick={() => setQty(qty + 1)} aria-label="One more">+</button>
          </div>
          {qty !== expected && <small className="muted">The order is for {expected} refill{expected === 1 ? "" : "s"}.</small>}
        </div>
        <label className="field"><span>Note (optional)</span><input value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="e.g. one bottle cracked" /></label>
        <p className="muted">No money now: the customer pays when the refilled bottles are delivered.</p>
        {error && <p className="alert alert--error">{error}</p>}
        <button type="button" className="btn btn--primary btn--charge" disabled={busy} onClick={save}>
          {busy ? "Saving…" : `Picked up ${qty} empt${qty === 1 ? "y" : "ies"}`}</button>
      </div>
    </Modal>
  );
}

const dayName = (d) => new Date(`${d}T00:00:00`).toLocaleDateString("en-PK", { weekday: "short", day: "numeric", month: "short" });

// Pick up the shop's bottles still at a customer (not during a delivery)
function CollectSheet({ branchId, c, onClose, onDone }) {
  const [qty, setQty] = useState(c.bottles_held);
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const key = useRef(newIdempotencyKey());
  const deposit = Number(c.deposit_held) || 0;
  const back = c.bottles_held ? Math.round((deposit * qty) / c.bottles_held) : 0;
  async function save() {
    setBusy(true); setError("");
    try { onDone(await api.collectBottles(branchId, c.customer_id, { qty, refund: "ACCOUNT", notes: notes || null }, key.current)); }
    catch (e) { setError(e.message); setBusy(false); }
  }
  return (
    <Modal title={`Collect bottles: ${c.customer}`} onClose={busy ? null : onClose}>
      <div className="pay">
        <p className="muted">{c.address}</p>
        <p>The customer has <strong>{c.bottles_held}</strong> of our bottles.</p>
        <div className="field">
          <span>Bottles collected</span>
          <div className="stepper stepper--big">
            <button type="button" onClick={() => setQty(Math.max(1, qty - 1))} aria-label="One less">−</button>
            <input type="number" min="1" max={c.bottles_held} value={qty}
                   onChange={(e) => setQty(Math.min(c.bottles_held, Math.max(1, Number(e.target.value) || 1)))} aria-label="Bottles collected" />
            <button type="button" onClick={() => setQty(Math.min(c.bottles_held, qty + 1))} aria-label="One more">+</button>
          </div>
        </div>
        {back > 0
          ? <p className="alert alert--ok">The deposit for these bottles ({rs(back)}) goes back to the customer's account. Pay no cash.</p>
          : <p className="muted">These bottles were on loan: no deposit to return.</p>}
        <label className="field"><span>Note (optional)</span><input value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="e.g. one bottle cracked" /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button type="button" className="btn btn--primary btn--charge" disabled={busy} onClick={save}>
          {busy ? "Saving…" : `Collected ${qty} bottle${qty === 1 ? "" : "s"}`}</button>
      </div>
    </Modal>
  );
}

// History: day by day bottles and money, each delivery, and empties still at customers
function RiderHistory({ branchId }) {
  const [days, setDays] = useState(7);
  const [h, setH] = useState(null);
  const [collecting, setCollecting] = useState(null);
  const [msg, setMsg] = useState("");
  const [reload, setReload] = useState(0);
  const [open, setOpen] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => {
    const iso = (d) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10);
    const from = new Date(); from.setDate(from.getDate() - (days - 1));
    setH(null);
    api.riderHistory(branchId, { date_from: iso(from) }).then(setH).catch((e) => setError(e.message));
  }, [branchId, days, reload]);

  return (
    <div className="r-hist">
      <div className="chips" role="radiogroup" aria-label="Period">
        {[[7, "7 days"], [30, "30 days"], [90, "90 days"]].map(([n, l]) => (
          <button key={n} type="button" role="radio" aria-checked={days === n} className={`chip ${days === n ? "is-on" : ""}`} onClick={() => setDays(n)}>{l}</button>
        ))}
      </div>
      {error && <p className="alert alert--error">{error}</p>}
      {!h && !error && <p className="muted">Loading…</p>}
      {h && (
        <>
          <div className="r-figs r-figs--4">
            <div><span>Deliveries</span><strong>{h.totals.deliveries}</strong></div>
            <div><span>Full out</span><strong>{h.totals.full_out}</strong></div>
            <div><span>Empties back</span><strong>{h.totals.empties_back}</strong></div>
            <div><span>Cash</span><strong>{rs(h.totals.cash)}</strong></div>
          </div>

          <h2 className="r-h">Day by day</h2>
          {!h.days.length && <div className="r-empty"><p>No deliveries in this period.</p></div>}
          <ul className="r-days">
            {h.days.map((d) => (
              <li key={d.day} className={open === d.day ? "is-open" : ""}>
                <button type="button" className="r-day" onClick={() => setOpen(open === d.day ? null : d.day)} aria-expanded={open === d.day}>
                  <span className="r-day__date">{dayName(d.day)}</span>
                  <span className="r-day__nums">
                    <span><b>{d.deliveries}</b> deliveries</span>
                    <span><b>{d.full_out}</b> full out</span>
                    <span><b>{d.empties_back}</b> empties back</span>
                    {Number(d.empties_short) > 0 && <span className="r-day__short">{d.empties_short} empties short</span>}
                    {Number(d.not_delivered) > 0 && <span className="r-day__short">{d.not_delivered} not delivered</span>}
                  </span>
                  <span className="r-day__money">{rs(d.cash)} cash{Number(d.digital) > 0 ? ` · ${rs(d.digital)} digital` : ""}{Number(d.khata) > 0 ? ` · ${rs(d.khata)} khata` : ""}</span>
                </button>
                {open === d.day && (
                  <ul className="r-day__list">
                    {h.deliveries.filter((x) => x.day === d.day).map((x) => (
                      <li key={x.order_no}>
                        <div><strong>{x.customer}</strong><span>{x.address}</span></div>
                        <div className="r-day__row">
                          {x.status === "DELIVERED"
                            ? <>
                                <span>{x.full_out} full · {x.empties_back} empty</span>
                                {x.full_out > x.empties_back && <span className="r-day__short">{x.full_out - x.empties_back} empty short</span>}
                                <span>{Number(x.cash) + Number(x.digital) > 0 ? rs(Number(x.cash) + Number(x.digital)) : Number(x.khata) > 0 ? "On khata" : "Paid at shop"}</span>
                              </>
                            : <span className="r-day__short">Not delivered{x.reason ? `: ${x.reason}` : ""}</span>}
                        </div>
                      </li>
                    ))}
                  </ul>
                )}
              </li>
            ))}
          </ul>

          <h2 className="r-h">Empties still at customers <span>{h.pending.length}</span></h2>
          {msg && <p className="alert alert--ok">{msg}</p>}
          <p className="muted">Customers you deliver to who still have the shop's bottles. Ask for the empties on your next visit.</p>
          {!h.pending.length && <div className="r-empty"><p>No bottles pending at your customers.</p></div>}
          <ul className="r-done">
            {h.pending.map((c) => (
              <li key={c.customer_id}>
                <div><strong>{c.customer}</strong><span>{c.address}{c.last_delivered ? ` · last ${dayName(c.last_delivered)}` : ""}</span></div>
                <span className="r-pend">
                  <b>{c.bottles_held}</b> bottle{c.bottles_held === 1 ? "" : "s"}
                  {c.phone && <a className="r-btn r-btn--sm" href={`tel:${c.phone.replace(/[^\d+]/g, "")}`} aria-label={`Call ${c.customer}`}><Icon name="phone" size={16} /></a>}
                  <button type="button" className="r-btn r-btn--sm r-btn--go r-collect" onClick={() => { setMsg(""); setCollecting(c); }}>Collect</button>
                </span>
              </li>
            ))}
          </ul>
        </>
      )}
      {collecting && <CollectSheet branchId={branchId} c={collecting} onClose={() => setCollecting(null)}
                                   onDone={(r) => { setCollecting(null); setMsg(`${r.collected} bottle${r.collected === 1 ? "" : "s"} collected${Number(r.deposit_to_account) > 0 ? `; ${rs(r.deposit_to_account)} deposit back to the customer's account` : ""}. Unload them at the shop.`); setReload((n) => n + 1); }} />}
    </div>
  );
}

export default function RiderApp({ user, branch, onLogout }) {
  const branchId = branch.branch_id;
  const company = useCompanyName();
  const [orders, setOrders] = useState([]);
  const [me, setMe] = useState(null);
  const [open, setOpen] = useState(null);
  const [tab, setTab] = useState("today");
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const [online, setOnline] = useState(typeof navigator === "undefined" ? true : navigator.onLine);
  const [toast, setToast] = useState("");
  const [modal, setModal] = useState(null);      // pw | profile | mfa
  const [pickup, setPickup] = useState(null);    // collect-first order being picked up
  const seen = useRef(null);
  const install = useInstall();

  const load = useCallback(() => {
    Promise.all([api.deliveries(branchId), api.riders(branchId)])
      .then(([o, r]) => {
        // a new order given to me while the app is open: tell the rider
        const ids = new Set(o.filter((x) => x.status === "ASSIGNED").map((x) => x.order_id));
        if (seen.current) {
          const fresh = [...ids].filter((id) => !seen.current.has(id)).length;
          if (fresh > 0) {
            setToast(`${fresh} new order${fresh === 1 ? "" : "s"} for you`);
            try { navigator.vibrate?.([200, 100, 200]); } catch { /* not supported */ }
          }
        }
        seen.current = ids;
        setOrders(o); setMe(r[0] || null); setError("");
      })
      .catch((e) => setError(e.message))
      .finally(() => setLoading(false));
  }, [branchId]);

  useEffect(() => {
    load();
    const t = setInterval(load, 45000);                     // pick up newly assigned orders
    const onFocus = () => document.visibilityState === "visible" && load();
    const up = () => { setOnline(true); load(); };
    const down = () => setOnline(false);
    document.addEventListener("visibilitychange", onFocus);
    window.addEventListener("online", up);
    window.addEventListener("offline", down);
    return () => { clearInterval(t); document.removeEventListener("visibilitychange", onFocus);
                   window.removeEventListener("online", up); window.removeEventListener("offline", down); };
  }, [load]);
  useEffect(() => { if (!toast) return undefined; const t = setTimeout(() => setToast(""), 5000); return () => clearTimeout(t); }, [toast]);

  const todo = orders.filter((o) => o.status === "ASSIGNED");
  const done = orders.filter((o) => o.status !== "ASSIGNED");
  const collected = done.reduce((a, o) => a + (Number(o.paid_amount) || 0), 0);

  return (
    <div className="r-app">
      <DemoBanner />
      <header className="r-bar">
        <div className="r-bar__brand">
          <BrandLogo size={34} />
          <div><strong>{company}</strong><span>Rider · {branch.name}</span></div>
        </div>
        <RiderBell branchId={branchId} onGoToday={() => setTab("today")} onNew={setToast} />
        <button type="button" className="r-bar__icon" onClick={load} aria-label="Refresh"><Icon name="refresh" size={20} /></button>
        <button type="button" className="r-bar__me" onClick={() => setTab("me")} aria-label="My account">
          <Avatar name={user.full_name} photoKey={user.photo_key} size={36} />
        </button>
      </header>

      {!online && <div className="r-offline">No internet. Showing the last list; it updates when you are back online.</div>}
      {toast && <button type="button" className="r-toast" onClick={() => { setToast(""); setTab("today"); }}>{toast}</button>}

      <main className="r-body">
        {error && <p className="alert alert--error">{error}</p>}

        {tab === "today" && (
          <>
            {me && (
              <div className="r-figs">
                <div><span>Full on vehicle</span><strong>{me.filled_on_vehicle}</strong></div>
                <div><span>Empties</span><strong>{me.empty_on_vehicle}</strong></div>
                <div><span>Cash with you</span><strong>{rs(me.cash_to_hand_in)}</strong></div>
              </div>
            )}
            <h2 className="r-h">To deliver <span>{todo.length}</span></h2>
            {loading && <p className="muted">Loading…</p>}
            {!loading && !todo.length && (
              <div className="r-empty"><Icon name="truck" size={30} /><p>All done for now. New orders appear here by themselves.</p></div>
            )}
            <ol className="r-stops">
              {todo.map((o, i) => <StopCard key={o.order_id} o={o} n={i + 1} onDeliver={setOpen} onPickup={setPickup} />)}
            </ol>
          </>
        )}

        {tab === "done" && (
          <>
            <h2 className="r-h">Done today <span>{done.length}</span></h2>
            <p className="muted">{rs(collected)} collected on these deliveries</p>
            {!done.length && <div className="r-empty"><Icon name="receipt" size={30} /><p>Nothing delivered yet today.</p></div>}
            <ul className="r-done">
              {done.map((o) => (
                <li key={o.order_id} className={o.status === "DELIVERED" ? "" : "is-failed"}>
                  <div><strong>{o.customer_name}</strong><span>{[o.address_line, o.area].filter(Boolean).join(", ")}</span></div>
                  <span className="r-done__state">
                    {o.status === "DELIVERED"
                      ? (Number(o.paid_amount) > 0 ? `${rs(o.paid_amount)} collected` : o.payment_plan === "KHATA" ? "On khata" : "Delivered")
                      : `Not delivered${o.failure_reason ? `: ${o.failure_reason}` : ""}`}
                  </span>
                </li>
              ))}
            </ul>
          </>
        )}

        {tab === "history" && <RiderHistory branchId={branchId} />}

        {tab === "me" && (
          <div className="r-me">
            <div className="r-me__card">
              <Avatar name={user.full_name} photoKey={user.photo_key} size={64} />
              <div><strong>{user.full_name}</strong><span>{user.profile_name || "Rider"} · {branch.name}</span></div>
            </div>
            <Suspense fallback={null}><RiderWeek refreshKey={done.length} /></Suspense>
            {install.can && (
              <button type="button" className="r-row r-row--accent" onClick={install.prompt}>
                <Icon name="download" size={20} /><span>Install the app on this phone</span></button>
            )}
            {!install.installed && !install.can && (
              <p className="r-hint">
                {install.ios
                  ? <>Install on iPhone: in Safari tap <strong>Share</strong>, then <strong>Add to Home Screen</strong>.</>
                  : <>Install on Android: in Chrome tap the <strong>⋮ menu</strong>, then <strong>Install app</strong> (or Add to Home screen).</>}
                {!install.secure && <><br /><span className="muted">The full app (works when the signal drops, opens like an app) needs the secure https address of your server.</span></>}
              </p>
            )}
            {install.installed && <p className="r-hint">Installed: open it from the home screen icon.</p>}
            <a className="r-row r-row--accent" href="/app/#rider" style={{ textDecoration: "none" }}><Icon name="download" size={20} /><span>Download the Android app</span></a>
            <div className="r-list">
              <button type="button" className="r-row" onClick={() => setModal("profile")}><Icon name="user" size={20} /><span>My profile and photo</span></button>
              <button type="button" className="r-row" onClick={() => setModal("pw")}><Icon name="key" size={20} /><span>Change password</span></button>
              <button type="button" className="r-row" onClick={() => setModal("mfa")}><Icon name="shield" size={20} /><span>Two-step sign-in</span></button>
              <div className="r-row r-row--plain"><Icon name="sun" size={20} /><ModeSwitch /></div>
              <div className="r-row r-row--plain"><Icon name="globe" size={20} /><LangSwitch /></div>
              <button type="button" className="r-row r-row--danger" onClick={onLogout}><Icon name="logout" size={20} /><span>Sign out</span></button>
            </div>
            <p className="app-version">{APP_VERSION}</p>
          </div>
        )}
      </main>

      <nav className="r-tabs" aria-label="Rider">
        {[["today", "Today", "truck", todo.length], ["done", "Done", "receipt", done.length], ["history", "History", "chart", 0], ["me", "Me", "user", 0]].map(([id, label, icon, count]) => (
          <button key={id} type="button" className={tab === id ? "is-on" : ""} aria-current={tab === id ? "page" : undefined} onClick={() => setTab(id)}>
            <span className="r-tabs__icon"><Icon name={icon} size={22} />{count > 0 && <i className={id === "today" ? "" : "is-quiet"}>{count}</i>}</span>{label}
          </button>
        ))}
      </nav>

      {modal === "pw" && <ChangePasswordModal onClose={() => setModal(null)} />}
      {modal === "profile" && <ProfileModal onClose={() => setModal(null)} />}
      {modal === "mfa" && <MfaModal user={user} onClose={() => setModal(null)} />}
      {open && <DeliverySheet order={open} branchId={branchId} onClose={() => setOpen(null)} onDone={load} />}
      {pickup && <PickupSheet order={pickup} onClose={() => setPickup(null)}
                              onDone={(r) => { setPickup(null); setToast(`${r.empties_picked} empties collected. Bring them to the shop for refilling.`); load(); }} />}
    </div>
  );
}
