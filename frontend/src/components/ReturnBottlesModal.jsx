import { useRef, useState } from "react";
import { api, newIdempotencyKey } from "../api.js";
import { rs } from "../format.js";
import Modal from "./Modal.jsx";

// Customer hands back our bottles without buying (moving, stopping service...)
export default function ReturnBottlesModal({ branchId, customer, onClose, onDone }) {
  const bottles = customer.bottles || [];
  const [containerId, setContainerId] = useState(bottles[0]?.container_product_id ?? "");
  const held = bottles.find((b) => b.container_product_id === Number(containerId));
  const [qty, setQty] = useState(held?.qty_held ?? 1);
  const [damaged, setDamaged] = useState(0);
  const [refund, setRefund] = useState(Number(held?.deposit_held) > 0 ? "CASH" : "NONE");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [result, setResult] = useState(null);
  const key = useRef(newIdempotencyKey());

  const perBottle = held && held.qty_held ? Number(held.deposit_held) / held.qty_held : 0;
  const refundPreview = refund === "NONE" ? 0 : Math.round(perBottle * qty * 100) / 100;

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const r = await api.returnBottles(branchId, {
        customer_id: customer.customer_id, container_product_id: Number(containerId),
        qty: Number(qty), damaged_qty: Number(damaged), refund_method: refund,
      }, key.current);
      setResult(r);
      onDone();
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  if (result) {
    return (
      <Modal title="Bottles returned" onClose={onClose}
             footer={<button className="btn btn--primary" onClick={onClose}>Done</button>}>
        <p className="big-confirm">{qty} bottle{qty > 1 ? "s" : ""} back from {customer.full_name}</p>
        {result.refund_method === "CASH" && Number(result.deposit_refunded) > 0 && (
          <p className="pay__change">Give back {rs(result.deposit_refunded)} cash</p>
        )}
        {result.refund_method === "ACCOUNT" && <p>{rs(result.deposit_refunded)} credited to their account</p>}
        <p className="muted">{result.return_no}. They still hold {result.bottles_still_held}.</p>
      </Modal>
    );
  }

  if (!bottles.length) {
    return (
      <Modal title="Return bottles" onClose={onClose}>
        <p>{customer.full_name} doesn't hold any of our bottles.</p>
      </Modal>
    );
  }

  return (
    <Modal title={`Return bottles from ${customer.full_name}`} onClose={busy ? null : onClose}>
      <form className="pay" onSubmit={submit}>
        {bottles.length > 1 && (
          <label className="field">
            <span>Bottle type</span>
            <select value={containerId} onChange={(e) => {
              const b = bottles.find((x) => x.container_product_id === Number(e.target.value));
              setContainerId(e.target.value);
              setQty(b?.qty_held ?? 1);
              setDamaged(0);
            }}>
              {bottles.map((b) => (
                <option key={b.container_product_id} value={b.container_product_id}>
                  {b.container_name} ({b.qty_held} held)
                </option>
              ))}
            </select>
          </label>
        )}
        <p>
          Holding <strong>{held?.qty_held}</strong> {held?.container_name}
          {Number(held?.deposit_held) > 0 && <> with {rs(held.deposit_held)} deposit</>}
        </p>
        <div className="form-grid">
          <label className="field">
            <span>Bottles returned</span>
            <input type="number" min="1" max={held?.qty_held} required value={qty}
                   onChange={(e) => setQty(Math.max(1, Math.min(held?.qty_held || 1, Number(e.target.value) || 1)))} />
          </label>
          <label className="field">
            <span>Of which damaged</span>
            <input type="number" min="0" max={qty} value={damaged}
                   onChange={(e) => setDamaged(Math.max(0, Math.min(qty, Number(e.target.value) || 0)))} />
          </label>
        </div>
        {Number(held?.deposit_held) > 0 && (
          <div className="field">
            <span>Deposit</span>
            <div className="pay__methods" role="radiogroup" aria-label="Deposit refund">
              {[["CASH", "Refund cash"], ["ACCOUNT", "Credit account"], ["NONE", "Keep deposit"]].map(([id, label]) => (
                <button key={id} type="button" role="radio" aria-checked={refund === id}
                        className={`chip ${refund === id ? "is-on" : ""}`} onClick={() => setRefund(id)}>{label}</button>
              ))}
            </div>
            {refundPreview > 0 && <p className="muted">Refund {rs(refundPreview)}</p>}
          </div>
        )}
        {error && <p className="alert alert--error" role="alert">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy}>
          {busy ? "Saving…" : "Take back bottles"}
        </button>
      </form>
    </Modal>
  );
}
