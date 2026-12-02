import { useRef, useState } from "react";
import { api, newIdempotencyKey } from "../api.js";
import { isWater } from "../cart.js";
import { balanceLabel, rs, today } from "../format.js";
import Modal from "./Modal.jsx";
import { AddressPicker } from "./AddressBook.jsx";

const METHODS = [["CASH", "Cash"], ["JAZZCASH", "JazzCash"], ["EASYPAISA", "Easypaisa"], ["CARD", "Card"], ["BANK", "Bank transfer"]];
const SLOTS = ["Morning", "Afternoon", "Evening"];
const iso = (d) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10);
const tomorrow = () => { const d = new Date(); d.setDate(d.getDate() + 1); return iso(d); };

// Counter: send the cart as a home-delivery order. Paid now, or the rider collects.
export default function DeliveryOrderModal({ branchId, customer, lines, fee, total, canPayNow, canKhata, onDone, onClose }) {
  const [date, setDate] = useState(today());
  const [slot, setSlot] = useState("");
  const [notes, setNotes] = useState("");
  const refills = lines.filter((l) => l.product.kind === "WATER_RETURNABLE").reduce((a, l) => a + l.qty, 0);
  // the empty bottles for these refills: when and where do we get them?
  const [emptiesWay, setEmptiesWay] = useState("AT_DOOR");    // AT_DOOR | GIVEN_NOW | PICKUP_FIRST | NONE
  const [emptiesQty, setEmptiesQty] = useState(refills);
  const eq = emptiesWay === "NONE" ? 0 : Math.max(0, Math.min(Number(emptiesQty) || 0, refills));
  const khataType = customer?.billing_mode || "PAY_NOW";
  const room = khataType === "MONTHLY" ? Infinity
    : khataType === "CREDIT" ? Number(customer?.credit_limit) - Number(customer?.account_balance) : 0;
  const khataReason = !canKhata ? "Needs permission to put sales on khata"
    : khataType === "PAY_NOW" ? "No khata: this customer pays each time"
    : room < total ? `Only ${rs(Math.max(room, 0))} credit left` : "";
  const [plan, setPlan] = useState(!khataReason && khataType !== "PAY_NOW" ? "KHATA" : "COLLECT");   // COLLECT | PAID | KHATA
  const payNow = plan === "PAID";
  const [method, setMethod] = useState("CASH");
  const [amount, setAmount] = useState(String(total));
  const [reference, setReference] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const key = useRef(null);

  if (!customer) {
    return (
      <Modal title="Home delivery" onClose={onClose}
             footer={<button className="btn btn--primary" onClick={onClose}>OK</button>}>
        <p>Home delivery needs the customer's address. Search the customer at the top of the counter, or add a new
          customer, then press Place delivery order again.</p>
      </Modal>
    );
  }

  const [addr, setAddr] = useState(null);         // where it goes: the default first, another can be picked
  const paid = payNow ? Number(amount) || 0 : 0;

  async function place(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    key.current ||= newIdempotencyKey();
    try {
      const body = {
        customer_id: customer.customer_id,
        requested_date: date,
        time_slot: slot || null,
        notes: notes.trim() || null,
        lines: [
          ...(() => {
            // spread the empties over the refill lines
            let left = eq;
            return lines.map((l) => {
              if (!isWater(l.product)) return { product_id: l.key, qty: l.qty };
              const e = l.product.kind === "WATER_RETURNABLE" ? Math.min(left, l.qty) : 0;
              left -= e;
              return { product_id: l.key, qty: l.qty, expected_empties: e };
            });
          })(),
        ],
        plan,
        payment: plan === "PAID" && paid > 0 ? { method, amount: paid, reference: reference || null } : null,
        no_delivery_charge: !!fee.waived,
        pickup_first: emptiesWay === "PICKUP_FIRST" || emptiesWay === "GIVEN_NOW",
        empties_now: emptiesWay === "GIVEN_NOW" ? eq : null,
        address_id: addr?.address_id || null,
      };
      onDone(await api.placeCounterDelivery(branchId, body, key.current), { total, paid });
    } catch (err) {
      setError(err.code === "NETWORK" ? "Can't reach the server. Press Place order again; it won't be placed twice." : err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal title={`Home delivery for ${customer.full_name}`} onClose={busy ? null : onClose} wide>
      <form className="pay" onSubmit={place}>
        <div className="deliver-to">
          <strong>Deliver to</strong>
          <span className="muted">{customer.phone}{customer.alt_phone ? ` / ${customer.alt_phone}` : ""} · {balanceLabel(customer.account_balance).text}</span>
          <AddressPicker customerId={customer.customer_id} value={addr} onChange={setAddr} />
        </div>

        <div className="form-grid">
          <div className="field">
            <span>When</span>
            <div className="chips">
              <button type="button" className={`chip ${date === today() ? "is-on" : ""}`} onClick={() => setDate(today())}>Today</button>
              <button type="button" className={`chip ${date === tomorrow() ? "is-on" : ""}`} onClick={() => setDate(tomorrow())}>Tomorrow</button>
              <input type="date" value={date} min={today()} onChange={(e) => setDate(e.target.value)} aria-label="Delivery date" />
            </div>
          </div>
          <div className="field">
            <span>Time</span>
            <div className="chips">
              <button type="button" className={`chip ${!slot ? "is-on" : ""}`} onClick={() => setSlot("")}>Any time</button>
              {SLOTS.map((s) => <button key={s} type="button" className={`chip ${slot === s ? "is-on" : ""}`} onClick={() => setSlot(s)}>{s}</button>)}
            </div>
          </div>
          {refills > 0 && (
            <div className="field field--wide">
              <span>Empty bottles for the {refills} refill{refills === 1 ? "" : "s"}</span>
              <div className="empties-ways" role="radiogroup" aria-label="Empty bottles">
                {[["AT_DOOR", "Rider collects at the door", "Takes the empties when he delivers the full bottles."],
                  ["GIVEN_NOW", "Customer gave them now", "Empties received at the counter: refill and send."],
                  ["PICKUP_FIRST", "Collect first, then deliver", "Rider picks up the empties, shop refills, then delivers."],
                  ["NONE", "No empties: new bottles", "Customer has no empty; bottle deposit or price is charged."]].map(([id, label, note]) => (
                  <button key={id} type="button" role="radio" aria-checked={emptiesWay === id}
                          className={`charge-type ${emptiesWay === id ? "is-on" : ""}`} onClick={() => setEmptiesWay(id)}>
                    <strong>{label}</strong><small>{note}</small>
                  </button>
                ))}
              </div>
              {emptiesWay !== "NONE" && (
                <div className="empties-qty">
                  <span>{emptiesWay === "GIVEN_NOW" ? "Empties received now" : "Empties to collect"}</span>
                  <div className="stepper">
                    <button type="button" onClick={() => setEmptiesQty(Math.max(0, eq - 1))} aria-label="One less">−</button>
                    <input type="number" min="0" max={refills} value={eq} onChange={(e) => setEmptiesQty(e.target.value)} aria-label="Empties" />
                    <button type="button" onClick={() => setEmptiesQty(Math.min(refills, eq + 1))} aria-label="One more">+</button>
                  </div>
                  {eq < refills && <small className="muted">{refills - eq} bottle{refills - eq === 1 ? "" : "s"} without an empty: charged as new (deposit or price).</small>}
                </div>
              )}
            </div>
          )}
          <label className="field field--wide"><span>Note for the rider</span>
            <input value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Gate number, floor, call before coming…" maxLength={300} /></label>
        </div>

        <dl className="deliver-sum">
          <div><dt>Water and goods</dt><dd>{rs(total - fee.amount)}</dd></div>
          {fee.rows.map((r) => (
            <div key={r.label} className={fee.waived ? "is-waived" : ""}><dt>{r.label}</dt><dd>{r.amount > 0 ? rs(r.amount) : "Free"}</dd></div>
          ))}
          {!fee.active && <div><dt>Delivery charge</dt><dd>Not set</dd></div>}
          <div className="deliver-sum__total"><dt>Total amount</dt><dd>{rs(total)}</dd></div>
        </dl>
        <p className="muted small">Delivery charges are confirmed by the bottles actually delivered.</p>

        <div className="pay-mode pay-mode--3" role="radiogroup" aria-label="Payment">
          <button type="button" role="radio" aria-checked={plan === "COLLECT"} className={plan === "COLLECT" ? "is-on" : ""} onClick={() => setPlan("COLLECT")}>
            <strong>Pay on delivery</strong><small>The rider collects the money</small>
          </button>
          <button type="button" role="radio" aria-checked={plan === "PAID"} className={plan === "PAID" ? "is-on" : ""} disabled={!canPayNow} onClick={() => setPlan("PAID")}>
            <strong>Paid now</strong><small>{canPayNow ? "Customer pays at the counter" : "Needs permission to receive payments"}</small>
          </button>
          <button type="button" role="radio" aria-checked={plan === "KHATA"} className={plan === "KHATA" ? "is-on" : ""} disabled={!!khataReason} onClick={() => setPlan("KHATA")}>
            <strong>Put on khata</strong>
            <small>{khataReason || (khataType === "MONTHLY" ? "Added to the monthly bill" : `On account · ${rs(room)} credit left`)}</small>
          </button>
        </div>
        {plan === "KHATA" && <p className="muted">The rider collects nothing; the amount goes on {customer.full_name}'s khata when delivered.</p>}

        {payNow && (
          <>
            <div className="pay__methods" role="radiogroup" aria-label="Payment method">
              {METHODS.map(([id, label]) => (
                <button key={id} type="button" role="radio" aria-checked={method === id}
                        className={`chip ${method === id ? "is-on" : ""}`} onClick={() => setMethod(id)}>{label}</button>
              ))}
            </div>
            <div className="form-grid">
              <label className="field"><span>Amount paid now</span>
                <input type="number" min="1" step="any" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
              {method !== "CASH" && <label className="field"><span>Transaction ID</span><input value={reference} onChange={(e) => setReference(e.target.value)} /></label>}
            </div>
            {paid > 0 && paid < total && <p className="muted">The rider collects the remaining {rs(total - paid)}.</p>}
          </>
        )}

        <p className="muted">Stock leaves when the rider delivers. Prices and bottles are confirmed on delivery.</p>
        {error && <p className="alert alert--error" role="alert">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy || (payNow && !(paid > 0))}>
          {busy ? "Placing order…" : payNow ? `Take ${rs(paid)} and place order` : plan === "KHATA" ? "Place order on khata" : "Place delivery order"}
        </button>
      </form>
    </Modal>
  );
}
