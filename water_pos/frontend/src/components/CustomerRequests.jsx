import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { rs } from "../format.js";
import Icon from "./Icon.jsx";

const KIND = { REFILL: "Water order", BOTTLE_PICKUP: "Collect empties", COMPLAINT: "Complaint", MESSAGE: "Message" };
const t = (iso) => new Date(iso).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });

// Deliveries screen: what customers asked for in their app
export default function CustomerRequests({ branchId, canManage, onChanged }) {
  const [rows, setRows] = useState(null);
  const [reply, setReply] = useState({});
  const [busy, setBusy] = useState(null);
  const [error, setError] = useState("");
  const load = useCallback(() => api.customerRequests(branchId).then(setRows).catch(() => setRows([])), [branchId]);
  useEffect(() => {
    load();
    const id = setInterval(load, 30000);
    return () => clearInterval(id);
  }, [load]);

  async function act(r, how) {
    setBusy(r.request_id); setError("");
    try {
      if (how === "accept") await api.acceptCustomerRequest(r.request_id, reply[r.request_id] || null);
      else {
        const text = reply[r.request_id] || window.prompt("Reason for the customer (they see this in their app):", "Sorry, we cannot deliver today");
        if (!text) { setBusy(null); return; }
        await api.rejectCustomerRequest(r.request_id, text);
      }
      await load(); onChanged?.();
    } catch (e) { setError(e.message); } finally { setBusy(null); }
  }

  if (!rows) return null;
  const fresh = rows.filter((r) => r.status === "NEW");
  if (!rows.length) return null;
  return (
    <section className="creq" aria-label="Requests from the customer app">
      <div className="creq__head">
        <h2>From the customer app {fresh.length > 0 && <span className="creq__n">{fresh.length} new</span>}</h2>
        <span className="muted small">Accepting a water order moves it to the orders below, marked “App”.</span>
      </div>
      {error && <p className="alert alert--error">{error}</p>}
      <ul className="creq__list">
        {rows.map((r) => (
          <li key={r.request_id} className={`creq__item ${r.status === "NEW" ? "is-new" : ""}`}>
            <div className="creq__main">
              <div className="creq__top">
                <strong>{r.customer_name}</strong>
                <span className={`pill ${r.kind === "COMPLAINT" ? "pill--owes" : "pill--bottles"}`}>{KIND[r.kind]}</span>
                <span className="muted small">{t(r.created_at)}</span>
              </div>
              <div className="creq__what">
                {r.kind === "REFILL" && <>{r.lines.map((l) => `${l.qty} × ${l.name}`).join(", ")}
                  {` · ${r.wanted_date === new Date().toISOString().slice(0, 10) ? "today" : r.wanted_date}`}{r.time_slot ? ` ${r.time_slot}` : ""}
                  {` · ${r.empties === "NONE" ? "no empties (new bottles)" : "empties at the door"}`}
                  {` · ${r.pay === "KHATA" ? "on khata" : "pays the rider"}`}</>}
                {r.kind === "BOTTLE_PICKUP" && <>{r.bottles} empty bottles to collect</>}
                {r.notes && <div className="creq__note">“{r.notes}”</div>}
              </div>
              <div className="muted small">{r.phone}{r.address ? ` · ${r.address}` : ""} · account {Number(r.balance) > 0 ? `owes ${rs(r.balance)}` : "clear"}</div>
              {r.status !== "NEW" && (
                <div className="creq__done">
                  {r.status === "ACCEPTED" ? `Accepted → ${r.order_no}${r.order_status ? ` (${r.order_status.toLowerCase()})` : ""}` :
                   r.status === "DONE" ? "Answered" : r.status === "REJECTED" ? "Not possible" : "Cancelled by the customer"}
                  {r.reply ? `: “${r.reply}”` : ""}{r.handled_by_name ? ` · ${r.handled_by_name}` : ""}
                </div>
              )}
            </div>
            {r.status === "NEW" && canManage && (
              <div className="creq__act">
                <input className="creq__reply" placeholder={r.kind === "REFILL" ? "Reply (optional), e.g. coming at 5 pm" : "Your reply to the customer"}
                       value={reply[r.request_id] || ""} onChange={(e) => setReply({ ...reply, [r.request_id]: e.target.value })} aria-label="Reply" />
                <div className="creq__btns">
                  {r.phone && <a className="btn btn--ghost btn--sm" href={`tel:${r.phone.replace(/[^\d+]/g, "")}`} aria-label={`Call ${r.customer_name}`}><Icon name="phone" size={15} /></a>}
                  <button type="button" className="btn btn--ghost btn--sm" disabled={busy === r.request_id} onClick={() => act(r, "reject")}>Not possible</button>
                  <button type="button" className="btn btn--primary btn--sm" disabled={busy === r.request_id} onClick={() => act(r, "accept")}>
                    {r.kind === "REFILL" ? "Accept: make order" : "Reply and close"}</button>
                </div>
              </div>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
}
