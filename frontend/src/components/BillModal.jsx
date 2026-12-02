import { t as tr } from "../i18n/index.js";
import { useEffect, useRef, useState } from "react";
import { printDoc } from "../print.js";
import { api, newIdempotencyKey } from "../api.js";
import { can, dateTime, rs } from "../format.js";
import Modal from "./Modal.jsx";
import { logoUrl, useCompany } from "../company.js";

const METHODS = [["CASH", "Cash"], ["JAZZCASH", "JazzCash"], ["EASYPAISA", "Easypaisa"], ["CARD", "Card"], ["BANK", "Bank transfer"]];
const METHOD = Object.fromEntries(METHODS);
export const BILL_STATUS = {
  OPEN: ["Unpaid", "owes"], PARTIAL: ["Partly paid", "owes"], PAID: ["Paid", "clear"],
  CARRIED: ["Moved to next bill", "muted"], CANCELLED: ["Cancelled", "void"],
};
const d = (x) => new Date(x + (x.length === 10 ? "T00:00:00" : "")).toLocaleDateString("en-PK", { day: "numeric", month: "short", year: "numeric" });
const ENTRY = { PAYMENT: "Payment", DEPOSIT_REFUND: "Deposit refund", ADJUSTMENT: "Adjustment", VOID: "Cancelled sale", OPENING: "Opening" };

// WhatsApp wants 92XXXXXXXXXX for Pakistani numbers
function waNumber(phone) {
  const p = (phone || "").replace(/\D/g, "");
  if (p.startsWith("0")) return "92" + p.slice(1);
  return p;
}

// One printed bill (the bill window, and "Print all" on the bills screen)
export function BillSheet({ b, company, id }) {
  const s = b.snapshot || {};
  const [label, tone] = BILL_STATUS[b.status];
  return (
    <article className="statement bill" id={id}>
      <header className="statement__head">
        <div className="doc-brand">
          {logoUrl(company) && <img src={logoUrl(company)} alt="" />}
          <div>
            <h2>{company.name || b.branch.name}</h2>
            <div className="muted">{b.branch.name}{[b.branch.address, b.branch.phone].filter(Boolean).map((x) => `, ${x}`).join("")}</div>
          </div>
        </div>
        <div className="statement__title">
          <strong>Monthly bill {b.bill_no}</strong>
          <div>{d(b.period_from)} to {d(b.period_to)}</div>
          <div>Due by {d(b.due_date)}</div>
        </div>
      </header>
      <div className="bill__top">
        <div className="statement__to">
          <strong>{b.customer_name}</strong> ({b.customer_code})<br />
          {b.phone}{b.address_line ? `, ${b.address_line}` : ""}{b.area ? `, ${b.area}` : ""}
        </div>
        <span className={`pill pill--${tone}`}>{label}{b.overdue ? " · overdue" : ""}</span>
      </div>

      <table className="table table--compact statement__table">
        <thead><tr><th>Date</th><th className="hide-small">Invoice</th><th>Items</th><th className="num">Amount</th><th className="num hide-small">Paid then</th></tr></thead>
        <tbody>
          {(s.sales || []).map((x) => (
            <tr key={x.invoice_no} className={x.status === "VOID" ? "is-void" : ""}>
              <td>{d(x.date)}</td><td className="hide-small">{x.invoice_no}</td><td>{x.items}{Number(x.deposit) ? ` (deposit ${rs(x.deposit)})` : ""}</td>
              <td className="num">{rs(x.amount)}</td><td className="num hide-small">{Number(x.paid_at_sale) ? rs(x.paid_at_sale) : ""}</td>
            </tr>
          ))}
          {!(s.sales || []).length && <tr><td colSpan={5} className="table__empty">No purchases in this period.</td></tr>}
        </tbody>
      </table>
      {s.water && (
        <p className="muted">{s.water.bottles_out} bottles delivered, {s.water.empties_in} empties back this period · {s.bottles_held} of our bottles with you</p>
      )}

      {(s.payments || []).length > 0 && (
        <>
          <h3 className="statement__sub">Payments and credits in this period</h3>
          <table className="table table--compact statement__table">
            <tbody>
              {s.payments.map((p, i) => (
                <tr key={i}><td>{d(p.date)}</td><td>{ENTRY[p.type] || p.type}{p.note ? ` · ${METHOD[p.note] || p.note}` : ""}</td><td>{p.ref_no}</td>
                  <td className="num">{rs(p.amount)}</td></tr>
              ))}
            </tbody>
          </table>
        </>
      )}

      <table className="table table--compact bill__sum">
        <tbody>
          <tr><td>Previous balance</td><td className="num">{rs(b.opening_balance)}</td></tr>
          <tr><td>Purchases this period</td><td className="num">{rs(b.charges)}</td></tr>
          <tr><td>Payments and credits this period</td><td className="num">−{rs(b.credits)}</td></tr>
          <tr className="table__total"><td>Amount due</td><td className="num">{rs(b.amount_due)}</td></tr>
          {Number(b.paid_amount) > 0 && <tr><td>Paid against this bill</td><td className="num">−{rs(b.paid_amount)}</td></tr>}
          {Number(b.written_off) > 0 && <tr><td>Written off</td><td className="num">−{rs(b.written_off)}</td></tr>}
          <tr className="table__total"><td>Remaining</td><td className="num">{rs(b.remaining)}</td></tr>
        </tbody>
      </table>

      {b.payments.length > 0 && (
        <p className="muted">Received: {b.payments.map((p) => `${rs(p.amount)} ${METHOD[p.method] || p.method} on ${dateTime(p.date)}`).join(" · ")}</p>
      )}
      {b.status === "CARRIED" && <p className="alert alert--warn">The unpaid part was moved to bill {b.carried_into_no}.</p>}
      {b.status === "CANCELLED" && <p className="alert alert--error">Cancelled: {b.cancel_reason}</p>}
    </article>
  );
}

