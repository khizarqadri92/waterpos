import { useState } from "react";
import { balanceLabel, rs } from "../format.js";
import Modal from "./Modal.jsx";

const METHODS = [
  { id: "CASH", label: "Cash" },
  { id: "JAZZCASH", label: "JazzCash" },
  { id: "EASYPAISA", label: "Easypaisa" },
  { id: "CARD", label: "Card" },
  { id: "BANK", label: "Bank transfer" },
];
const round = (n) => Math.round(Number(n) * 100) / 100;

// How much can still go on this customer's khata (advance counts too)
function khataRoom(c) {
  const bal = Number(c.account_balance) || 0;
  if (c.billing_mode === "MONTHLY") return Infinity;
  if (c.billing_mode === "CREDIT") return Math.max(Number(c.credit_limit) - bal, 0);
  return Math.max(-bal, 0);                      // pays each time: only an advance can be used
}

function OpenKhata({ busy, onSave, onCancel }) {
  const [mode, setMode] = useState("CREDIT");
  const [limit, setLimit] = useState("");
  return (
    <div className="panel panel--flat open-khata">
      <strong>Open a khata for this customer</strong>
      <label className="check-field">
        <input type="radio" name="khata" checked={mode === "CREDIT"} onChange={() => setMode("CREDIT")} />
        <span>With a credit limit: may owe up to
          <input type="number" min="1" step="any" value={limit} placeholder="5000" aria-label="Credit limit"
                 onFocus={() => setMode("CREDIT")} onChange={(e) => setLimit(e.target.value)} /></span>
      </label>
      <label className="check-field">
        <input type="radio" name="khata" checked={mode === "MONTHLY"} onChange={() => setMode("MONTHLY")} />
        <span>No limit: pays at the end of the month (monthly bill)</span>
      </label>
      <div className="form-actions">
        <button type="button" className="btn btn--ghost btn--sm" onClick={onCancel}>Cancel</button>
        <button type="button" className="btn btn--primary btn--sm" disabled={busy || (mode === "CREDIT" && !(Number(limit) > 0))}
                onClick={() => onSave(mode, mode === "CREDIT" ? Number(limit) : null)}>Open khata</button>
      </div>
    </div>
  );
}

