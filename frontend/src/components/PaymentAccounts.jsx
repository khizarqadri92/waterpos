import { useEffect, useState } from "react";
import { api } from "../api.js";

// Settings > Company: where customers send money from the customer app
export default function PaymentAccounts() {
  const [f, setF] = useState({ jazzcash: "", easypaisa: "", bank: "", note: "" });
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  useEffect(() => { api.paymentAccounts().then((a) => setF({ jazzcash: "", easypaisa: "", bank: "", note: "", ...(a || {}) })).catch(() => {}); }, []);
  const set = (k) => (e) => { setMsg(""); setF({ ...f, [k]: e.target.value }); };
  async function save(e) {
    e.preventDefault();
    setBusy(true); setError(""); setMsg("");
    try { await api.setPaymentAccounts(f); setMsg("Saved. Customers see these when they pay a bill in their app."); }
    catch (err) { setError(err.message); } finally { setBusy(false); }
  }
  return (
    <form className="panel form-grid" onSubmit={save}>
      <div className="field--wide">
        <h3>Payments from customers</h3>
        <p className="muted">Where customers send money when they pay a bill in the customer app. Leave empty what you don't use; cash is always offered.</p>
      </div>
      <label className="field"><span>JazzCash account</span><input value={f.jazzcash} onChange={set("jazzcash")} placeholder="0321-6964981 (Khizar)" /></label>
      <label className="field"><span>Easypaisa account</span><input value={f.easypaisa} onChange={set("easypaisa")} placeholder="0345-1234567 (Atoms Water)" /></label>
      <label className="field field--wide"><span>Bank account</span><input value={f.bank} onChange={set("bank")} placeholder="Meezan Bank · Atoms Water · IBAN PK00 MEZN 0000 0000 0000 0000" /></label>
      <label className="field field--wide"><span>Note for customers (optional)</span><input value={f.note} onChange={set("note")} placeholder="Write your customer code in the payment note" /></label>
      {msg && <p className="alert alert--ok field--wide">{msg}</p>}
      {error && <p className="alert alert--error field--wide">{error}</p>}
      <div className="field--wide"><button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save payment accounts"}</button></div>
    </form>
  );
}
