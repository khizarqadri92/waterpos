import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { can, rs, timeOnly, today } from "../format.js";
import Modal from "../components/Modal.jsx";

const SOURCES = [["CASH_DRAWER", "Cash from the drawer"], ["BANK", "Bank / JazzCash"], ["OWNER", "Owner paid"]];
const SOURCE_LABEL = Object.fromEntries(SOURCES);

function VoidModal({ expense, onClose, onDone }) {
  const [reason, setReason] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    try {
      await api.voidExpense(expense.expense_id, reason);
      onDone();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }
  return (
    <Modal title={`Cancel ${expense.expense_no}`} onClose={onClose}>
      <form className="pay" onSubmit={submit}>
        <p>{expense.category}: {rs(expense.amount)}{expense.description ? `, ${expense.description}` : ""}</p>
        <label className="field"><span>Why is it cancelled?</span>
          <input value={reason} onChange={(e) => setReason(e.target.value)} required minLength={3} autoFocus /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button className="btn btn--danger" disabled={busy}>Cancel expense</button>
      </form>
    </Modal>
  );
}

export default function Expenses({ user, branch, onChanged }) {
  const branchId = branch.branch_id;
  const canCreate = can(user, "expenses.create");
  const canList = can(user, "expenses.view");
  const canBackdate = can(user, "expenses.backdate");
  const canVoid = can(user, "expenses.void");
  const canTypes = can(user, "expenses.categories");
  const [cats, setCats] = useState([]);
  const [from, setFrom] = useState(today());
  const [to, setTo] = useState(today());
  const [rows, setRows] = useState([]);
  const [form, setForm] = useState({ category_id: "", amount: "", paid_from: "CASH_DRAWER", description: "", business_date: today() });
  const [newCat, setNewCat] = useState("");
  const [voiding, setVoiding] = useState(null);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const loadCats = () => api.expenseCategories().then(setCats).catch((e) => setError(e.message));
  const load = useCallback(() => {
    if (!canList) return;
    api.expenses(branchId, from, to).then((r) => { setRows(r); setError(""); }).catch((e) => setError(e.message));
  }, [branchId, from, to, canList]);
  useEffect(() => { loadCats(); }, []);
  useEffect(() => { load(); }, [load]);

  async function add(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const r = await api.addExpense(branchId, {
        category_id: Number(form.category_id), amount: Number(form.amount), paid_from: form.paid_from,
        description: form.description || null, business_date: canBackdate ? form.business_date : today(),
      });
      setMessage(`Saved ${r.expense_no}`);
      setForm({ ...form, amount: "", description: "" });
      load();
      onChanged?.();
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  async function addCategory(e) {
    e.preventDefault();
    try {
      await api.addExpenseCategory(newCat);
      setNewCat("");
      loadCats();
    } catch (err) {
      setError(err.message);
    }
  }

  const live = rows.filter((r) => r.status === "COMPLETED");
  const total = live.reduce((a, r) => a + Number(r.amount), 0);
  const byCat = Object.entries(live.reduce((a, r) => ({ ...a, [r.category]: (a[r.category] || 0) + Number(r.amount) }), {}))
    .sort((a, b) => b[1] - a[1]);

  return (
    <main className="page">
      <header className="page__head"><h1>Expenses</h1></header>

      {canCreate && <form className="panel expense-form" onSubmit={add}>
        <h2>Record an expense</h2>
        <div className="field">
          <span>Type</span>
          <div className="pay__methods" role="radiogroup" aria-label="Expense type">
            {cats.map((c) => (
              <button key={c.category_id} type="button" role="radio" aria-checked={String(form.category_id) === String(c.category_id)}
                      className={`chip ${String(form.category_id) === String(c.category_id) ? "is-on" : ""}`}
                      onClick={() => setForm({ ...form, category_id: c.category_id })}>{c.name}</button>
            ))}
          </div>
        </div>
        <div className="form-grid form-grid--4">
          <label className="field"><span>Amount</span>
            <input type="number" min="1" step="any" inputMode="decimal" required value={form.amount}
                   onChange={(e) => setForm({ ...form, amount: e.target.value })} /></label>
          <label className="field"><span>Paid from</span>
            <select value={form.paid_from} onChange={(e) => setForm({ ...form, paid_from: e.target.value })}>
              {SOURCES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
            </select></label>
          <label className="field"><span>Note</span>
            <input value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} placeholder="Diesel for van" /></label>
          {canBackdate && (
            <label className="field"><span>Date</span>
              <input type="date" value={form.business_date} max={today()} onChange={(e) => setForm({ ...form, business_date: e.target.value })} /></label>
          )}
        </div>
        {form.paid_from === "CASH_DRAWER" && <p className="muted">Cash from the drawer is taken off the cash expected at closing.</p>}
        {message && <p className="alert alert--ok">{message}</p>}
        {error && <p className="alert alert--error">{error}</p>}
        <div><button className="btn btn--primary" disabled={busy || !form.category_id || !(Number(form.amount) > 0)}>
          {busy ? "Saving…" : `Save expense${Number(form.amount) > 0 ? ` of ${rs(form.amount)}` : ""}`}</button></div>
      </form>}

      {canList && <>
      <div className="page__head">
        <h2>{from === to ? (from === today() ? "Today" : from) : `${from} to ${to}`}: {rs(total)}</h2>
        <div className="filters">
          <label className="field field--inline"><span>From</span>
            <input type="date" value={from} max={today()} onChange={(e) => { setFrom(e.target.value); if (e.target.value > to) setTo(e.target.value); }} /></label>
          <label className="field field--inline"><span>To</span>
            <input type="date" value={to} min={from} max={today()} onChange={(e) => setTo(e.target.value)} /></label>
        </div>
      </div>

      {byCat.length > 1 && (
        <p className="page__summary">{byCat.map(([c, v]) => `${c} ${rs(v)}`).join(", ")}</p>
      )}

      <div className="table-wrap">
        <table className="table">
          <thead><tr><th>Date</th><th>Type</th><th>Note</th><th>Paid from</th><th>By</th><th className="num">Amount</th>{canVoid && <th></th>}</tr></thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.expense_id} className={r.status === "VOID" ? "is-void" : ""}>
                <td>{r.business_date} {timeOnly(r.created_at)}</td>
                <td>{r.category}</td>
                <td className="wrap">{r.description}{r.ref_no ? ` (${r.ref_no})` : ""}{r.void_reason ? ` (cancelled: ${r.void_reason})` : ""}</td>
                <td>{SOURCE_LABEL[r.paid_from]}</td>
                <td>{r.created_by_name}</td>
                <td className="num">{rs(r.amount)}</td>
                {canVoid && <td>{r.status === "COMPLETED" && <button className="link-btn" onClick={() => setVoiding(r)}>Cancel</button>}</td>}
              </tr>
            ))}
            {!rows.length && <tr><td colSpan={7} className="table__empty">No expenses in this period.</td></tr>}
          </tbody>
        </table>
      </div>

      </>}

      {canTypes && (
        <form className="inline-form" onSubmit={addCategory}>
          <input value={newCat} onChange={(e) => setNewCat(e.target.value)} placeholder="New expense type" minLength={2} required aria-label="New expense type" />
          <button className="btn btn--ghost">Add expense type</button>
        </form>
      )}

      {voiding && <VoidModal expense={voiding} onClose={() => setVoiding(null)} onDone={() => { setVoiding(null); load(); onChanged?.(); }} />}
    </main>
  );
}
