import { useEffect, useState } from "react";
import { printDoc } from "../print.js";
import { api } from "../api.js";
import { balanceLabel, can, dateTime, rs, today } from "../format.js";
import Modal from "../components/Modal.jsx";
import AddressBook from "../components/AddressBook.jsx";
import CustomerAppAccess from "../components/CustomerAppAccess.jsx";
import NewCustomerModal from "../components/NewCustomerModal.jsx";
import ReceivePaymentModal from "../components/ReceivePaymentModal.jsx";
import ScheduleModal from "../components/ScheduleModal.jsx";
import { BrandLogo, useCompanyName } from "../components/Brand.jsx";
import BillModal, { BILL_STATUS } from "../components/BillModal.jsx";

const SHOW = [["active", "Active"], ["owes", "Owe money"], ["bottles", "Have our bottles"], ["inactive", "Inactive"], ["all", "All"]];
const TYPES = [["HOME", "Home"], ["CORPORATE", "Office / corporate"], ["WALK_IN", "Shop regular"]];
const ENTRY = { OPENING: "Opening balance", SALE: "Sale", PAYMENT: "Payment", DEPOSIT_REFUND: "Deposit refund",
                ADJUSTMENT: "Adjustment", VOID: "Cancelled sale" };
const BOTTLE = { OPENING: "Opening", ISSUE: "Given", RETURN: "Returned", ADJUSTMENT: "Adjustment", VOID: "Cancelled sale" };

function monthStart() { return today().slice(0, 8) + "01"; }