// Walk-in: pay in full. Customer: "Pay now" (full or part) or "Put on khata" as their khata allows.
export default function PaymentModal({ total, customer, canKhata, canOpenKhata, onOpenKhata, busy, error, onSubmit, onClose, start = null }) {
  const walkIn = !customer;
  const mode = customer?.billing_mode || "PAY_NOW";
  const room = customer && canKhata ? khataRoom(customer) : 0;
  const minNow = walkIn ? total : round(Math.max(total - room, 0));      // must be paid now
  const khataOk = customer && canKhata && minNow < total;                 // at least part can go on khata

  // "Charge" opens on paying now, "Put on khata" on khata; otherwise khata customers start on khata
  const [how, setHow] = useState(start === "PAY" ? "PAY" : khataOk && (start === "KHATA" || mode !== "PAY_NOW") ? "KHATA" : "PAY");
  const [method, setMethod] = useState("CASH");
  const [received, setReceived] = useState("");
  const [paid, setPaid] = useState(String(total));
  const [reference, setReference] = useState("");
  const [opening, setOpening] = useState(false);
  const [saving, setSaving] = useState(false);
  const [openErr, setOpenErr] = useState("");

  const khata = how === "KHATA" && khataOk;
  const paidNow = walkIn ? total : khata ? minNow : round(paid || 0);
  const onKhata = customer ? round(total - paidNow) : 0;
  const tooLittle = !walkIn && paidNow < minNow;
  const isCash = method === "CASH";
  const change = walkIn && isCash && received !== "" ? round(Number(received) - total) : null;
  const cashShort = walkIn && isCash && received !== "" && Number(received) < total;
  const balanceAfter = customer ? round(Number(customer.account_balance) + total - paidNow) : 0;
  const canSubmit = !busy && !cashShort && !tooLittle && paidNow >= 0;

  function submit(e) {
    e.preventDefault();
    if (!canSubmit) return;
    onSubmit(paidNow > 0 ? [{ method, amount: paidNow, reference: reference || null }] : []);
  }

  async function openKhata(newMode, limit) {
    setSaving(true);
    setOpenErr("");
    try {
      await onOpenKhata(newMode, limit);
      setOpening(false);
      setHow("KHATA");
    } catch (err) {
      setOpenErr(err.message);
    } finally {
      setSaving(false);
    }
  }

  const khataNote = mode === "MONTHLY" ? "Monthly bill · no limit"
    : mode === "CREDIT" ? (room > 0 ? `Credit left ${rs(room)}` : "Credit limit reached")
    : "No khata · pays each time";
  const quick = [...new Set([total, Math.ceil(total / 100) * 100, Math.ceil(total / 500) * 500, 1000, 5000])]
    .filter((v) => v >= total).slice(0, 4);

  return (
    <Modal title={`Charge ${rs(total)}`} onClose={busy ? null : onClose}>
      <form onSubmit={submit} className="pay">
        {customer && canKhata && (
          <div className="pay-mode" role="radiogroup" aria-label="How is this paid">
            <button type="button" role="radio" aria-checked={!khata} className={!khata ? "is-on" : ""} onClick={() => setHow("PAY")}>
              <strong>Pay now</strong><small>Cash, JazzCash, card…</small>
            </button>
            <button type="button" role="radio" aria-checked={khata} className={khata ? "is-on" : ""} disabled={!khataOk}
                    onClick={() => setHow("KHATA")}>
              <strong>Put on khata</strong><small>{khataNote}</small>
            </button>
          </div>
        )}

        {customer && canKhata && mode === "PAY_NOW" && !opening && (
          canOpenKhata
            ? <button type="button" className="btn btn--text btn--sm" style={{ justifySelf: "start" }} onClick={() => setOpening(true)}>
                Open a khata for {customer.full_name}
              </button>
            : <p className="muted">This customer pays each time. A manager can open a khata for them.</p>
        )}
        {opening && <OpenKhata busy={saving} onSave={openKhata} onCancel={() => setOpening(false)} />}
        {openErr && <p className="alert alert--error">{openErr}</p>}

        {(!khata || minNow > 0) && (
          <div className="pay__methods" role="radiogroup" aria-label="Payment method">
            {METHODS.map((m) => (
              <button key={m.id} type="button" role="radio" aria-checked={method === m.id}
                      className={`chip ${method === m.id ? "is-on" : ""}`} onClick={() => setMethod(m.id)}>{m.label}</button>
            ))}
          </div>
        )}

        {walkIn && isCash && (
          <>
            <label className="field">
              <span>Cash received</span>
              <input type="number" inputMode="decimal" min="0" value={received} autoFocus
                     onChange={(e) => setReceived(e.target.value)} placeholder={String(total)} />
            </label>
            <div className="pay__quick">
              {quick.map((v) => (
                <button key={v} type="button" className="chip" onClick={() => setReceived(String(v))}>{v === total ? "Exact" : rs(v)}</button>
              ))}
            </div>
            {change !== null && (
              <p className={`pay__change ${cashShort ? "is-short" : ""}`}>{cashShort ? `Short by ${rs(-change)}` : `Give change ${rs(change)}`}</p>
            )}
          </>
        )}

        {customer && !khata && (
          <>
            <label className="field">
              <span>Amount paid now</span>
              <input type="number" inputMode="decimal" min={minNow} value={paid} autoFocus onChange={(e) => setPaid(e.target.value)} />
            </label>
            {tooLittle && <p className="alert alert--warn">At least {rs(minNow)} must be paid now{room > 0 ? ` (only ${rs(room)} can go on khata)` : ""}.</p>}
            {!tooLittle && onKhata > 0 && <p className="muted">{rs(onKhata)} goes on khata.</p>}
            {onKhata < 0 && <p className="muted">{rs(-onKhata)} extra is kept as advance.</p>}
          </>
        )}

        {khata && minNow > 0 && (
          <p className="alert alert--warn">Only {rs(room)} can go on khata. Take {rs(minNow)} now; {rs(total - minNow)} goes on khata.</p>
        )}

        {customer && (
          <p className="pay__after">
            {khata && <>{rs(onKhata)} goes on khata{mode === "MONTHLY" ? " (monthly bill)" : ""}. </>}
            Account after this sale: <strong>{balanceLabel(balanceAfter).text}</strong>
            {mode === "CREDIT" && <span className="muted"> (limit {rs(customer.credit_limit)})</span>}
          </p>
        )}

        {!isCash && paidNow > 0 && (
          <label className="field">
            <span>Transaction ID (optional)</span>
            <input value={reference} onChange={(e) => setReference(e.target.value)} />
          </label>
        )}

        {error && <p className="alert alert--error" role="alert">{error}</p>}

        <button className="btn btn--primary btn--charge" disabled={!canSubmit}>
          {busy ? "Saving sale…" : khata ? (minNow > 0 ? `Take ${rs(minNow)}, rest on khata` : "Save on khata") : "Complete sale"}
        </button>
      </form>
    </Modal>
  );
}
