import { useEffect, useState } from "react";
import { api } from "../api.js";
import Modal from "./Modal.jsx";

export default function NewCustomerModal({ branchId, canCredit = false, canPrices = false, onCreated, onClose }) {
  const [form, setForm] = useState({ full_name: "", phone: "", area: "", address_line: "", customer_type: "HOME", billing_mode: "PAY_NOW", credit_limit: "", price_list_id: "" });
  const [lists, setLists] = useState([]);
  const priceAllowed = canCredit || canPrices;
  useEffect(() => { if (priceAllowed) api.priceLists().then(setLists).catch(() => setLists([])); }, [priceAllowed]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value });

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const body = { ...form, address_line: form.address_line || null, area: form.area || null };
      const { billing_mode: mode, credit_limit: limit, price_list_id: listId, ...fields } = body;
      const { customer_id } = await api.createCustomer(branchId, fields);
      if (mode !== "PAY_NOW") await api.setCustomerKhata(customer_id, mode, mode === "CREDIT" ? Number(limit) : null);
      if (listId) await api.setCustomersPriceList(Number(listId), [customer_id]);
      onCreated(customer_id);
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title="New customer" onClose={onClose}>
      <form className="form-grid" onSubmit={submit}>
        <label className="field">
          <span>Full name</span>
          <input value={form.full_name} onChange={set("full_name")} required minLength={2} />
        </label>
        <label className="field">
          <span>Phone</span>
          <input value={form.phone} onChange={set("phone")} required inputMode="tel" placeholder="03001234567" />
        </label>
        <label className="field">
          <span>Type</span>
          <select value={form.customer_type} onChange={set("customer_type")}>
            <option value="HOME">Home</option>
            <option value="CORPORATE">Office / corporate</option>
            <option value="WALK_IN">Shop regular</option>
          </select>
        </label>
        <label className="field">
          <span>Khata</span>
          <select value={form.billing_mode} onChange={set("billing_mode")} disabled={!canCredit}>
            <option value="PAY_NOW">No khata: pays each time</option>
            <option value="CREDIT">Khata with a credit limit</option>
            <option value="MONTHLY">Khata, no limit: pays at month end</option>
          </select>
          {!canCredit && <small className="muted field__hint">A manager can open a khata later.</small>}
        </label>
        {form.billing_mode === "CREDIT" && (
          <label className="field">
            <span>Credit limit (may owe up to)</span>
            <input type="number" min="1" required value={form.credit_limit} onChange={set("credit_limit")} />
          </label>
        )}
        <label className="field">
          <span>Prices</span>
          <select value={form.price_list_id} onChange={set("price_list_id")} disabled={!priceAllowed}>
            <option value="">Normal prices</option>
            {lists.map((l) => <option key={l.price_list_id} value={l.price_list_id}>{l.name}</option>)}
          </select>
          {!priceAllowed && <small className="muted field__hint">A manager can set special prices later.</small>}
        </label>
        <label className="field">
          <span>Area</span>
          <input value={form.area} onChange={set("area")} placeholder="Johar Town" />
        </label>
        <label className="field field--wide">
          <span>Address</span>
          <input value={form.address_line} onChange={set("address_line")} placeholder="House, street, block" />
        </label>
        {error && <p className="alert alert--error field--wide" role="alert">{error}</p>}
        <div className="field--wide form-actions">
          <button type="button" className="btn btn--ghost" onClick={onClose}>Cancel</button>
          <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save customer"}</button>
        </div>
      </form>
    </Modal>
  );
}
