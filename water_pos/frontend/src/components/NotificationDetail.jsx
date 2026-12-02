import { useEffect, useState } from "react";
import { api } from "../api.js";
import { balanceLabel, rs } from "../format.js";
import Modal from "./Modal.jsx";

const METHOD = { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", CARD: "Card", BANK: "Bank" };
const PLAN = { COLLECT: "Rider collects", PAID: "Paid at counter", KHATA: "On khata" };
const t = (iso) => (iso ? new Date(iso).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }) : null);
function took(a, b) {
  if (!a || !b) return "";
  const m = Math.max(0, Math.round((new Date(b) - new Date(a)) / 60000));
  return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60} min`;
}

// What happened behind one notification
export default function NotificationDetail({ id, onClose, onOpenDeliveries }) {
  const [d, setD] = useState(null);
  const [error, setError] = useState("");
  useEffect(() => { api.notification(id).then(setD).catch((e) => setError(e.message)); }, [id]);

  const o = d?.order, s = d?.sale, r = d?.return;
  const full = s ? s.lines.filter((l) => l.kind === "WATER_RETURNABLE" || l.kind === "WATER_NEW_BOTTLE").reduce((a, l) => a + l.qty, 0) : 0;
  const empties = s ? s.lines.reduce((a, l) => a + (l.empties || 0), 0) + (o?.empties_picked || 0) : 0;
  const riderMoney = s ? s.payments.reduce((a, p) => a + Number(p.amount), 0) : 0;

  const steps = o ? [
    ["Order taken", o.ordered_at, o.ordered_by ? `by ${o.ordered_by}` : ""],
    ["Given to rider", o.assigned_at, d.rider ? `${d.rider}${took(o.ordered_at, o.assigned_at) ? ` · ${took(o.ordered_at, o.assigned_at)} after the order` : ""}` : ""],
    ...(o.picked_at ? [["Empties picked up", o.picked_at, `${o.empties_picked} empties`]] : []),
    o.status === "FAILED"
      ? ["Could not deliver", d.at, o.reason || ""]
      : ["Delivered", o.delivered_at, took(o.assigned_at, o.delivered_at) ? `${took(o.assigned_at, o.delivered_at)} after he got it` : ""],
  ] : [];

  return (
    <Modal title={d ? d.title : "Details"} onClose={onClose} wide
           footer={<>
             {onOpenDeliveries && <button className="btn btn--ghost" onClick={() => { onClose(); onOpenDeliveries(); }}>Open Deliveries</button>}
             <button className="btn btn--primary" onClick={onClose}>Close</button>
           </>}>
      {!d ? (error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>) : (
        <div className="nd">
          {d.customer && (
            <div className="nd__cust">
              <div><strong>{d.customer.name}</strong> <span className="muted">{d.customer.code}</span>
                <div className="muted">{d.customer.phone}{o?.address ? ` · ${o.address}` : ""}</div></div>
              <div className="nd__now">
                <span>Account now: <b>{balanceLabel(d.customer.balance).text}</b></span>
                <span>Our bottles with them: <b>{d.customer.bottles_held}</b></span>
              </div>
            </div>
          )}

          {o && (
            <>
              <ol className="nd__steps">
                {steps.map(([label, at, note]) => (
                  <li key={label} className={at ? "is-done" : ""}>
                    <span className="nd__dot" /><div><strong>{label}</strong><span>{t(at) || "not yet"}</span>{note && <small>{note}</small>}</div>
                  </li>
                ))}
              </ol>
              <p className="muted small">{o.order_no} · for {new Date(`${o.requested_date}T00:00:00`).toLocaleDateString("en-PK", { day: "numeric", month: "short" })}
                {o.time_slot ? ` (${o.time_slot})` : ""} · {PLAN[o.plan] || ""}{o.notes ? ` · ${o.notes}` : ""}</p>
            </>
          )}

          {s && (
            <>
              <div className="nd__figs">
                <div><span>Full bottles out</span><strong>{full}</strong></div>
                <div className={empties < full ? "is-short" : ""}><span>Empties back</span><strong>{empties}</strong>
                  {empties < full && <small>{full - empties} without an empty</small>}</div>
                <div><span>Bill</span><strong>{rs(s.total)}</strong></div>
              </div>
              <table className="table table--compact">
                <thead><tr><th>Item</th><th className="num">Qty</th><th className="num">Empties back</th><th className="num">Amount</th></tr></thead>
                <tbody>
                  {s.lines.map((l, i) => (
                    <tr key={i}><td>{l.product}</td><td className="num">{l.qty}</td><td className="num">{l.kind === "WATER_RETURNABLE" ? l.empties : ""}</td><td className="num">{rs(l.amount)}</td></tr>
                  ))}
                  {Number(s.total) - s.lines.reduce((a, l) => a + Number(l.amount), 0) > 0.5 && (
                    <tr><td>Bottle deposit / bottles without an empty</td><td className="num"></td><td className="num"></td>
                      <td className="num">{rs(Number(s.total) - s.lines.reduce((a, l) => a + Number(l.amount), 0))}</td></tr>
                  )}
                </tbody>
              </table>
              <h4 className="nd__h">Money</h4>
              <ul className="nd__money">
                {Number(s.paid_at_counter) > 0 && <li><span>Paid at the counter (before delivery)</span><b>{rs(s.paid_at_counter)}</b></li>}
                {s.payments.map((p, i) => (
                  <li key={i}><span>Rider collected: {METHOD[p.method] || p.method}{p.reference ? ` · ${p.reference}` : ""} · {t(p.at)}</span><b>{rs(p.amount)}</b></li>
                ))}
                {Number(s.on_khata) > 0 && <li><span>Put on khata</span><b>{rs(s.on_khata)}</b></li>}
                {!s.payments.length && Number(s.on_khata) === 0 && Number(s.paid_at_counter) === 0 && <li><span>No money taken</span><b>Rs 0</b></li>}
                <li className="nd__money-total"><span>{riderMoney > 0 ? "Rider must hand in / confirm" : "Rider collected"}</span><b>{rs(riderMoney)}</b></li>
              </ul>
            </>
          )}

          {o?.status === "FAILED" && <p className="alert alert--warn">Not delivered{o.reason ? `: ${o.reason}` : ""}. The order is back with the shop to send again.</p>}

          {r && (
            <div className="nd__figs">
              <div><span>Bottles collected</span><strong>{r.qty}</strong></div>
              <div><span>Deposit back to account</span><strong>{rs(r.deposit_back)}</strong></div>
              <div><span>When</span><strong className="nd__small">{t(r.at)}</strong></div>
            </div>
          )}
          {r && <p className="muted small">{r.return_no}{r.notes ? ` · ${r.notes}` : ""}. The empties are on {d.rider}'s vehicle until they are unloaded.</p>}
        </div>
      )}
    </Modal>
  );
}
