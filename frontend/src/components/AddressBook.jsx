import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";

const LABELS = ["Home", "Office", "Shop", "Other"];
const blank = { label: "Home", address_line: "", area: "", landmark: "", make_default: false };
export const addressText = (a) => [a.address_line, a.area].filter(Boolean).join(", ");

// Add or change one address
function AddressForm({ customerId, address, onSaved, onCancel }) {
  const [f, setF] = useState(address ? { label: address.label, address_line: address.address_line, area: address.area || "",
                                         landmark: address.landmark || "", make_default: false } : blank);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value });

  async function save() {
    if (f.address_line.trim().length < 2) { setError("Enter the address"); return; }
    setBusy(true); setError("");
    try {
      const body = { ...f, area: f.area || null, landmark: f.landmark || null };
      const r = address ? await api.updateAddress(customerId, address.address_id, body) : await api.addAddress(customerId, body);
      onSaved(r);
    } catch (e) { setError(e.message); setBusy(false); }
  }

  return (
    <div className="address-form">
      <div className="chips" role="radiogroup" aria-label="Address name">
        {LABELS.map((l) => (
          <button key={l} type="button" role="radio" aria-checked={f.label === l} className={`chip ${f.label === l ? "is-on" : ""}`}
                  onClick={() => setF({ ...f, label: l })}>{l}</button>
        ))}
      </div>
      <div className="form-grid">
        <label className="field field--wide"><span>Address</span>
          <input value={f.address_line} onChange={set("address_line")} placeholder="House, street, block" autoFocus /></label>
        <label className="field"><span>Area</span><input value={f.area} onChange={set("area")} placeholder="Johar Town" /></label>
        <label className="field"><span>Landmark</span><input value={f.landmark} onChange={set("landmark")} placeholder="Near mosque, gate 2…" /></label>
        {!(address && address.is_default) && (
          <label className="check-field field--wide"><input type="checkbox" checked={f.make_default} onChange={set("make_default")} />
            <span>Make this the default address</span></label>
        )}
      </div>
      {error && <p className="alert alert--error">{error}</p>}
      <div className="form-actions">
        <button type="button" className="btn btn--ghost" onClick={onCancel}>Cancel</button>
        <button type="button" className="btn btn--primary" disabled={busy} onClick={save}>{busy ? "Saving…" : "Save address"}</button>
      </div>
    </div>
  );
}

// Customer > Addresses: all delivery addresses, one is the default
export default function AddressBook({ customerId, canEdit, onChanged }) {
  const [list, setList] = useState(null);
  const [editing, setEditing] = useState(null);         // "new" | address
  const [error, setError] = useState("");
  const load = useCallback(() => api.customerAddresses(customerId).then(setList).catch((e) => setError(e.message)), [customerId]);
  useEffect(() => { load(); }, [load]);

  async function act(fn) {
    setError("");
    try { setList(await fn()); onChanged?.(); } catch (e) { setError(e.message); }
  }

  if (!list) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;
  return (
    <div className="address-book">
      <p className="muted">Orders go to the default address unless another one is chosen when ordering.</p>
      {list.map((a) => (
        editing && editing !== "new" && editing.address_id === a.address_id ? (
          <AddressForm key={a.address_id} customerId={customerId} address={a}
                       onSaved={(r) => { setList(r.addresses); setEditing(null); onChanged?.(); }} onCancel={() => setEditing(null)} />
        ) : (
          <div key={a.address_id} className={`address-card ${a.is_default ? "is-default" : ""}`}>
            <div>
              <strong>{a.label}</strong>{a.is_default && <span className="pill pill--clear">Default</span>}
              <div>{addressText(a)}</div>
              {a.landmark && <div className="muted small">{a.landmark}</div>}
            </div>
            {canEdit && (
              <div className="address-card__actions">
                {!a.is_default && <button type="button" className="btn btn--ghost btn--sm" onClick={() => act(() => api.setDefaultAddress(a.address_id))}>Make default</button>}
                <button type="button" className="btn btn--ghost btn--sm" onClick={() => setEditing(a)}>Change</button>
                {list.length > 1 && (
                  <button type="button" className="btn btn--text btn--sm" onClick={() => {
                    if (window.confirm(`Remove the ${a.label} address?`)) act(() => api.deleteAddress(a.address_id));
                  }}>Remove</button>
                )}
              </div>
            )}
          </div>
        )
      ))}
      {!list.length && <p className="muted">No address saved yet.</p>}
      {error && <p className="alert alert--error">{error}</p>}
      {canEdit && (editing === "new"
        ? <AddressForm customerId={customerId} onSaved={(r) => { setList(r.addresses); setEditing(null); onChanged?.(); }} onCancel={() => setEditing(null)} />
        : <div><button type="button" className="btn btn--ghost" onClick={() => setEditing("new")}>+ Add another address</button></div>)}
    </div>
  );
}

// Choose where an order goes: the default is picked first; another can be chosen or added
export function AddressPicker({ customerId, value, onChange, canAdd = true }) {
  const [list, setList] = useState(null);
  const [adding, setAdding] = useState(false);
  useEffect(() => {
    api.customerAddresses(customerId).then((l) => {
      setList(l);
      if (!value && l.length) onChange(l.find((a) => a.is_default) || l[0]);
    }).catch(() => setList([]));
  }, [customerId]); // eslint-disable-line react-hooks/exhaustive-deps

  if (!list) return <p className="muted">Loading addresses…</p>;
  return (
    <div className="address-pick" role="radiogroup" aria-label="Deliver to">
      {list.map((a) => (
        <button key={a.address_id} type="button" role="radio" aria-checked={value?.address_id === a.address_id}
                className={`address-pick__item ${value?.address_id === a.address_id ? "is-on" : ""}`} onClick={() => onChange(a)}>
          <span className="address-pick__label">{a.label}{a.is_default ? " · default" : ""}</span>
          <span>{addressText(a)}</span>
          {a.landmark && <small className="muted">{a.landmark}</small>}
        </button>
      ))}
      {canAdd && (adding
        ? <AddressForm customerId={customerId}
                       onSaved={(r) => { setList(r.addresses); setAdding(false); onChange(r.addresses.find((a) => a.address_id === r.saved_address_id)); }}
                       onCancel={() => setAdding(false)} />
        : <button type="button" className="address-pick__add" onClick={() => setAdding(true)}>+ New address</button>)}
    </div>
  );
}
