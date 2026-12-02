import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { can, rs, today } from "../format.js";
import PrintAllBills from "../components/PrintAllBills.jsx";
import Icon from "../components/Icon.jsx";
import BillModal, { BILL_STATUS } from "../components/BillModal.jsx";
import PaymentClaims from "../components/PaymentClaims.jsx";
import CustomerSearch from "../components/CustomerSearch.jsx";

const iso = (dt) => new Date(dt.getTime() - dt.getTimezoneOffset() * 60000).toISOString().slice(0, 10);
const monthRange = (ym) => {
  const [y, m] = ym.split("-").map(Number);
  return [iso(new Date(y, m - 1, 1)), iso(new Date(y, m, 0))];
};
const lastMonth = () => { const t = new Date(); return iso(new Date(t.getFullYear(), t.getMonth() - 1, 1)).slice(0, 7); };
const d = (x) => new Date(x + "T00:00:00").toLocaleDateString("en-PK", { day: "numeric", month: "short" });

function Generate({ branch, onDone }) {
  const [month, setMonth] = useState(lastMonth());
  const [scope, setScope] = useState("MONTHLY");
  const [customer, setCustomer] = useState(null);
  const [dueDays, setDueDays] = useState(10);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState("");
  const [error, setError] = useState("");
  const [from, toFull] = monthRange(month);
  const to = toFull > today() ? today() : toFull;

  async function run(e) {
    e.preventDefault();
    setBusy(true); setError(""); setResult("");
    try {
      const r = await api.generateBills(branch.branch_id, {
        period_from: from, period_to: to, scope, customer_id: scope === "CUSTOMER" ? customer?.customer_id : null, due_days: Number(dueDays),
      });
      setResult(`${r.created} bill${r.created === 1 ? "" : "s"} created` +
        (r.already_billed ? `, ${r.already_billed} already had a bill for this period` : "") +
        (r.nothing_due ? `, ${r.nothing_due} had nothing to bill` : "") +
        (r.created ? '. They are listed below: press "Print all" to print them.' : "."));
      onDone(month);       // show this month's bills, ready to print
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="panel" onSubmit={run}>
      <h2>Create monthly bills</h2>
      <div className="form-grid form-grid--4">
        <label className="field"><span>Month</span>
          <input type="month" value={month} max={today().slice(0, 7)} onChange={(e) => setMonth(e.target.value)} required /></label>
        <label className="field"><span>For</span>
          <select value={scope} onChange={(e) => setScope(e.target.value)}>
            <option value="MONTHLY">Monthly-bill customers</option>
            <option value="ALL">Everyone with khata or purchases</option>
            <option value="CUSTOMER">One customer</option>
          </select></label>
        <label className="field"><span>Pay within (days)</span>
          <input type="number" min="0" max="90" value={dueDays} onChange={(e) => setDueDays(e.target.value)} /></label>
      </div>
      {scope === "CUSTOMER" && (customer
        ? <div className="picked"><strong>{customer.full_name}</strong><button type="button" className="link-btn" onClick={() => setCustomer(null)}>Change</button></div>
        : <CustomerSearch branchId={branch.branch_id} onPick={setCustomer} />)}
      <p className="muted">
        Bills cover {d(from)} to {d(to)}. Each bill shows the previous balance, every purchase in the month and the payments made.
        An older unpaid bill is moved into the new one. Payments already made after the month are applied automatically.
      </p>
      {result && <p className="alert alert--ok">{result}</p>}
      {error && <p className="alert alert--error">{error}</p>}
      <div><button className="btn btn--primary" disabled={busy || (scope === "CUSTOMER" && !customer)}>{busy ? "Creating…" : "Create bills"}</button></div>
    </form>
  );
}

export default function Billing({ user, branch, onChanged }) {
  const [sum, setSum] = useState(null);
  const [rows, setRows] = useState([]);
  const [status, setStatus] = useState("UNPAID");
  const [month, setMonth] = useState("");
  const [q, setQ] = useState("");
  const [open, setOpen] = useState(null);
  const [printAll, setPrintAll] = useState(false);
  const [error, setError] = useState("");
  const [version, setVersion] = useState(0);

  const [qDeb, setQDeb] = useState("");
  useEffect(() => { const t = setTimeout(() => setQDeb(q.trim()), 300); return () => clearTimeout(t); }, [q]);

  const load = useCallback(() => {
    const query = { status: status || undefined, q: qDeb || undefined };
    if (month) { const [f, t] = monthRange(month); query.period_from = f; query.period_to = t; }
    Promise.all([api.bills(branch.branch_id, query), api.billsSummary(branch.branch_id)])
      .then(([r, s]) => { setRows(r); setSum(s); setError(""); })
      .catch((e) => setError(e.message));
  }, [branch.branch_id, status, month, qDeb]);
  useEffect(() => { load(); }, [load, version]);

  const refresh = () => { setVersion((v) => v + 1); onChanged?.(); };
  const totals = rows.reduce((a, r) => ({ due: a.due + Number(r.amount_due), paid: a.paid + Number(r.paid_amount), left: a.left + Number(r.remaining) }),
                             { due: 0, paid: 0, left: 0 });

  return (
    <main className="page">
      <header className="page__head"><h1>Khata & bills</h1></header>
      <PaymentClaims branchId={branch.branch_id} canReceive={can(user, "payments.receive")} onChanged={refresh} />
      {error && <p className="alert alert--error">{error}</p>}

      {sum && (
        <dl className="figures">
          <div><dt>Unpaid on bills</dt><dd className={Number(sum.amount) > 0 ? "tone-owes" : ""}>{rs(sum.amount)}</dd></div>
          <div><dt>Overdue</dt><dd className={Number(sum.overdue_amount) > 0 ? "tone-owes" : ""}>{rs(sum.overdue_amount)}</dd></div>
          <div><dt>Khata not billed yet</dt><dd>{rs(sum.not_yet_billed)}</dd></div>
          <div><dt>Monthly customers</dt><dd>{sum.monthly_customers}</dd></div>
        </dl>
      )}

      {can(user, "billing.generate") && (
        <Generate branch={branch} onDone={(m) => { if (m) { setMonth(m); setStatus(""); } refresh(); }} />
      )}

      <div className="page__head">
        <div className="chips" role="radiogroup" aria-label="Show">
          {[["UNPAID", "Unpaid"], ["PAID", "Paid"], ["CARRIED", "Moved to next bill"], ["CANCELLED", "Cancelled"], ["", "All"]].map(([id, label]) => (
            <button key={id} role="radio" aria-checked={status === id} className={`chip ${status === id ? "is-on" : ""}`} onClick={() => setStatus(id)}>{label}</button>
          ))}
        </div>
        <div className="filters">
          <label className="field field--inline"><span>Month</span>
            <input type="month" value={month} max={today().slice(0, 7)} onChange={(e) => setMonth(e.target.value)} /></label>
          <input className="search__input page__search" placeholder="Customer, phone or bill number" value={q}
                 onChange={(e) => setQ(e.target.value)} aria-label="Search bills" />
          <button type="button" className="btn btn--ghost" disabled={!rows.length} onClick={() => setPrintAll(true)}>
            <Icon name="printer" size={16} /> Print all ({rows.filter((r) => r.status !== "CANCELLED").length})</button>
        </div>
      </div>

      <div className="table-wrap">
        <table className="table table--click">
          <thead>
            <tr><th>Bill</th><th>Customer</th><th>Period</th><th className="num">Amount due</th><th className="num">Paid</th>
              <th className="num">Remaining</th><th>Pay by</th><th>Status</th></tr>
          </thead>
          <tbody>
            {rows.map((r) => {
              const [label, tone] = BILL_STATUS[r.status];
              return (
                <tr key={r.bill_id} onClick={() => setOpen(r.bill_id)} tabIndex={0} onKeyDown={(e) => e.key === "Enter" && setOpen(r.bill_id)}
                    className={r.status === "CANCELLED" ? "is-void" : ""}>
                  <td>{r.bill_no}</td>
                  <td><strong>{r.customer_name}</strong> <span className="muted">{r.phone}</span></td>
                  <td>{d(r.period_from)} – {d(r.period_to)}</td>
                  <td className="num">{rs(r.amount_due)}</td>
                  <td className="num">{Number(r.paid_amount) ? rs(r.paid_amount) : ""}</td>
                  <td className="num"><strong>{Number(r.remaining) ? rs(r.remaining) : ""}</strong></td>
                  <td className={r.overdue ? "neg" : ""}>{d(r.due_date)}{r.overdue ? " · overdue" : ""}</td>
                  <td><span className={`pill pill--${tone}`}>{label}</span></td>
                </tr>
              );
            })}
            {!rows.length && <tr><td colSpan={8} className="table__empty">No bills here.</td></tr>}
            {rows.length > 1 && (
              <tr className="table__total"><td colSpan={3}>{rows.length} bills</td><td className="num">{rs(totals.due)}</td>
                <td className="num">{rs(totals.paid)}</td><td className="num">{rs(totals.left)}</td><td colSpan={2}></td></tr>
            )}
          </tbody>
        </table>
      </div>

      {open && <BillModal billId={open} user={user} onClose={() => setOpen(null)} onChanged={refresh} />}
      {printAll && <PrintAllBills rows={rows} onClose={() => setPrintAll(false)} />}
    </main>
  );
}
