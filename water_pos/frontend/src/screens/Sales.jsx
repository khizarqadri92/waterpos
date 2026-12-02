import { useEffect, useState } from "react";
import { printDoc } from "../print.js";
import { api } from "../api.js";
import { can, rs, timeOnly, today } from "../format.js";
import Modal from "../components/Modal.jsx";
import Receipt from "../components/Receipt.jsx";

function SaleDetail({ saleId, user, onClose, onVoided }) {
  const [sale, setSale] = useState(null);
  const [error, setError] = useState("");
  const [voiding, setVoiding] = useState(false);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    api.saleReceipt(saleId).then(setSale).catch((e) => setError(e.message));
  }, [saleId]);

  async function doVoid(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      setSale(await api.voidSale(saleId, reason));
      setVoiding(false);
      onVoided();
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  const canVoid = sale && sale.status !== "VOID" && can(user, "sales.void");

  return (
    <Modal title={sale ? sale.invoice_no : "Sale"} onClose={onClose}
           footer={sale && !voiding && (
             <>
               {canVoid && <button className="btn btn--danger" onClick={() => setVoiding(true)}>Void sale</button>}
               <button className="btn btn--ghost" onClick={() => printDoc("receipt")}>Print receipt</button>
               <button className="btn btn--primary" onClick={onClose}>Close</button>
             </>
           )}>
      {!sale && !error && <p className="muted">Loading…</p>}
      {sale && !voiding && <Receipt sale={sale} cashier={user.full_name} />}
      {voiding && (
        <form className="pay" onSubmit={doVoid}>
          <p>
            Voiding reverses stock, bottles and the customer account. Money taken with this sale
            is treated as refunded.
          </p>
          <label className="field">
            <span>Reason</span>
            <input value={reason} onChange={(e) => setReason(e.target.value)} required minLength={3} autoFocus
                   placeholder="Wrong customer, entered twice…" />
          </label>
          <div className="form-actions">
            <button type="button" className="btn btn--ghost" onClick={() => setVoiding(false)}>Keep sale</button>
            <button className="btn btn--danger" disabled={busy || reason.trim().length < 3}>
              {busy ? "Voiding…" : "Void sale"}
            </button>
          </div>
        </form>
      )}
      {error && <p className="alert alert--error" role="alert">{error}</p>}
    </Modal>
  );
}

export default function Sales({ user, branch }) {
  const [date, setDate] = useState(today());
  const [status, setStatus] = useState("");
  const [rows, setRows] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [open, setOpen] = useState(null);
  const [version, setVersion] = useState(0);

  useEffect(() => {
    setLoading(true);
    api.listSales(branch.branch_id, date, status || undefined)
      .then((r) => { setRows(r); setError(""); })
      .catch((e) => setError(e.message))
      .finally(() => setLoading(false));
  }, [branch.branch_id, date, status, version]);

  const done = rows.filter((r) => r.status === "COMPLETED");
  const total = done.reduce((a, r) => a + Number(r.grand_total), 0);

  return (
    <main className="page">
      <header className="page__head">
        <h1>Sales</h1>
        <div className="filters">
          <label className="field field--inline">
            <span>Date</span>
            <input type="date" value={date} max={today()} onChange={(e) => setDate(e.target.value)} />
          </label>
          <div className="pay__methods" role="radiogroup" aria-label="Status">
            {[["", "All"], ["COMPLETED", "Completed"], ["VOID", "Voided"]].map(([id, label]) => (
              <button key={id} role="radio" aria-checked={status === id}
                      className={`chip ${status === id ? "is-on" : ""}`} onClick={() => setStatus(id)}>{label}</button>
            ))}
          </div>
        </div>
      </header>

      <p className="page__summary">
        {done.length} sale{done.length === 1 ? "" : "s"} totalling <strong>{rs(total)}</strong>
      </p>

      {error && <p className="alert alert--error">{error}</p>}

      <div className="table-wrap">
        <table className="table table--click">
          <thead>
            <tr>
              <th>Time</th><th>Invoice</th><th>Customer</th><th>Cashier</th>
              <th className="num">Total</th><th className="num">Paid</th><th className="num">On account</th><th>Status</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.sale_id} onClick={() => setOpen(r.sale_id)} tabIndex={0}
                  onKeyDown={(e) => e.key === "Enter" && setOpen(r.sale_id)}
                  className={r.status === "VOID" ? "is-void" : ""}>
                <td>{timeOnly(r.created_at)}</td>
                <td>{r.invoice_no}</td>
                <td>{r.customer_name || <span className="muted">Walk-in</span>}</td>
                <td>{r.cashier_name}</td>
                <td className="num">{rs(r.grand_total)}</td>
                <td className="num">{rs(r.paid_amount)}</td>
                <td className="num">{Number(r.balance_due) > 0 ? rs(r.balance_due) : ""}</td>
                <td><span className={`pill ${r.status === "VOID" ? "pill--void" : "pill--clear"}`}>
                  {r.status === "VOID" ? "Voided" : "Completed"}</span></td>
              </tr>
            ))}
            {!loading && !rows.length && (
              <tr><td colSpan={8} className="table__empty">No sales on this day yet.</td></tr>
            )}
          </tbody>
        </table>
      </div>

      {open && (
        <SaleDetail saleId={open} user={user} onClose={() => setOpen(null)}
                    onVoided={() => setVersion((v) => v + 1)} />
      )}
    </main>
  );
}
