import { t as tr } from "../i18n/index.js";
import { useEffect, useState } from "react";
import { api } from "../api.js";
import { useCompany } from "../company.js";

// Customer window: give the customer the app (mobile + PIN), reset the PIN, or turn it off
export default function CustomerAppAccess({ customer, canEdit }) {
  const company = useCompany();
  const [st, setSt] = useState(null);
  const [fresh, setFresh] = useState(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => { api.customerAppStatus(customer.customer_id).then(setSt).catch((e) => setError(e.message)); }, [customer.customer_id]);
  const link = `${window.location.origin}/my/`;

  async function give() {
    setBusy(true); setError("");
    try { const r = await api.giveCustomerApp(customer.customer_id); setFresh(r); setSt({ ...(st || {}), active: true }); }
    catch (e) { setError(e.message); } finally { setBusy(false); }
  }
  async function off() {
    if (!window.confirm(`Turn off the app for ${customer.full_name}?`)) return;
    setBusy(true);
    try { await api.removeCustomerApp(customer.customer_id); setSt({ ...(st || {}), active: false }); setFresh(null); }
    catch (e) { setError(e.message); } finally { setBusy(false); }
  }
  const msg = fresh && encodeURIComponent([
    tr(`Assalam-o-Alaikum ${fresh.name}! You can now order water from ${company.name || tr("our shop")} on your phone and see your account.`),
    tr(`Open: ${link}`), tr(`Mobile: ${fresh.phone}`), tr(`PIN: ${fresh.pin}`),
    tr('Tip: open the link and choose "Install app".'),
  ].join("\n"));
  const wa = fresh && `https://wa.me/92${String(fresh.phone).replace(/\D/g, "").replace(/^0/, "")}?text=${msg}`;

  return (
    <div className="capp">
      <p className="muted">The customer orders water, asks for a bottle pickup or sends a complaint from their phone, and sees their balance,
        bottles and bills. Requests appear on the Deliveries screen and under the bell.</p>
      {error && <p className="alert alert--error">{error}</p>}
      {st && (
        <div className={`capp__status ${st.active ? "is-on" : ""}`}>
          <strong>{st.active ? "App access is on" : "No app access yet"}</strong>
          {st.active && st.last_login && <span className="muted small"> · last opened {new Date(st.last_login).toLocaleString("en-PK", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" })}</span>}
        </div>
      )}
      {fresh && (
        <div className="capp__pin">
          <div><span className="muted small">Mobile</span><strong>{fresh.phone}</strong></div>
          <div><span className="muted small">PIN (shown only now)</span><strong className="capp__digits">{fresh.pin}</strong></div>
          <div><span className="muted small">App address</span><strong>{link}</strong></div>
          <a className="btn btn--primary" href={wa} target="_blank" rel="noreferrer">Send to the customer on WhatsApp</a>
        </div>
      )}
      {canEdit && (
        <div className="form-actions">
          {st?.active && <button type="button" className="btn btn--ghost" disabled={busy} onClick={off}>Turn off</button>}
          <button type="button" className="btn btn--primary" disabled={busy || !customer.phone} onClick={give}>
            {st?.active ? "Make a new PIN" : "Give app access"}</button>
        </div>
      )}
      {!customer.phone && <p className="alert alert--warn">Add the customer's mobile number on the Details tab first.</p>}
    </div>
  );
}