export default function BillModal({ billId, user, onClose, onChanged }) {
  const [b, setB] = useState(null);
  const [mode, setMode] = useState(null);       // pay | writeoff | cancel
  const [amount, setAmount] = useState("");
  const [method, setMethod] = useState("CASH");
  const [reference, setReference] = useState("");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const key = useRef(null);
  const company = useCompany();

  const load = () => api.bill(billId).then((x) => { setB(x); setAmount(String(x.remaining)); }).catch((e) => setError(e.message));
  useEffect(() => { load(); }, [billId]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { key.current = null; }, [amount, method, reference]);

  async function act(fn, msg) {
    setBusy(true);
    setError("");
    try {
      await fn();
      setMode(null);
      setMessage(msg);
      await load();
      onChanged?.();
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }

  if (!b) return <Modal title="Bill" onClose={onClose}>{error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>}</Modal>;

  const open = ["OPEN", "PARTIAL"].includes(b.status);
  // in the language this person uses the screens in
  const shareText = encodeURIComponent([
    company.name || b.branch.name,
    tr(`Bill ${b.bill_no} for ${d(b.period_from)} to ${d(b.period_to)}`),
    tr(`Amount due: ${rs(b.amount_due)}`),
    ...(Number(b.paid_amount) ? [tr(`Paid: ${rs(b.paid_amount)}`)] : []),
    tr(`Remaining: ${rs(b.remaining)}`),
    tr(`Please pay by ${d(b.due_date)}. Thank you.`),
  ].join("\n"));

  return (
    <Modal title={`${b.bill_no} · ${b.customer_name}`} onClose={busy ? null : onClose} wide
           footer={!mode && (
             <>
               {b.status !== "CANCELLED" && b.status !== "CARRIED" && Number(b.paid_amount) === 0 && Number(b.written_off) === 0 && can(user, "billing.generate") && (
                 <button className="btn btn--text" onClick={() => setMode("cancel")}>Cancel bill</button>
               )}
               {open && can(user, "billing.writeoff") && <button className="btn btn--ghost" onClick={() => setMode("writeoff")}>Write off rest</button>}
               {b.phone && <a className="btn btn--ghost" href={`https://wa.me/${waNumber(b.phone)}?text=${shareText}`} target="_blank" rel="noreferrer">Send on WhatsApp</a>}
               <button className="btn btn--ghost" onClick={() => printDoc("bill")}>Print bill</button>
               {open && can(user, "payments.receive") && <button className="btn btn--primary" onClick={() => setMode("pay")}>Receive payment</button>}
             </>
           )}>
      <div className="pay">
        {message && <p className="alert alert--ok no-print">{message}</p>}

        {mode === "pay" && (
          <form className="panel panel--flat no-print" onSubmit={(e) => {
            e.preventDefault();
            key.current ||= newIdempotencyKey();
            const amt = Number(amount);
            act(() => api.payBill(b.bill_id, { amount: amt, method, reference: reference || null }, key.current),
                amt >= Number(b.remaining) ? "Bill paid in full. Account settled for this bill." : `${rs(amt)} received. ${rs(Number(b.remaining) - amt)} still to pay.`);
          }}>
            <h3>Receive payment for this bill</h3>
            <div className="pay__methods" role="radiogroup" aria-label="Method">
              {METHODS.map(([id, l]) => (
                <button key={id} type="button" role="radio" aria-checked={method === id}
                        className={`chip ${method === id ? "is-on" : ""}`} onClick={() => setMethod(id)}>{l}</button>
              ))}
            </div>
            <div className="form-grid">
              <label className="field"><span>Amount (remaining {rs(b.remaining)})</span>
                <input type="number" min="1" step="any" inputMode="decimal" required autoFocus value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
              {method !== "CASH" && (
                <label className="field"><span>Transaction ID</span><input value={reference} onChange={(e) => setReference(e.target.value)} /></label>
              )}
            </div>
            <div className="pay__quick">
              <button type="button" className="chip" onClick={() => setAmount(String(b.remaining))}>Full {rs(b.remaining)}</button>
              <button type="button" className="chip" onClick={() => setAmount(String(Math.round(Number(b.remaining) / 2)))}>Half</button>
            </div>
            {Number(amount) > 0 && Number(amount) < Number(b.remaining) && <p className="muted">Partial payment: {rs(Number(b.remaining) - Number(amount))} stays unpaid.</p>}
            {Number(amount) > Number(b.remaining) && <p className="muted">{rs(Number(amount) - Number(b.remaining))} extra is kept as advance.</p>}
            {error && <p className="alert alert--error">{error}</p>}
            <div className="form-actions">
              <button type="button" className="btn btn--ghost" onClick={() => setMode(null)}>Back</button>
              <button className="btn btn--primary" disabled={busy || !(Number(amount) > 0)}>{busy ? "Saving…" : `Receive ${rs(amount)}`}</button>
            </div>
          </form>
        )}

        {(mode === "writeoff" || mode === "cancel") && (
          <form className="panel panel--flat no-print" onSubmit={(e) => {
            e.preventDefault();
            if (mode === "writeoff") act(() => api.writeOffBill(b.bill_id, reason), `${rs(b.remaining)} written off. Bill closed.`);
            else act(() => api.cancelBill(b.bill_id, reason), "Bill cancelled.");
          }}>
            <h3>{mode === "writeoff" ? `Write off the remaining ${rs(b.remaining)}` : "Cancel this bill"}</h3>
            <p className="muted">{mode === "writeoff"
              ? "The amount is taken off the customer's account (discount or money that will not come). This cannot be undone."
              : "Use this if the bill was made by mistake. Any older bill it included becomes unpaid again."}</p>
            <label className="field"><span>Reason</span><input value={reason} onChange={(e) => setReason(e.target.value)} required minLength={3} autoFocus /></label>
            {error && <p className="alert alert--error">{error}</p>}
            <div className="form-actions">
              <button type="button" className="btn btn--ghost" onClick={() => setMode(null)}>Back</button>
              <button className="btn btn--danger" disabled={busy}>{mode === "writeoff" ? "Write off" : "Cancel bill"}</button>
            </div>
          </form>
        )}
        {!mode && error && <p className="alert alert--error">{error}</p>}

        <BillSheet b={b} company={company} id="print-area" />
      </div>
    </Modal>
  );
}