// ---------------------------------------------------------------------------
function Statement({ customer }) {
  const companyName = useCompanyName();
  const [from, setFrom] = useState(monthStart());
  const [to, setTo] = useState(today());
  const [st, setSt] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    if (to < from) return;
    api.statement(customer.customer_id, from, to).then((s) => { setSt(s); setError(""); }).catch((e) => setError(e.message));
  }, [customer.customer_id, from, to]);

  return (
    <div className="pay">
      <div className="filters no-print">
        <label className="field field--inline"><span>From</span>
          <input type="date" value={from} max={to} onChange={(e) => setFrom(e.target.value)} /></label>
        <label className="field field--inline"><span>To</span>
          <input type="date" value={to} min={from} max={today()} onChange={(e) => setTo(e.target.value)} /></label>
        <button className="btn btn--ghost" onClick={() => printDoc("bill")} disabled={!st}>Print statement</button>
      </div>
      {error && <p className="alert alert--error">{error}</p>}
      {st && (
        <article className="statement" id="print-area">
          <header className="statement__head">
            <div className="doc-brand">
              <BrandLogo size={48} />
              <div>
                <h2>{companyName}</h2>
                <div className="muted">{st.branch.name}{[st.branch.address, st.branch.phone].filter(Boolean).map((x) => `, ${x}`).join("")}</div>
              </div>
            </div>
            <div className="statement__title">
              <strong>Account statement</strong>
              <div>{st.date_from} to {st.date_to}</div>
            </div>
          </header>
          <div className="statement__to">
            <strong>{st.customer.full_name}</strong> ({st.customer.code})<br />
            {st.customer.phone}{st.customer.address_line ? `, ${st.customer.address_line}` : ""}{st.customer.area ? `, ${st.customer.area}` : ""}
          </div>

          <table className="table table--compact statement__table">
            <thead>
              <tr><th>Date</th><th>Details</th><th>Ref</th><th className="num">Charged</th><th className="num">Paid</th><th className="num">Balance</th></tr>
            </thead>
            <tbody>
              <tr className="statement__open"><td colSpan={5}>Opening balance</td><td className="num">{rs(st.opening_balance)}</td></tr>
              {st.entries.map((e) => (
                <tr key={e.entry_id}>
                  <td>{dateTime(e.created_at)}</td>
                  <td>{ENTRY[e.entry_type]}{e.details ? `: ${e.details}` : ""}</td>
                  <td>{e.ref_no}</td>
                  <td className="num">{Number(e.debit) ? rs(e.debit) : ""}</td>
                  <td className="num">{Number(e.credit) ? rs(e.credit) : ""}</td>
                  <td className="num">{rs(e.balance)}</td>
                </tr>
              ))}
              {!st.entries.length && <tr><td colSpan={6} className="table__empty">No transactions in this period.</td></tr>}
              <tr className="table__total">
                <td colSpan={3}>Closing balance ({balanceLabel(st.closing_balance).text.toLowerCase()})</td>
                <td className="num">{rs(st.total_debit)}</td><td className="num">{rs(st.total_credit)}</td>
                <td className="num">{rs(st.closing_balance)}</td>
              </tr>
            </tbody>
          </table>

          <h3 className="statement__sub">Our bottles with you</h3>
          <table className="table table--compact statement__table">
            <thead><tr><th>Date</th><th>What happened</th><th>Ref</th><th className="num">Bottles</th><th className="num">Deposit</th><th className="num">With you</th></tr></thead>
            <tbody>
              <tr className="statement__open"><td colSpan={5}>At start of period</td><td className="num">{st.opening_bottles}</td></tr>
              {st.bottle_movements.map((b) => (
                <tr key={b.movement_id}>
                  <td>{dateTime(b.created_at)}</td>
                  <td>{BOTTLE[b.movement_type]} {b.container}{b.owned_change ? `, ${b.owned_change} bought` : ""}</td>
                  <td>{b.ref_no}</td>
                  <td className="num">{b.qty_change > 0 ? `+${b.qty_change}` : b.qty_change || ""}</td>
                  <td className="num">{Number(b.deposit_change) ? rs(b.deposit_change) : ""}</td>
                  <td className="num">{b.held_after}</td>
                </tr>
              ))}
              <tr className="table__total"><td colSpan={5}>Bottles with you now (deposit held {rs(st.customer.deposit_held)})</td>
                <td className="num">{st.closing_bottles}</td></tr>
            </tbody>
          </table>
        </article>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
function EditForm({ customer, manager, priceLists, onSaved }) {
  const [f, setF] = useState({
    full_name: customer.full_name, phone: customer.phone, alt_phone: customer.alt_phone || "",
    customer_type: customer.customer_type, credit_limit: customer.credit_limit, billing_mode: customer.billing_mode || "PAY_NOW",
    price_list_id: customer.price_list_id ?? "", notes: customer.notes || "", is_active: customer.is_active,
    address_line: customer.address_line || "", area: customer.area || "", landmark: customer.landmark || "",
  });
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => { setSaved(false); setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }); };

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const { billing_mode: mode, ...fields } = f;
      let updated = await api.updateCustomer(customer.customer_id, {
        ...fields, credit_limit: Number(customer.credit_limit) || 0,     // khata is saved separately below
        price_list_id: f.price_list_id === "" ? null : Number(f.price_list_id),
        alt_phone: f.alt_phone || null, notes: f.notes || null,
        area: f.area || null, landmark: f.landmark || null, address_line: f.address_line || null,
      });
      const limit = Number(f.credit_limit) || 0;
      if (mode !== (customer.billing_mode || "PAY_NOW") || (mode === "CREDIT" && limit !== Number(customer.credit_limit))) {
        updated = await api.setCustomerKhata(customer.customer_id, mode, mode === "CREDIT" ? limit : null);
      }
      setSaved(true);
      onSaved(updated);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="form-grid" onSubmit={submit}>
      <label className="field"><span>Full name</span><input value={f.full_name} onChange={set("full_name")} required minLength={2} /></label>
      <label className="field"><span>Khata {manager ? "" : "(needs permission)"}</span>
        <select value={f.billing_mode} onChange={set("billing_mode")} disabled={!manager}>
          <option value="PAY_NOW">No khata: pays each time</option>
          <option value="CREDIT">Khata with a credit limit</option>
          <option value="MONTHLY">Khata, no limit: pays at month end</option>
        </select>
      </label>
      <label className="field"><span>Type</span>
        <select value={f.customer_type} onChange={set("customer_type")}>
          {TYPES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
        </select></label>
      <label className="field"><span>Phone</span><input value={f.phone} onChange={set("phone")} required inputMode="tel" /></label>
      <label className="field"><span>Second phone</span><input value={f.alt_phone} onChange={set("alt_phone")} inputMode="tel" /></label>
      <label className="field field--wide"><span>Address</span><input value={f.address_line} onChange={set("address_line")} /></label>
      <label className="field"><span>Area</span><input value={f.area} onChange={set("area")} /></label>
      <label className="field"><span>Landmark</span><input value={f.landmark} onChange={set("landmark")} placeholder="Near…" /></label>
      {f.billing_mode === "CREDIT" && (
        <label className="field"><span>Credit limit (may owe up to)</span>
          <input type="number" min="1" required value={f.credit_limit} onChange={set("credit_limit")} disabled={!manager} /></label>
      )}
      <label className="field"><span>Price list {manager ? "" : "(needs permission)"}</span>
        <select value={f.price_list_id} onChange={set("price_list_id")} disabled={!manager}>
          <option value="">Normal prices</option>
          {priceLists.map((p) => <option key={p.price_list_id} value={p.price_list_id}>{p.name}</option>)}
        </select></label>
      <label className="field field--wide"><span>Notes</span><input value={f.notes} onChange={set("notes")} /></label>
      <label className="check-field field--wide">
        <input type="checkbox" checked={f.is_active} onChange={set("is_active")} />
        <span>Active customer (inactive customers don't appear in searches)</span>
      </label>
      {error && <p className="alert alert--error field--wide">{error}</p>}
      {saved && <p className="alert alert--ok field--wide">Saved.</p>}
      <div className="field--wide form-actions"><button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save changes"}</button></div>
    </form>
  );
}

// ---------------------------------------------------------------------------
function CustomerBills({ customer, user, onChanged }) {
  const [rows, setRows] = useState(null);
  const [open, setOpen] = useState(null);
  const load = () => api.customerBills(customer.customer_id).then(setRows).catch(() => setRows([]));
  useEffect(() => { load(); }, [customer.customer_id]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!rows) return <p className="muted">Loading…</p>;
  const d = (x) => new Date(x + "T00:00:00").toLocaleDateString("en-PK", { day: "numeric", month: "short", year: "numeric" });
  return (
    <div className="pay">
      <p className="muted">{customer.billing_mode === "MONTHLY" ? "Pays by monthly bill." : "Pays each time."} Open on bills: {rs(customer.open_bills_amount)}.</p>
      <div className="table-wrap">
        <table className="table table--compact table--click">
          <thead><tr><th>Bill</th><th>Period</th><th className="num">Due</th><th className="num">Paid</th><th className="num">Remaining</th><th>Status</th></tr></thead>
          <tbody>
            {rows.map((b) => (
              <tr key={b.bill_id} onClick={() => setOpen(b.bill_id)}>
                <td>{b.bill_no}</td><td>{d(b.period_from)} – {d(b.period_to)}</td><td className="num">{rs(b.amount_due)}</td>
                <td className="num">{rs(b.paid_amount)}</td><td className="num">{rs(b.remaining)}</td>
                <td><span className={`pill pill--${BILL_STATUS[b.status][1]}`}>{BILL_STATUS[b.status][0]}</span></td>
              </tr>
            ))}
            {!rows.length && <tr><td colSpan={6} className="table__empty">No bills yet.</td></tr>}
          </tbody>
        </table>
      </div>
      {open && <BillModal billId={open} user={user} onClose={() => setOpen(null)} onChanged={() => { load(); onChanged(); }} />}
    </div>
  );
}

// ---------------------------------------------------------------------------
function CustomerModal({ customerId, user, branch, onClose, onChanged }) {
  const [c, setC] = useState(null);
  const [tab, setTab] = useState(can(user, "customers.statement") ? "statement" : "edit");
  const [priceLists, setPriceLists] = useState([]);
  const [action, setAction] = useState(null);
  const [error, setError] = useState("");
  const manager = can(user, "customers.credit");
  const tabs = [["statement", "Statement", "customers.statement"], ["bills", "Bills", "billing.view"], ["edit", "Details", "customers.edit"],
                ["addresses", "Addresses", "customers.view"], ["app", "Customer app", "customers.view"]]
    .filter(([, , perm]) => can(user, perm));

  const load = () => api.getCustomer(customerId).then(setC).catch((e) => setError(e.message));
  useEffect(() => {
    load();
    if (manager) api.priceLists().then(setPriceLists).catch(() => {});
  }, [customerId]); // eslint-disable-line react-hooks/exhaustive-deps

  if (!c) {
    return <Modal title="Customer" onClose={onClose}>{error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>}</Modal>;
  }
  const bal = balanceLabel(c.account_balance);

  return (
    <Modal title={c.full_name} onClose={onClose} wide>
      <div className="pay">
        <div className="customer__facts no-print">
          <span className="muted">{c.code}, {c.phone}</span>
          <span className={`pill pill--${bal.tone}`}>{bal.text}</span>
          <span className="pill pill--bottles">{c.bottles_held} of our bottles</span>
          {Number(c.bottles_owned) > 0 && <span className="pill pill--owned">Owns {c.bottles_owned} bottle{Number(c.bottles_owned) === 1 ? "" : "s"}</span>}
          {!c.is_active && <span className="pill pill--void">Inactive</span>}
        </div>
        <div className="customer__actions no-print">
          {can(user, "payments.receive") && <button className="btn btn--ghost" onClick={() => setAction("payment")}>Receive payment</button>}
          {can(user, "deliveries.recurring") && <button className="btn btn--ghost" onClick={() => setAction("schedule")}>Regular deliveries</button>}
        </div>
        <div className="chips no-print" role="tablist">
          {tabs.map(([id, label]) => (
            <button key={id} role="tab" aria-selected={tab === id} className={`chip ${tab === id ? "is-on" : ""}`}
                    onClick={() => setTab(id)}>{label}</button>
          ))}
        </div>
        {tab === "statement" && can(user, "customers.statement") && <Statement customer={c} key={c.account_balance} />}
        {tab === "bills" && can(user, "billing.view") && <CustomerBills customer={c} user={user} onChanged={() => { load(); onChanged(); }} />}
        {tab === "app" && <CustomerAppAccess customer={c} canEdit={can(user, "customers.edit")} />}
        {tab === "addresses" && <AddressBook customerId={c.customer_id} canEdit={can(user, "customers.edit")} onChanged={() => { load(); onChanged(); }} />}
        {tab === "edit" && can(user, "customers.edit") && <EditForm customer={c} manager={manager} priceLists={priceLists}
                                     onSaved={(u) => { setC({ ...c, ...u }); onChanged(); }} />}
      </div>
      {action === "payment" && (
        <ReceivePaymentModal branchId={branch.branch_id} customer={c} onClose={() => setAction(null)}
                             onDone={() => { load(); onChanged(); }} />
      )}
      {action === "schedule" && <ScheduleModal customer={c} onClose={() => setAction(null)} />}
    </Modal>
  );
}

// ---------------------------------------------------------------------------
export default function Customers({ user, branch, onChanged }) {
  const [q, setQ] = useState("");
  const [show, setShow] = useState("active");
  const [rows, setRows] = useState([]);
  const [open, setOpen] = useState(null);
  const [adding, setAdding] = useState(false);
  const [error, setError] = useState("");
  const [version, setVersion] = useState(0);

  useEffect(() => {
    const t = setTimeout(() => {
      api.customers({ q: q.trim() || undefined, show, limit: 200 })
        .then((r) => { setRows(r); setError(""); })
        .catch((e) => setError(e.message));
    }, 250);
    return () => clearTimeout(t);
  }, [q, show, version]);

  // tell the rest of the app only when the customer window closes: telling it earlier reloads this
  // screen and would close the window while it is being used
  const [dirty, setDirty] = useState(false);
  const refresh = () => { setVersion((v) => v + 1); setDirty(true); };
  const closeCustomer = () => { setOpen(null); if (dirty) { setDirty(false); onChanged?.(); } };
  const owed = rows.reduce((a, r) => a + Math.max(Number(r.account_balance), 0), 0);
  const bottles = rows.reduce((a, r) => a + Number(r.bottles_held), 0);

  return (
    <main className="page">
      <header className="page__head">
        <h1>Customers</h1>
        <div className="filters">
          <input className="search__input page__search" placeholder="Name, phone, code or area" value={q}
                 onChange={(e) => setQ(e.target.value)} aria-label="Search customers" />
          {can(user, "customers.create") && <button className="btn btn--primary" onClick={() => setAdding(true)}>New customer</button>}
        </div>
      </header>
      <div className="chips" role="radiogroup" aria-label="Show">
        {SHOW.map(([id, label]) => (
          <button key={id} role="radio" aria-checked={show === id} className={`chip ${show === id ? "is-on" : ""}`}
                  onClick={() => setShow(id)}>{label}</button>
        ))}
      </div>
      <p className="page__summary">
        {rows.length}{rows.length === 200 ? "+" : ""} customers. They owe <strong>{rs(owed)}</strong> and hold <strong>{bottles}</strong> of our bottles.
      </p>
      {error && <p className="alert alert--error">{error}</p>}

      <div className="table-wrap">
        <table className="table table--click">
          <thead>
            <tr><th>Customer</th><th>Phone</th><th>Area</th><th className="num">Account</th>
              <th className="num">Bottles</th><th className="num">Credit limit</th><th>Last purchase</th></tr>
          </thead>
          <tbody>
            {rows.map((c) => {
              const b = balanceLabel(c.account_balance);
              return (
                <tr key={c.customer_id} onClick={() => setOpen(c.customer_id)} tabIndex={0}
                    onKeyDown={(e) => e.key === "Enter" && setOpen(c.customer_id)} className={c.is_active ? "" : "is-void"}>
                  <td><strong>{c.full_name}</strong> <span className="muted">{c.code}</span></td>
                  <td>{c.phone}</td>
                  <td>{c.area || ""}</td>
                  <td className={`num ${b.tone === "owes" ? "neg" : ""}`}>{b.tone === "clear" ? "" : b.text}</td>
                  <td className="num">{c.bottles_held || ""}</td>
                  <td className="num">{Number(c.credit_limit) ? rs(c.credit_limit) : ""}</td>
                  <td>{c.last_sale_at ? dateTime(c.last_sale_at) : ""}</td>
                </tr>
              );
            })}
            {!rows.length && <tr><td colSpan={7} className="table__empty">No customers match.</td></tr>}
          </tbody>
        </table>
      </div>

      {open && <CustomerModal customerId={open} user={user} branch={branch} onClose={closeCustomer} onChanged={refresh} />}
      {adding && (
        <NewCustomerModal branchId={branch.branch_id} canCredit={can(user, "customers.credit")} canPrices={can(user, "prices.manage")} onClose={() => setAdding(false)}
                          onCreated={(id) => { setAdding(false); refresh(); setOpen(id); }} />
      )}
    </main>
  );
}
