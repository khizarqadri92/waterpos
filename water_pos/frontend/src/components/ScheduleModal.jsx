import { useEffect, useState } from "react";
import { api } from "../api.js";
import Modal from "./Modal.jsx";

const DAYS = [[1, "Mon"], [2, "Tue"], [3, "Wed"], [4, "Thu"], [5, "Fri"], [6, "Sat"], [7, "Sun"]];
const dayNames = (ds) => DAYS.filter(([d]) => ds.includes(d)).map(([, n]) => n).join(", ");

// Regular deliveries for one customer: "2 bottles every Mon and Thu"
export default function ScheduleModal({ customer, onClose }) {
  const [list, setList] = useState([]);
  const [products, setProducts] = useState([]);
  const [form, setForm] = useState({ product_id: "", qty: 1, weekdays: [] });
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const load = () => api.recurring(customer.customer_id).then(setList).catch((e) => setError(e.message));
  useEffect(() => {
    load();
    api.products().then((ps) => {
      const deliverable = ps.filter((p) => ["WATER_RETURNABLE", "WATER_NEW_BOTTLE", "RETAIL"].includes(p.kind));
      setProducts(deliverable);
      setForm((f) => ({ ...f, product_id: deliverable[0]?.product_id ?? "" }));
    });
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const toggleDay = (d) =>
    setForm((f) => ({ ...f, weekdays: f.weekdays.includes(d) ? f.weekdays.filter((x) => x !== d) : [...f.weekdays, d] }));

  async function save(body) {
    setBusy(true);
    setError("");
    try {
      await api.setRecurring(customer.customer_id, body);
      await load();
      return true;
    } catch (e) {
      setError(e.message);
      return false;
    } finally {
      setBusy(false);
    }
  }

  async function add(e) {
    e.preventDefault();
    if (await save({ product_id: Number(form.product_id), qty: Number(form.qty), weekdays: form.weekdays })) {
      setForm((f) => ({ ...f, qty: 1, weekdays: [] }));
    }
  }

  return (
    <Modal title={`Regular deliveries: ${customer.full_name}`} onClose={onClose} wide>
      <div className="pay">
        {list.length === 0 && <p className="muted">No regular deliveries yet.</p>}
        {list.length > 0 && (
          <ul className="plain-list">
            {list.map((s) => (
              <li key={s.schedule_id} className={s.is_active ? "" : "is-off"}>
                <span><strong>{s.qty} × {s.product_name}</strong> every {dayNames(s.weekdays)}</span>
                <button className="link-btn" disabled={busy}
                        onClick={() => save({ schedule_id: s.schedule_id, product_id: s.product_id, qty: s.qty,
                                              weekdays: s.weekdays, is_active: !s.is_active })}>
                  {s.is_active ? "Pause" : "Resume"}
                </button>
              </li>
            ))}
          </ul>
        )}

        <form className="panel panel--flat" onSubmit={add}>
          <h3>Add a regular delivery</h3>
          <div className="form-grid">
            <label className="field">
              <span>Item</span>
              <select value={form.product_id} onChange={(e) => setForm({ ...form, product_id: e.target.value })}>
                {products.map((p) => <option key={p.product_id} value={p.product_id}>{p.name}</option>)}
              </select>
            </label>
            <label className="field">
              <span>Quantity</span>
              <input type="number" min="1" required value={form.qty}
                     onChange={(e) => setForm({ ...form, qty: e.target.value })} />
            </label>
          </div>
          <div className="field">
            <span>Days</span>
            <div className="pay__methods">
              {DAYS.map(([d, n]) => (
                <button key={d} type="button" aria-pressed={form.weekdays.includes(d)}
                        className={`chip ${form.weekdays.includes(d) ? "is-on" : ""}`} onClick={() => toggleDay(d)}>{n}</button>
              ))}
            </div>
          </div>
          {error && <p className="alert alert--error">{error}</p>}
          <button className="btn btn--primary" disabled={busy || !form.weekdays.length}>Add regular delivery</button>
        </form>
      </div>
    </Modal>
  );
}
