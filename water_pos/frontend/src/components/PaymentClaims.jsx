import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { rs } from "../format.js";

const METHOD = { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", BANK: "Bank transfer" };
const t = (iso) => new Date(iso).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });

// Khata & bills: payments customers sent from their app, waiting to be checked
export default function PaymentClaims({ branchId, canReceive, onChanged }) {
  const [rows, setRows] = useState(null);
  const [amt, setAmt] = useState({});
  const [busy, setBusy] = useState(null);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  const load = useCallback(() => api.paymentClaims(branchId).then(setRows).catch(() => setRows([])), [branchId]);
  useEffect(() => { load(); const id = setInterval(load, 30000); return () => clearInterval(id); }, [load]);

  async function confirm(c) {
    setBusy(c.claim_id); setError(""); setMsg("");
    try {
      const r = await api.confirmPaymentClaim(c.claim_id, amt[c.claim_id] ? Number(amt[c.claim_id]) : null);
      setMsg(`${rs(amt[c.claim_id] || c.amount)} from ${c.customer_name} recorded${c.bill_no ? (Number(r.bill_remaining) <= 0 ? `; ${c.bill_no} is paid` : `; ${rs(r.bill_remaining)} still to pay on ${c.bill_no}`) : ""}.`);
      await load(); onChanged?.();
    } catch (e) { setError(e.message); } finally { setBusy(null); }
  }
  async function reject(c) {
    const reason = window.prompt(`Why can't you find this payment? ${c.customer_name} sees this in the app.`, "Payment not received yet");
    if (!reason) return;
    setBusy(c.claim_id); setError(""); setMsg("");
    try { await api.rejectPaymentClaim(c.claim_id, reason); await load(); } catch (e) { setError(e.message); } finally { setBusy(null); }
  }

  if (!rows || (!rows.length && !msg)) return null;
  return (
    <section className="creq pclaims" aria-label="Payments from the customer app">
      <div className="creq__head">
        <h2>Payments from the customer app {rows.length > 0 && <span className="creq__n">{rows.length} to check</span>}</h2>
        <span className="muted small">Check your JazzCash / Easypaisa / bank, or the cash, then confirm: the bill is marked paid.</span>
      </div>
      {msg && <p className="alert alert--ok">{msg}</p>}
      {error && <p className="alert alert--error">{error}</p>}
      <ul className="creq__list">
        {rows.map((c) => (
          <li key={c.claim_id} className="creq__item is-new">
            <div className="creq__main">
              <div className="creq__top">
                <strong>{c.customer_name}</strong>
                <span className="pill pill--bottles">{METHOD[c.method] || c.method}</span>
                <span className="muted small">{t(c.created_at)}</span>
              </div>
              <div className="creq__what">
                <b>{rs(c.amount)}</b>{c.method === "CASH" ? " cash (to the rider or at the shop)" : ""}
                {c.reference && <> · transaction <b>{c.reference}</b></>}
                {c.bill_no && <> · for {c.bill_no} ({rs(c.bill_remaining)} to pay)</>}
              </div>
              {c.note && <div className="creq__note">“{c.note}”</div>}
              <div className="muted small">{c.phone} · account {Number(c.balance) > 0 ? `owes ${rs(c.balance)}` : "clear"}</div>
            </div>
            {canReceive && (
              <div className="creq__act">
                <label className="small muted">Amount received
                  <input className="creq__reply" type="number" value={amt[c.claim_id] ?? String(Math.round(Number(c.amount)))}
                         onChange={(e) => setAmt({ ...amt, [c.claim_id]: e.target.value })} /></label>
                <div className="creq__btns">
                  <button type="button" className="btn btn--ghost btn--sm" disabled={busy === c.claim_id} onClick={() => reject(c)}>Not found</button>
                  <button type="button" className="btn btn--primary btn--sm" disabled={busy === c.claim_id} onClick={() => confirm(c)}>Confirm: mark paid</button>
                </div>
              </div>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
}
