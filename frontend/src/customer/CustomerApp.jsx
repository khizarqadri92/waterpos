import { useCallback, useEffect, useRef, useState } from "react";
import Icon from "../components/Icon.jsx";
import Modal from "../components/Modal.jsx";
import ModeSwitch from "../components/ModeSwitch.jsx";
import LangSwitch from "../components/LangSwitch.jsx";
import { useInstall } from "../pwa.js";
import { applyTheme } from "../theme.js";

// ---------------------------------------------------------------- server calls (customer session)
const TOKEN_KEY = "waterpos.customerSession";
const getToken = () => { try { return localStorage.getItem(TOKEN_KEY); } catch { return null; } };
const setToken = (t) => { try { t ? localStorage.setItem(TOKEN_KEY, t) : localStorage.removeItem(TOKEN_KEY); } catch { /* private mode */ } };

async function call(method, path, body) {
  let res;
  try {
    res = await fetch(`/api/v1${path}`, {
      method,
      headers: { "Content-Type": "application/json", ...(getToken() ? { Authorization: `Bearer ${getToken()}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch {
    throw Object.assign(new Error(navigator.onLine === false ? "No internet on this phone." : "Can't reach the shop's system. Try again."), { status: 0 });
  }
  if (res.status === 204) return null;
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(data?.error?.message || data?.detail || "Something went wrong"), { status: res.status });
  return data;
}

const rs = (n) => `Rs ${Math.round(Number(n) || 0).toLocaleString("en-PK")}`;
const day = (d) => new Date(String(d).length === 10 ? `${d}T00:00:00` : d).toLocaleDateString("en-PK", { day: "numeric", month: "short" });
const when = (d) => new Date(d).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
const isoDay = (plus = 0) => { const d = new Date(); d.setDate(d.getDate() + plus); return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10); };

const KIND = { REFILL: "Water order", BOTTLE_PICKUP: "Bottle pickup", COMPLAINT: "Complaint", MESSAGE: "Message" };
const ENTRY = { OPENING: "Opening balance", SALE: "Purchase", PAYMENT: "Payment", DEPOSIT_REFUND: "Deposit returned", ADJUSTMENT: "Adjustment", VOID: "Cancelled" };

function balanceText(b) {
  const n = Number(b) || 0;
  if (n > 0) return { text: `You owe ${rs(n)}`, tone: "owe" };
  if (n < 0) return { text: `Advance ${rs(-n)}`, tone: "adv" };
  return { text: "Account clear", tone: "ok" };
}

// where a request is: sent → confirmed → with rider → delivered
function progress(r) {
  if (r.status === "CANCELLED") return { step: -1, label: "Cancelled by you" };
  if (r.status === "REJECTED") return { step: -1, label: "Not possible" };
  if (r.kind !== "REFILL") return r.status === "NEW" ? { step: 0, label: "Sent to the shop" } : { step: 3, label: "Answered" };
  if (r.status === "NEW") return { step: 0, label: "Sent: waiting for the shop" };
  if (r.order_status === "DELIVERED") return { step: 3, label: `Delivered${r.delivered_at ? ` ${when(r.delivered_at)}` : ""}` };
  if (r.order_status === "ASSIGNED") return { step: 2, label: `On the way${r.rider ? ` with ${r.rider}` : ""}` };
  if (r.order_status === "FAILED") return { step: 1, label: "Rider could not deliver: the shop will call you" };
  if (r.order_status === "CANCELLED") return { step: -1, label: "Order cancelled by the shop" };
  return { step: 1, label: "Confirmed by the shop" };
}

// group a list (newest first) under date headings: Today, Yesterday, 14 Oct…
function dayLabel(iso) {
  const d = new Date(iso); const t = new Date();
  const k = (x) => `${x.getFullYear()}-${x.getMonth()}-${x.getDate()}`;
  const y = new Date(); y.setDate(t.getDate() - 1);
  if (k(d) === k(t)) return "Today";
  if (k(d) === k(y)) return "Yesterday";
  return d.toLocaleDateString("en-PK", { weekday: "short", day: "numeric", month: "short", ...(d.getFullYear() !== t.getFullYear() ? { year: "numeric" } : {}) });
}
function ByDay({ items, at, render }) {
  const groups = [];
  for (const x of items) {
    const label = dayLabel(at(x));
    if (!groups.length || groups[groups.length - 1].label !== label) groups.push({ label, rows: [] });
    groups[groups.length - 1].rows.push(x);
  }
  return groups.map((g) => (
    <section key={g.label} className="cu-day">
      <h3 className="cu-day__h">{g.label}</h3>
      <ul className="cu-list">{g.rows.map(render)}</ul>
    </section>
  ));
}

const METHOD = { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", BANK: "Bank transfer" };
const CLAIM = { PENDING: "Waiting for the shop to confirm", CONFIRMED: "Confirmed by the shop", REJECTED: "Not found by the shop", CANCELLED: "Cancelled" };

// one monthly bill: like the printed bill, with "Pay this bill"
function BillView({ billId, onClose, onPay }) {
  const [b, setB] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => { call("GET", `/customer/bills/${billId}`).then(setB).catch((e) => setError(e.message)); }, [billId]);
  const s = b?.snapshot || {};
  const pending = b?.claims?.find((c) => c.status === "PENDING");
  return (
    <Modal title={b ? `Bill ${b.bill_no}` : "Bill"} onClose={onClose}>
      {!b ? <p className="cu-muted">{error || "Loading…"}</p> : (
        <div className="cu-bill">
          <div className="cu-bill__head">
            {b.company?.has_logo && <img src={`/api/v1/public/company/logo?v=${b.company.logo_version}`} alt="" />}
            <div><strong>{b.company?.name}</strong><span>{b.branch?.name}{b.branch?.phone ? ` · ${b.branch.phone}` : ""}</span></div>
          </div>
          <div className="cu-bill__period">
            <span>{day(b.period_from)} to {day(b.period_to)}</span>
            <span className={`cu-bill__status ${Number(b.remaining) <= 0 ? "is-ok" : b.overdue ? "is-bad" : "is-warn"}`}>
              {Number(b.remaining) <= 0 ? "Paid" : b.overdue ? "Overdue" : `Pay by ${day(b.due_date)}`}</span>
          </div>
          {(s.sales || []).length > 0 && (
            <table className="cu-bill__table">
              <thead><tr><th>Date</th><th>Items</th><th className="num">Amount</th></tr></thead>
              <tbody>{s.sales.map((x, i) => <tr key={i}><td>{day(x.date)}</td><td>{x.items}</td><td className="num">{rs(x.amount)}</td></tr>)}</tbody>
            </table>
          )}
          {s.water && <p className="cu-muted">{s.water.bottles_out} bottles delivered, {s.water.empties_in} empties back this period</p>}
          <dl className="cu-bill__sum">
            <div><dt>Previous balance</dt><dd>{rs(s.opening)}</dd></div>
            <div><dt>Purchases</dt><dd>{rs(s.charges)}</dd></div>
            <div><dt>Payments and credits</dt><dd>− {rs(s.credits)}</dd></div>
            <div className="is-total"><dt>Amount due</dt><dd>{rs(b.amount_due)}</dd></div>
            {Number(b.paid_amount) > 0 && <div><dt>Paid on this bill</dt><dd>− {rs(b.paid_amount)}</dd></div>}
            <div className="is-total"><dt>Still to pay</dt><dd>{rs(b.remaining)}</dd></div>
          </dl>
          {b.payments.length > 0 && (
            <div className="cu-bill__pays"><strong>Payments received</strong>
              {b.payments.map((x, i) => <div key={i}><span>{when(x.date)} · {METHOD[x.method] || x.method}{x.reference ? ` · ${x.reference}` : ""}</span><b>{rs(x.amount)}</b></div>)}
            </div>
          )}
          {b.claims.length > 0 && (
            <div className="cu-bill__pays"><strong>Payments you sent</strong>
              {b.claims.map((x, i) => <div key={i}><span>{when(x.created_at)} · {METHOD[x.method]}{x.reference ? ` · ${x.reference}` : ""} · {CLAIM[x.status]}{x.reply ? `: ${x.reply}` : ""}</span><b>{rs(x.amount)}</b></div>)}
            </div>
          )}
          {Number(b.remaining) > 0 && (pending
            ? <p className="alert alert--warn">Your payment of {rs(pending.amount)} is waiting for the shop to confirm.</p>
            : <button type="button" className="btn btn--primary cu-big" onClick={() => onPay(b)}>Pay this bill</button>)}
        </div>
      )}
    </Modal>
  );
}

// how the customer pays: cash to the rider / at the shop, JazzCash, Easypaisa or bank
function PaySheet({ bill, accounts, onClose, onSent }) {
  const opts = [["CASH", "Cash", "Give it to the rider or pay at the shop"],
    ...(accounts?.jazzcash ? [["JAZZCASH", "JazzCash", accounts.jazzcash]] : []),
    ...(accounts?.easypaisa ? [["EASYPAISA", "Easypaisa", accounts.easypaisa]] : []),
    ...(accounts?.bank ? [["BANK", "Bank transfer", accounts.bank]] : [])];
  const [method, setMethod] = useState(opts.length > 1 ? opts[1][0] : "CASH");
  const [amount, setAmount] = useState(String(Math.round(Number(bill.remaining))));
  const [ref, setRef] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const chosen = opts.find((o) => o[0] === method);
  async function send() {
    setBusy(true); setError("");
    try {
      await call("POST", "/customer/payments", { bill_id: bill.bill_id, method, amount: Number(amount), reference: ref || null });
      onSent(method === "CASH" ? "Noted. Pay the cash to the rider or at the shop; the bill clears when the shop confirms."
                               : "Payment sent. The bill clears as soon as the shop confirms it.");
    } catch (e) { setError(e.message); setBusy(false); }
  }
  return (
    <Modal title={`Pay ${rs(bill.remaining)}`} onClose={busy ? null : onClose}>
      <div className="cu-sheet">
        <fieldset className="cu-fs"><legend>How will you pay?</legend>
          {opts.map(([id, label, info]) => (
            <label key={id} className={`cu-opt ${method === id ? "is-on" : ""}`}>
              <input type="radio" name="m" checked={method === id} onChange={() => setMethod(id)} />
              <span><b>{label}</b><br /><small className="cu-muted">{info}</small></span>
            </label>
          ))}
        </fieldset>
        {method !== "CASH" && (
          <div className="cu-card cu-payto">
            <span>Send the money to</span><strong>{chosen?.[2]}</strong>
            <button type="button" className="btn btn--ghost btn--sm" onClick={() => navigator.clipboard?.writeText(chosen?.[2] || "")}>Copy</button>
            {accounts?.note && <small className="cu-muted">{accounts.note}</small>}
          </div>
        )}
        <label className="field"><span>Amount</span>
          <input type="number" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
        {method !== "CASH" && (
          <label className="field"><span>Transaction ID (from your {chosen?.[1]} message)</span>
            <input value={ref} onChange={(e) => setRef(e.target.value)} placeholder="e.g. 012345678901" /></label>
        )}
        {error && <p className="alert alert--error">{error}</p>}
        <button type="button" className="btn btn--primary cu-big" disabled={busy || !(Number(amount) > 0) || (method !== "CASH" && ref.trim().length < 4)} onClick={send}>
          {busy ? "Sending…" : method === "CASH" ? "I will pay cash" : "I have paid"}</button>
        <p className="cu-muted cu-center">The shop checks the payment and then marks the bill paid.</p>
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------- sign in
function SignIn({ shop, onIn }) {
  const [phone, setPhone] = useState("");
  const [pin, setPin] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function submit(e) {
    e.preventDefault();
    setBusy(true); setError("");
    try { const r = await call("POST", "/customer/login", { phone, pin }); setToken(r.access_token); onIn(); }
    catch (err) { setError(err.message); setBusy(false); }
  }
  return (
    <main className="cu-signin">
      <LangSwitch className="cu-lang" />
      <div className="cu-brand">
        {shop?.has_logo ? <img src={`/api/v1/public/company/logo?v=${shop.logo_version}`} alt="" /> :
          <span className="cu-brand__drop"><Icon name="bottle" size={26} /></span>}
        <strong>{shop?.name || "Water"}</strong>
      </div>
      <h1>Order water from your phone</h1>
      <p className="cu-muted">See your account, bills and bottles, and follow your delivery.</p>
      <form onSubmit={submit} className="cu-card cu-form">
        <label className="field"><span>Mobile number</span>
          <input type="tel" inputMode="tel" autoComplete="tel" value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="03xx-xxxxxxx" /></label>
        <label className="field"><span>PIN</span>
          <input type="password" inputMode="numeric" autoComplete="current-password" maxLength={8} value={pin}
                 onChange={(e) => setPin(e.target.value.replace(/\D/g, ""))} placeholder="6-digit PIN from the shop" /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button className="btn btn--primary cu-big" disabled={busy || phone.length < 7 || pin.length < 4}>{busy ? "Signing in…" : "Sign in"}</button>
      </form>
      <a className="btn btn--ghost cu-center" href="/app/#customer">Download the Android app</a>
      <p className="cu-muted cu-center">No PIN yet? Ask the shop{shop?.phone ? ` (${shop.phone})` : ""} to give you app access.</p>
    </main>
  );
}

// ---------------------------------------------------------------- order water
function OrderSheet({ home, onClose, onSent }) {
  const [qty, setQty] = useState(() => Object.fromEntries(home.products.map((p, i) => [p.product_id, i === 0 ? 1 : 0])));
  const [addr, setAddr] = useState(home.addresses.find((a) => a.is_default)?.address_id || home.addresses[0]?.address_id || null);
  const [date, setDate] = useState(isoDay(0));
  const [slot, setSlot] = useState("");
  const [empties, setEmpties] = useState("AT_DOOR");
  const [pay, setPay] = useState(home.customer.khata !== "PAY_NOW" ? "KHATA" : "ON_DELIVERY");
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const total = home.products.reduce((a, p) => a + (qty[p.product_id] || 0) * Number(p.price), 0);
  const count = Object.values(qty).reduce((a, n) => a + n, 0);
  const set = (id, n) => setQty({ ...qty, [id]: Math.max(0, Math.min(50, n)) });

  async function send() {
    setBusy(true); setError("");
    try {
      await call("POST", "/customer/requests", {
        kind: "REFILL", lines: home.products.filter((p) => qty[p.product_id] > 0).map((p) => ({ product_id: p.product_id, qty: qty[p.product_id] })),
        address_id: addr, wanted_date: date, time_slot: slot || null, empties, pay, notes: notes || null,
      });
      onSent("Your order is sent. The shop will confirm it shortly.");
    } catch (e) { setError(e.message); setBusy(false); }
  }

  return (
    <Modal title="Order water" onClose={busy ? null : onClose}>
      <div className="cu-sheet">
        <ul className="cu-items">
          {home.products.map((p) => (
            <li key={p.product_id}>
              <div><strong>{p.name}</strong><span>{rs(p.price)} each</span></div>
              <div className="stepper">
                <button type="button" onClick={() => set(p.product_id, (qty[p.product_id] || 0) - 1)} aria-label={`One less ${p.name}`}>−</button>
                <input type="number" min="0" value={qty[p.product_id] || 0} onChange={(e) => set(p.product_id, Number(e.target.value) || 0)} aria-label={p.name} />
                <button type="button" onClick={() => set(p.product_id, (qty[p.product_id] || 0) + 1)} aria-label={`One more ${p.name}`}>+</button>
              </div>
            </li>
          ))}
        </ul>

        {home.addresses.length > 0 && (
          <fieldset className="cu-fs"><legend>Deliver to</legend>
            {home.addresses.map((a) => (
              <label key={a.address_id} className={`cu-opt ${addr === a.address_id ? "is-on" : ""}`}>
                <input type="radio" name="addr" checked={addr === a.address_id} onChange={() => setAddr(a.address_id)} />
                <span><b>{a.label}</b> {a.text}</span>
              </label>
            ))}
          </fieldset>
        )}

        <fieldset className="cu-fs"><legend>When</legend>
          <div className="chips">
            <button type="button" className={`chip ${date === isoDay(0) ? "is-on" : ""}`} onClick={() => setDate(isoDay(0))}>Today</button>
            <button type="button" className={`chip ${date === isoDay(1) ? "is-on" : ""}`} onClick={() => setDate(isoDay(1))}>Tomorrow</button>
          </div>
          <div className="chips">
            {[["", "Any time"], ["Morning", "Morning"], ["Afternoon", "Afternoon"], ["Evening", "Evening"]].map(([v, l]) => (
              <button key={l} type="button" className={`chip ${slot === v ? "is-on" : ""}`} onClick={() => setSlot(v)}>{l}</button>
            ))}
          </div>
        </fieldset>

        <fieldset className="cu-fs"><legend>Empty bottles</legend>
          <label className={`cu-opt ${empties === "AT_DOOR" ? "is-on" : ""}`}><input type="radio" name="emp" checked={empties === "AT_DOOR"} onChange={() => setEmpties("AT_DOOR")} />
            <span>I will give my empty bottles to the rider</span></label>
          <label className={`cu-opt ${empties === "NONE" ? "is-on" : ""}`}><input type="radio" name="emp" checked={empties === "NONE"} onChange={() => setEmpties("NONE")} />
            <span>I have no empty bottles (bottle deposit or price is added)</span></label>
        </fieldset>

        <fieldset className="cu-fs"><legend>Payment</legend>
          <label className={`cu-opt ${pay === "ON_DELIVERY" ? "is-on" : ""}`}><input type="radio" name="pay" checked={pay === "ON_DELIVERY"} onChange={() => setPay("ON_DELIVERY")} />
            <span>Pay the rider (cash, JazzCash or Easypaisa)</span></label>
          {home.customer.khata !== "PAY_NOW" && (
            <label className={`cu-opt ${pay === "KHATA" ? "is-on" : ""}`}><input type="radio" name="pay" checked={pay === "KHATA"} onChange={() => setPay("KHATA")} />
              <span>Add to my khata</span></label>
          )}
        </fieldset>

        <label className="field"><span>Note for the shop (optional)</span>
          <input value={notes} onChange={(e) => setNotes(e.target.value)} maxLength={300} placeholder="Gate number, call before coming…" /></label>

        <div className="cu-total"><span>About {rs(total)}</span><small>Delivery charge and bottles are confirmed on delivery.</small></div>
        {error && <p className="alert alert--error">{error}</p>}
        <button type="button" className="btn btn--primary cu-big" disabled={busy || count === 0} onClick={send}>{busy ? "Sending…" : "Send order"}</button>
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------- other requests
function OtherRequest({ kind, onClose, onSent }) {
  const [notes, setNotes] = useState("");
  const [bottles, setBottles] = useState(1);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function send() {
    setBusy(true); setError("");
    try {
      await call("POST", "/customer/requests", { kind, notes: notes || null, bottles: kind === "BOTTLE_PICKUP" ? bottles : null });
      onSent("Sent. The shop will reply here.");
    } catch (e) { setError(e.message); setBusy(false); }
  }
  return (
    <Modal title={KIND[kind]} onClose={busy ? null : onClose}>
      <div className="cu-sheet">
        {kind === "BOTTLE_PICKUP" && (
          <div className="field"><span>How many empty bottles should the rider collect?</span>
            <div className="stepper">
              <button type="button" onClick={() => setBottles(Math.max(1, bottles - 1))} aria-label="One less">−</button>
              <input type="number" min="1" value={bottles} onChange={(e) => setBottles(Math.max(1, Number(e.target.value) || 1))} aria-label="Bottles" />
              <button type="button" onClick={() => setBottles(bottles + 1)} aria-label="One more">+</button>
            </div></div>
        )}
        <label className="field"><span>{kind === "BOTTLE_PICKUP" ? "Note (optional)" : kind === "COMPLAINT" ? "What went wrong?" : "Your message"}</span>
          <textarea rows={4} maxLength={500} value={notes} onChange={(e) => setNotes(e.target.value)} /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button type="button" className="btn btn--primary cu-big" disabled={busy || (kind !== "BOTTLE_PICKUP" && notes.trim().length < 2)} onClick={send}>
          {busy ? "Sending…" : "Send"}</button>
      </div>
    </Modal>
  );
}

const SOURCE = { APP: "Ordered in the app", SHOP: "Ordered by phone or at the shop" };
function orderProgress(o) {
  if (o.status === "DELIVERED") return { step: 3, label: `Delivered${o.delivered_at ? ` ${when(o.delivered_at)}` : ""}` };
  if (o.status === "ASSIGNED") return { step: 2, label: o.pickup_first && !o.empties_picked ? `Rider coming to collect your empties${o.rider ? ` (${o.rider})` : ""}` : `On the way${o.rider ? ` with ${o.rider}` : ""}` };
  if (o.status === "FAILED") return { step: 1, label: `Could not deliver${o.reason ? `: ${o.reason}` : ""}. The shop will call you.` };
  if (o.status === "CANCELLED") return { step: -1, label: "Cancelled" };
  return { step: 1, label: o.empties_picked ? "Empties collected: being refilled" : "Confirmed by the shop" };
}

// a delivery order, whether it was ordered in the app, by phone or at the shop
function OrderCard({ o }) {
  const p = orderProgress(o);
  return (
    <li className="cu-card cu-req">
      <div className="cu-req__top"><strong>Water delivery</strong><small>{when(o.created_at)}</small></div>
      <div>{o.items}{o.time_slot ? ` · ${o.time_slot}` : ""}{o.total ? ` · ${rs(o.total)}` : ""}</div>
      <span className={`cu-src cu-src--${o.source.toLowerCase()}`}>{SOURCE[o.source] || ""}</span>
      {p.step >= 0 && (
        <ol className="cu-steps" aria-label="Progress">
          {["Ordered", "Confirmed", "On the way", "Delivered"].map((s, i) => <li key={s} className={i <= p.step ? "is-done" : ""}>{s}</li>)}
        </ol>
      )}
      <div className={`cu-req__state ${p.step < 0 ? "is-off" : ""}`}>{p.label}</div>
      {o.reply && <div className="cu-reply"><b>Shop:</b> {o.reply}</div>}
    </li>
  );
}

function PurchaseCard({ p }) {
  const unpaid = Number(p.total) - Number(p.paid);
  return (
    <li className="cu-card cu-req">
      <div className="cu-req__top"><strong>Bought at the shop</strong><small>{when(p.at)}</small></div>
      <div>{p.items}</div>
      <div className="cu-req__state is-off">{p.status === "VOIDED" ? "Cancelled" : `${rs(p.total)}${unpaid > 0.5 ? ` · ${rs(unpaid)} on khata` : " · paid"}`}</div>
    </li>
  );
}

function RequestCard({ r, onCancel }) {
  const p = progress(r);
  return (
    <li className="cu-card cu-req">
      <div className="cu-req__top">
        <strong>{KIND[r.kind]}</strong><small>{when(r.created_at)}</small>
      </div>
      {r.kind === "REFILL" && <div>{r.lines.map((l) => `${l.qty} × ${l.name}`).join(", ")}{r.time_slot ? ` · ${r.time_slot}` : ""}</div>}
      {r.kind === "BOTTLE_PICKUP" && <div>{r.bottles} empty bottle{r.bottles === 1 ? "" : "s"} to collect</div>}
      {r.notes && r.kind !== "REFILL" && <div className="cu-muted">{r.notes}</div>}
      {r.kind === "REFILL" && p.step >= 0 && (
        <ol className="cu-steps" aria-label="Progress">
          {["Sent", "Confirmed", "On the way", "Delivered"].map((s, i) => <li key={s} className={i <= p.step ? "is-done" : ""}>{s}</li>)}
        </ol>
      )}
      <div className={`cu-req__state ${p.step < 0 ? "is-off" : ""}`}>{p.label}</div>
      {r.reply && r.status !== "NEW" && <div className="cu-reply"><b>Shop:</b> {r.reply}</div>}
      {r.status === "NEW" && <button type="button" className="btn btn--ghost btn--sm" onClick={() => onCancel(r)}>Cancel request</button>}
    </li>
  );
}

// ---------------------------------------------------------------- the app
export default function CustomerApp() {
  const [shop, setShop] = useState(null);
  const [signedIn, setSignedIn] = useState(!!getToken());
  const [home, setHome] = useState(null);
  const [tab, setTab] = useState("home");
  const [sheet, setSheet] = useState(null);           // ORDER | BOTTLE_PICKUP | COMPLAINT | MESSAGE | PIN
  const [toast, setToast] = useState("");
  const [error, setError] = useState("");
  const install = useInstall();
  const seen = useRef(null);
  const [hideInstall, setHideInstall] = useState(() => { try { return localStorage.getItem("waterpos.cuInstallHidden") === "1"; } catch { return false; } });

  useEffect(() => {
    fetch("/api/v1/public/company").then((r) => r.json()).then((c) => { setShop(c); if (c.theme) applyTheme(c.theme); document.title = c.name || "My Water"; }).catch(() => {});
  }, []);

  const load = useCallback(() => call("GET", "/customer/home").then((h) => {
    // tell the customer when the shop moves a request on
    const now = {
      ...Object.fromEntries(h.requests.map((r) => [`r${r.request_id}`, r.status])),
      ...Object.fromEntries(h.orders.map((o) => [`o${o.order_id}`, o.status])),
    };
    const topNote = h.notifications?.items?.[0]?.id || 0;
    if (seen.current) {
      const fresh = (h.notifications?.items || []).find((n) => n.id > (seen.current.note || 0));
      const r = h.requests.find((x) => seen.current[`r${x.request_id}`] && seen.current[`r${x.request_id}`] !== now[`r${x.request_id}`] && x.status !== "ACCEPTED");
      const o = h.orders.find((x) => seen.current[`o${x.order_id}`] !== now[`o${x.order_id}`]);
      const msg = fresh ? `${fresh.title}${fresh.body ? `${/[.!?]$/.test(fresh.title) ? " " : ": "}${fresh.body}` : ""}`
        : o ? `Water delivery: ${orderProgress(o).label}` : r ? `${KIND[r.kind]}: ${progress(r).label}` : "";
      if (msg) { setToast(msg); try { navigator.vibrate?.([150, 80, 150]); } catch { /* no */ } }
    }
    seen.current = { ...now, note: topNote };
    setHome(h); setError("");
  }).catch((e) => {
    if (e.status === 401) { setToken(null); setSignedIn(false); setHome(null); }
    else setError(e.message);
  }), []);

  useEffect(() => {
    if (!signedIn) return undefined;
    load();
    const t = setInterval(load, 30000);
    const vis = () => document.visibilityState === "visible" && load();
    document.addEventListener("visibilitychange", vis);
    return () => { clearInterval(t); document.removeEventListener("visibilitychange", vis); };
  }, [signedIn, load]);
  useEffect(() => { if (!toast) return undefined; const t = setTimeout(() => setToast(""), 6000); return () => clearTimeout(t); }, [toast]);

  const [bell, setBell] = useState(false);
  const [billOpen, setBillOpen] = useState(null);
  const [paying, setPaying] = useState(null);
  async function openBell() {
    setBell(true);
    if (home?.notifications?.unread) {
      await call("POST", "/customer/notifications/read").catch(() => {});
      setHome((h) => h && { ...h, notifications: { ...h.notifications, unread: 0 } });
    }
  }

  if (!signedIn) return <SignIn shop={shop} onIn={() => setSignedIn(true)} />;
  if (!home) return <main className="cu-signin"><p className="cu-muted">{error || "Loading…"}</p></main>;

  const bal = balanceText(home.balance);
  // requests that became orders show as orders; the rest (waiting, answered, not possible) stay as requests
  const reqs = home.requests.filter((r) => r.status !== "ACCEPTED");
  const openReqs = reqs.filter((r) => r.status === "NEW");
  const openOrders = home.orders.filter((o) => o.status === "PENDING" || o.status === "ASSIGNED");
  const open = [...openReqs, ...openOrders];
  const unpaidBills = home.bills.filter((b) => Number(b.remaining) > 0).length;
  const timeline = [
    ...reqs.map((r) => ({ at: r.created_at, key: `r${r.request_id}`, el: <RequestCard key={`r${r.request_id}`} r={r} onCancel={cancel} /> })),
    ...home.orders.map((o) => ({ at: o.created_at, key: `o${o.order_id}`, el: <OrderCard key={`o${o.order_id}`} o={o} /> })),
    ...home.purchases.map((p) => ({ at: p.at, key: `p${p.invoice_no}`, el: <PurchaseCard key={`p${p.invoice_no}`} p={p} /> })),
  ].sort((a, b) => new Date(b.at) - new Date(a.at));
  const sent = (msg) => { setSheet(null); setToast(msg); setTab("orders"); load(); };
  async function cancel(r) {
    if (!window.confirm("Cancel this request?")) return;
    try { await call("POST", `/customer/requests/${r.request_id}/cancel`); load(); } catch (e) { setToast(e.message); }
  }
  const shopTel = (home.shop.phone || "").replace(/[^\d+]/g, "");

  return (
    <div className="cu-app">
      <header className="cu-bar">
        <div className="cu-bar__brand">
          {shop?.has_logo ? <img src={`/api/v1/public/company/logo?v=${shop.logo_version}`} alt="" /> : <span className="cu-brand__drop"><Icon name="bottle" size={20} /></span>}
          <div><strong>{home.shop.name}</strong><span>{home.shop.branch}</span></div>
        </div>
        <div className="cu-bar__right">
          <button type="button" className="cu-bar__icon cu-bell" onClick={openBell}
                  aria-label={`Notifications${home.notifications?.unread ? `, ${home.notifications.unread} new` : ""}`}>
            <Icon name="bell" size={21} />
            {home.notifications?.unread > 0 && <span className="cu-bell__n">{home.notifications.unread > 99 ? "99+" : home.notifications.unread}</span>}
          </button>
          {shopTel && <a className="cu-bar__icon" href={`tel:${shopTel}`} aria-label="Call the shop"><Icon name="phone" size={20} /></a>}
        </div>
      </header>
      {toast && <button type="button" className="cu-toast" onClick={() => setToast("")}>{toast}</button>}

      <main className="cu-body">
        {tab === "home" && (
          <>
            <h1 className="cu-hello">Hello, {home.customer.name.split(" ")[0]}</h1>
            {!install.installed && !hideInstall && (
              <div className="cu-card cu-install-tip">
                <span>Put <b>My Water</b> on your home screen to order in one tap.</span>
                <div><button type="button" className="btn btn--primary btn--sm" onClick={() => (install.can ? install.prompt() : setTab("me"))}>
                  {install.can ? "Install" : "How to install"}</button>
                  <button type="button" className="btn btn--ghost btn--sm" onClick={() => { setHideInstall(true); try { localStorage.setItem("waterpos.cuInstallHidden", "1"); } catch { /* no */ } }}>Later</button></div>
              </div>
            )}
            <div className={`cu-card cu-bal cu-bal--${bal.tone}`}>
              <span>Your account</span><strong>{bal.text}</strong>
              {home.customer.khata === "CREDIT" && Number(home.customer.credit_limit) > 0 && <small>Khata limit {rs(home.customer.credit_limit)}</small>}
              {home.customer.khata === "MONTHLY" && <small>You pay by monthly bill</small>}
            </div>
            {home.bills.filter((b) => Number(b.remaining) > 0).slice(0, 1).map((b) => (
              <button key={b.bill_id} type="button" className={`cu-card cu-billdue ${b.overdue ? "is-overdue" : ""}`} onClick={() => setBillOpen(b.bill_id)}>
                <span><b>Bill to pay: {rs(b.remaining)}</b><small>{day(b.from)} to {day(b.to)} · {b.overdue ? "overdue" : `pay by ${day(b.due_date)}`}</small></span>
                <span className="cu-billdue__go">View and pay</span>
              </button>
            ))}
            <div className="cu-figs">
              <div className="cu-card"><span>Our bottles with you</span><strong>{home.bottles_held}</strong></div>
              <div className="cu-card"><span>Your own bottles</span><strong>{home.bottles_owned}</strong></div>
              <div className="cu-card"><span>Deposit with the shop</span><strong>{rs(home.deposit_held)}</strong></div>
            </div>
            <button type="button" className="cu-order" onClick={() => setSheet("ORDER")} disabled={!home.products.length}>
              <Icon name="truck" size={26} /><span><b>Order water</b><small>Delivered to your door</small></span>
            </button>
            <div className="cu-actions">
              <button type="button" onClick={() => setSheet("BOTTLE_PICKUP")}><Icon name="bottle" size={20} />Collect my empties</button>
              <button type="button" onClick={() => setSheet("COMPLAINT")}><Icon name="alert" size={20} />Complaint</button>
              <button type="button" onClick={() => setSheet("MESSAGE")}><Icon name="bell" size={20} />Message the shop</button>
            </div>
            {open.length > 0 && (
              <>
                <h2 className="cu-h">On the way and waiting</h2>
                <ul className="cu-list">
                  {openOrders.slice(0, 3).map((o) => <OrderCard key={`o${o.order_id}`} o={o} />)}
                  {openReqs.slice(0, 3).map((r) => <RequestCard key={`r${r.request_id}`} r={r} onCancel={cancel} />)}
                </ul>
              </>
            )}
          </>
        )}

        {tab === "orders" && (
          <>
            <h1 className="cu-hello">My orders</h1>
            <p className="cu-muted">Everything you ordered: in the app, by phone or at the shop.</p>
            {!timeline.length && <div className="cu-card cu-empty">Nothing yet. Tap <b>Order water</b> on Home to start.</div>}
            <ByDay items={timeline} at={(x) => x.at} render={(x) => x.el} />
          </>
        )}

        {tab === "bills" && (
          <>
            <h1 className="cu-hello">My bills</h1>
            <p className="cu-muted">Your monthly bills from the shop. Open one to see it and pay.</p>
            {!home.bills.length && <div className="cu-card cu-empty">No bills yet. They appear here at the end of the month.</div>}
            <ul className="cu-list">
              {home.bills.map((b) => {
                const pend = (home.claims || []).find((c) => c.bill_id === b.bill_id && c.status === "PENDING");
                return (
                  <li key={b.bill_no}>
                    <button type="button" className="cu-card cu-row cu-billrow" onClick={() => setBillOpen(b.bill_id)}>
                      <div><strong>{day(b.from)} to {day(b.to)}</strong><span>{b.bill_no}{b.due_date ? ` · pay by ${day(b.due_date)}` : ""}</span>
                        {pend && <span className="is-warn">Payment of {rs(pend.amount)} waiting to be confirmed</span>}</div>
                      <div className="cu-row__amt">
                        <strong>{rs(Number(b.remaining) > 0 ? b.remaining : b.amount_due)}</strong>
                        <span className={Number(b.remaining) <= 0 ? "is-ok" : b.overdue ? "is-bad" : "is-warn"}>
                          {Number(b.remaining) <= 0 ? "Paid" : b.overdue ? "Overdue" : "To pay"}</span>
                      </div>
                    </button>
                  </li>
                );
              })}
            </ul>
          </>
        )}

        {tab === "account" && (
          <>
            <h1 className="cu-hello">My account</h1>
            <div className={`cu-card cu-bal cu-bal--${bal.tone}`}><span>Balance now</span><strong>{bal.text}</strong></div>
            <h2 className="cu-h">Recent entries</h2>
            {!home.entries.length && <div className="cu-card cu-empty">No entries yet.</div>}
            <ByDay items={home.entries} at={(e) => e.at} render={(e, i) => (
                <li key={`${e.at}${i}`} className="cu-card cu-row">
                  <div><strong>{ENTRY[e.type] || e.type}</strong><span>{when(e.at)}{e.ref ? ` · ${e.ref}` : ""}</span></div>
                  <div className="cu-row__amt">
                    {Number(e.debit) > 0 ? <strong>{rs(e.debit)}</strong> : <strong className="is-ok">− {rs(e.credit)}</strong>}
                  </div>
                </li>
              )} />
          </>
        )}

        {tab === "me" && (
          <>
            <h1 className="cu-hello">{home.customer.name}</h1>
            <p className="cu-muted">{home.customer.phone} · {home.customer.code}</p>
            <InstallBox install={install} />
            <a className="btn btn--ghost cu-big cu-apk" href="/app/#customer">Download the Android app (.apk)</a>
            <div className="cu-card cu-menu">
              {shopTel && <a href={`tel:${shopTel}`}><Icon name="phone" size={20} /><span>Call the shop ({home.shop.phone})</span></a>}
              {shopTel && <a href={`https://wa.me/92${shopTel.replace(/^0/, "")}`} target="_blank" rel="noreferrer"><Icon name="bell" size={20} /><span>WhatsApp the shop</span></a>}
              <button type="button" onClick={() => setSheet("PIN")}><Icon name="key" size={20} /><span>Change my PIN</span></button>
              <div className="cu-menu__plain"><ModeSwitch /></div>
              <div className="cu-menu__plain"><LangSwitch /></div>
              <button type="button" className="is-danger" onClick={() => { setToken(null); setSignedIn(false); setHome(null); }}><Icon name="logout" size={20} /><span>Sign out</span></button>
            </div>
          </>
        )}
      </main>

      <nav className="cu-tabs" aria-label="App">
        {[["home", "Home", "grid"], ["orders", "Orders", "truck"], ["bills", "Bills", "receipt"], ["account", "Account", "chart"], ["me", "Me", "user"]].map(([id, label, icon]) => (
          <button key={id} type="button" className={tab === id ? "is-on" : ""} aria-current={tab === id ? "page" : undefined} onClick={() => setTab(id)}>
            <span className="cu-tabs__icon"><Icon name={icon} size={22} />{id === "orders" && open.length > 0 && <i>{open.length}</i>}
              {id === "bills" && unpaidBills > 0 && <i>{unpaidBills}</i>}</span>{label}
          </button>
        ))}
      </nav>

      {bell && (
        <Modal title="Notifications" onClose={() => setBell(false)}>
          <ul className="cu-notes">
            {(home.notifications?.items || []).map((n) => (
              <li key={n.id} className={n.unread ? "is-new" : ""}>
                <button type="button" onClick={() => { setBell(false); if (n.order_id) setTab("orders"); }}>
                  <strong>{n.title}</strong>{n.body && <span>{n.body}</span>}<small>{when(n.at)}</small>
                </button>
              </li>
            ))}
            {!(home.notifications?.items || []).length && <li className="cu-empty">No notifications yet. Order updates and bills from the shop appear here.</li>}
          </ul>
        </Modal>
      )}
      {billOpen && <BillView billId={billOpen} onClose={() => setBillOpen(null)} onPay={(b) => { setBillOpen(null); setPaying(b); }} />}
      {paying && <PaySheet bill={paying} accounts={home.pay_accounts} onClose={() => setPaying(null)}
                           onSent={(msg) => { setPaying(null); setToast(msg); setTab("bills"); load(); }} />}
      {sheet === "ORDER" && <OrderSheet home={home} onClose={() => setSheet(null)} onSent={sent} />}
      {["BOTTLE_PICKUP", "COMPLAINT", "MESSAGE"].includes(sheet) && <OtherRequest kind={sheet} onClose={() => setSheet(null)} onSent={sent} />}
      {sheet === "PIN" && <PinSheet onClose={() => setSheet(null)} onDone={() => { setSheet(null); setToast("PIN changed."); }} />}
    </div>
  );
}

// Install help: a button when the phone offers it, otherwise the steps for this phone
function InstallBox({ install }) {
  if (install.installed) return <p className="cu-card cu-hint">The app is installed: open <b>My Water</b> from your home screen.</p>;
  return (
    <div className="cu-card cu-installbox">
      <strong>Install My Water on this phone</strong>
      {install.can && <button type="button" className="btn btn--primary cu-big" onClick={install.prompt}>Install the app</button>}
      {install.ios ? (
        <ol><li>Open this page in <b>Safari</b>.</li><li>Tap <b>Share</b> (the square with an arrow).</li><li>Tap <b>Add to Home Screen</b>, then <b>Add</b>.</li></ol>
      ) : (
        <ol><li>Open this page in <b>Chrome</b>.</li><li>Tap the <b>⋮</b> menu at the top right.</li><li>Tap <b>Install app</b> or <b>Add to Home screen</b>, then <b>Install</b>.</li></ol>
      )}
      {!install.secure && <small className="cu-muted">Installing needs the shop's secure https address.</small>}
    </div>
  );
}

function PinSheet({ onClose, onDone }) {
  const [oldPin, setOld] = useState("");
  const [newPin, setNew] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function save() {
    setBusy(true); setError("");
    try { await call("POST", "/customer/pin", { old_pin: oldPin, new_pin: newPin }); onDone(); }
    catch (e) { setError(e.message); setBusy(false); }
  }
  return (
    <Modal title="Change my PIN" onClose={busy ? null : onClose}>
      <div className="cu-sheet">
        <label className="field"><span>Current PIN</span><input type="password" inputMode="numeric" value={oldPin} onChange={(e) => setOld(e.target.value.replace(/\D/g, ""))} /></label>
        <label className="field"><span>New PIN (4 to 8 digits)</span><input type="password" inputMode="numeric" maxLength={8} value={newPin} onChange={(e) => setNew(e.target.value.replace(/\D/g, ""))} /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button type="button" className="btn btn--primary cu-big" disabled={busy || newPin.length < 4 || !oldPin} onClick={save}>{busy ? "Saving…" : "Save new PIN"}</button>
      </div>
    </Modal>
  );
}
