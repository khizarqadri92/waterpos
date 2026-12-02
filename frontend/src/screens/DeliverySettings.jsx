import { useEffect, useState } from "react";
import { api } from "../api.js";
import { deliveryFee } from "../deliveryFee.js";
import { rs } from "../format.js";

// Settings > Delivery charges. Self pick-up pays the regular price; home delivery adds these.
export default function DeliverySettings({ branch, canEdit }) {
  const [f, setF] = useState(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  const [try_, setTry] = useState(3);
  const [tryNew, setTryNew] = useState(0);

  useEffect(() => {
    api.deliveryCharge(branch.branch_id).then((d) => setF({
      active: d.active,
      type: d.fixed.active && d.per_bottle.active ? "BOTH" : d.per_bottle.active ? "BOTTLE" : "ROUND",
      fixed: d.fixed.active ? String(Number(d.fixed.base_price)) : "",
      per_bottle: d.per_bottle.active ? String(Number(d.per_bottle.base_price)) : "",
      free: !!d.free_from, free_from: d.free_from ? String(d.free_from) : "10",
      new_bottle: d.new_bottle || "CHARGE",
    })).catch((e) => setError(e.message));
  }, [branch.branch_id]);

  if (!f) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;
  const set = (k) => (e) => { setMsg(""); setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value }); };

  // only the amounts that belong to the chosen type count
  const fixedAmt = f.type === "BOTTLE" ? 0 : Number(f.fixed) || 0;
  const perAmt = f.type === "ROUND" ? 0 : Number(f.per_bottle) || 0;
  // same rule as the counter and the server
  const preview = deliveryFee({
    active: f.active,
    fixed: { active: fixedAmt > 0, price: fixedAmt },
    per_bottle: { active: perAmt > 0, price: perAmt },
    free_from: f.free ? Number(f.free_from) || null : null,
    new_bottle: f.new_bottle,
  }, [{ kind: "WATER_RETURNABLE", qty: Number(try_) || 0 }, { kind: "WATER_NEW_BOTTLE", qty: Number(tryNew) || 0 }]);

  async function save(e) {
    e.preventDefault();
    setBusy(true); setMsg(""); setError("");
    try {
      await api.setDeliveryCharges({
        active: f.active, fixed: fixedAmt, per_bottle: perAmt,
        free_from: f.active && f.free ? Number(f.free_from) || null : null,
        new_bottle: f.new_bottle,
      });
      setMsg("Saved. The counter and riders use these charges straight away.");
    } catch (err) { setError(err.message); } finally { setBusy(false); }
  }

  return (
    <section className="settings-section">
      <form className="panel delivery-settings" onSubmit={save}>
        <div>
          <h2>Home delivery charges</h2>
          <p className="muted">Self pick-up pays the regular price. For home delivery these charges are added to the bill
            when the bottles are delivered, counted from what the rider really delivered. They apply to counter orders,
            orders from the Deliveries screen and regular deliveries.</p>
        </div>
        <fieldset className="form-grid" disabled={!canEdit} style={{ border: 0, padding: 0, margin: 0 }}>
          <label className="check-field field--wide">
            <input type="checkbox" checked={f.active} onChange={set("active")} />
            <span><strong>Charge for home delivery</strong></span>
          </label>
          <div className="field field--wide">
            <span>How is it charged?</span>
            <div className="charge-types" role="radiogroup" aria-label="Charge type">
              {[["BOTTLE", "For each bottle", "Every bottle delivered is charged. 3 bottles = 3 × the charge."],
                ["ROUND", "For each round", "One charge per delivery trip, however many bottles."],
                ["BOTH", "Round + each bottle", "A charge per trip plus a charge per bottle."]].map(([id, label, note]) => (
                <button key={id} type="button" role="radio" aria-checked={f.type === id} disabled={!f.active}
                        className={`charge-type ${f.type === id ? "is-on" : ""}`} onClick={() => { setMsg(""); setF({ ...f, type: id }); }}>
                  <strong>{label}</strong><small>{note}</small>
                </button>
              ))}
            </div>
          </div>
          {f.type !== "BOTTLE" && (
            <label className="field"><span>Charge per round (Rs)</span>
              <input type="number" min="0" step="any" value={f.fixed} onChange={set("fixed")} disabled={!f.active} placeholder="0" />
              <small className="muted field__hint">Once per delivery, any number of bottles.</small></label>
          )}
          {f.type !== "ROUND" && (
            <label className="field"><span>Charge per bottle (Rs)</span>
              <input type="number" min="0" step="any" value={f.per_bottle} onChange={set("per_bottle")} disabled={!f.active} placeholder="0" />
              <small className="muted field__hint">For every bottle of water delivered.</small></label>
          )}
          <div className="field field--wide">
            <span>When the customer buys a bottle (new bottle + water, an empty bottle, or a refill without an empty back)</span>
            <div className="charge-types" role="radiogroup" aria-label="Bought bottles">
              {[["CHARGE", "Charge as usual", "Delivery charges apply like any order."],
                ["FREE_ORDER", "Free delivery", "No delivery charge at all when a bottle is bought."],
                ["FREE_BOTTLES", "Don't charge bought bottles", "Bought bottles are not charged per bottle; the round charge still applies."]].map(([id, label, note]) => (
                <button key={id} type="button" role="radio" aria-checked={f.new_bottle === id} disabled={!f.active}
                        className={`charge-type ${f.new_bottle === id ? "is-on" : ""}`} onClick={() => { setMsg(""); setF({ ...f, new_bottle: id }); }}>
                  <strong>{label}</strong><small>{note}</small>
                </button>
              ))}
            </div>
          </div>
          <label className="check-field field--wide">
            <input type="checkbox" checked={f.free} onChange={set("free")} disabled={!f.active} />
            <span>Free delivery from
              <input type="number" min="1" value={f.free_from} onChange={set("free_from")} disabled={!f.active || !f.free}
                     className="inline-num" aria-label="Free delivery from this many bottles" /> bottles</span>
          </label>
        </fieldset>

        {f.active && (
          <div className="fee-preview">
            <span>Try it: an order of
              <input type="number" min="0" value={try_} onChange={(e) => setTry(e.target.value)} className="inline-num" aria-label="Refills" /> refills and
              <input type="number" min="0" value={tryNew} onChange={(e) => setTryNew(e.target.value)} className="inline-num" aria-label="New bottles bought" /> new bottles bought</span>
            <dl>
              {preview.rows.map((r) => <div key={r.label}><dt>{r.label}</dt><dd>{r.amount > 0 ? rs(r.amount) : "Free"}</dd></div>)}
              <div className="fee-preview__total"><dt>Delivery charges</dt><dd>{rs(preview.amount)}</dd></div>
            </dl>
          </div>
        )}

        <p className="muted">Different charges for some customers (for example free delivery for offices)? Give
          "Delivery charge" and "Delivery charge per bottle" a price of 0 in their price list under Prices. The counter can
          also skip the charge for one order ("No delivery charge this time").</p>
        {msg && <p className="alert alert--ok">{msg}</p>}
        {error && <p className="alert alert--error">{error}</p>}
        {canEdit && <div><button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save delivery charges"}</button></div>}
      </form>
    </section>
  );
}
