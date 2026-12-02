import { useRef, useState } from "react";
import { api, newIdempotencyKey } from "../api.js";
import { balanceLabel, rs } from "../format.js";
import Modal from "./Modal.jsx";

const METHODS = ["CASH", "JAZZCASH", "EASYPAISA", "CARD", "BANK"];
const LABEL = { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", CARD: "Card", BANK: "Bank transfer" };

export default function ReceivePaymentModal({ branchId, customer, onClose, onDone }) {
  const owes = Math.max(Number(customer.account_balance), 0);
  const [amount, setAmount] = useState(owes ? String(owes) : "");
  const [method, setMethod] = useState("CASH");
  const [reference, setReference] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [result, setResult] = useState(null);
  const key = useRef(newIdempotencyKey());

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const r = await api.receivePayment(branchId, {
        customer_id: customer.customer_id, amount: Number(amount), method, reference: reference || null,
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
      <Modal title="Payment received" onClose={onClose}
             footer={<button className="btn btn--primary" onClick={onClose}>Done</button>}>
        <p className="big-confirm">{rs(result.amount)} received from {customer.full_name}</p>
        <p className="muted">Receipt {result.receipt_no}</p>
        <p className="pay__after">Account now: <strong>{balanceLabel(result.balance).text}</strong></p>
      </Modal>
    );
  }

  const after = Number(customer.account_balance) - (Number(amount) || 0);
  return (
    <Modal title={`Receive payment from ${customer.full_name}`} onClose={busy ? null : onClose}>
      <form className="pay" onSubmit={submit}>
        <p>Current account: <strong>{balanceLabel(customer.account_balance).text}</strong></p>
        <div className="pay__methods" role="radiogroup" aria-label="Payment method">
          {METHODS.map((m) => (
            <button key={m} type="button" role="radio" aria-checked={method === m}
                    className={`chip ${method === m ? "is-on" : ""}`} onClick={() => setMethod(m)}>{LABEL[m]}</button>
          ))}
        </div>
        <label className="field">
          <span>Amount</span>
          <input type="number" min="1" step="any" inputMode="decimal" required autoFocus
                 value={amount} onChange={(e) => setAmount(e.target.value)} />
        </label>
        {method !== "CASH" && (
          <label className="field">
            <span>Transaction ID (optional)</span>
            <input value={reference} onChange={(e) => setReference(e.target.value)} />
          </label>
        )}
        {Number(amount) > 0 && <p className="pay__after">After payment: <strong>{balanceLabel(after).text}</strong></p>}
        {error && <p className="alert alert--error" role="alert">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy || !(Number(amount) > 0)}>
          {busy ? "Saving…" : `Receive ${rs(amount)}`}
        </button>
      </form>
    </Modal>
  );
}
