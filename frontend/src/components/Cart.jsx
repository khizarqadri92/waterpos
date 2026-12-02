import { cartTotals, isWater, lineMath } from "../cart.js";
import { rs } from "../format.js";
import BottleIcon from "./BottleIcon.jsx";

export function Stepper({ value, onChange, min = 0, max = 999, label }) {
  return (
    <div className="stepper" role="group" aria-label={label}>
      <button type="button" onClick={() => onChange(Math.max(min, value - 1))} disabled={value <= min}
              aria-label={`Decrease ${label}`}>−</button>
      <input type="number" inputMode="numeric" value={value} min={min} max={max} aria-label={label}
             onChange={(e) => {
               const n = parseInt(e.target.value, 10);
               onChange(Number.isNaN(n) ? min : Math.min(max, Math.max(min, n)));
             }} />
      <button type="button" onClick={() => onChange(Math.min(max, value + 1))} disabled={value >= max}
              aria-label={`Increase ${label}`}>+</button>
    </div>
  );
}

export function BottleExchange({ line, hasCustomer, onChange }) {
  const m = lineMath(line);
  const p = line.product;
  const modes = [
    { id: "DEPOSIT", label: "Deposit", hint: `${rs(p.deposit_per_bottle)} each`, needsCustomer: true },
    { id: "LOAN", label: "Loan", hint: "no charge", needsCustomer: true },
    { id: "SOLD", label: "Sell", hint: `${rs(p.bottle_price)} each`, needsCustomer: false },
  ];

  return (
    <div className="exchange">
      <div className="exchange__grid">
        <div className="exchange__cell">
          <span className="exchange__label">Full out</span>
          <Stepper label="full bottles out" value={line.qty} min={1} onChange={(qty) => onChange({ qty })} />
        </div>
        <div className="exchange__cell">
          <span className="exchange__label">Empty in</span>
          <Stepper label="empty bottles returned" value={line.empties} onChange={(empties) => onChange({ empties })} />
        </div>
      </div>

      {m.issued > 0 && (
        <div className="exchange__shortfall">
          <p>{m.issued} bottle{m.issued > 1 ? "s go" : " goes"} out without an empty</p>
          <div className="segmented" role="radiogroup" aria-label="How to handle bottles going out">
            {modes.map((mode) => {
              const disabled = mode.needsCustomer && !hasCustomer;
              return (
                <button key={mode.id} type="button" role="radio" aria-checked={line.mode === mode.id}
                        className={line.mode === mode.id ? "is-on" : ""} disabled={disabled}
                        title={disabled ? "Select a customer first" : undefined}
                        onClick={() => onChange({ mode: mode.id })}>
                  <strong>{mode.label}</strong>
                  <small>{mode.hint}</small>
                </button>
              );
            })}
          </div>
        </div>
      )}

      {m.extraBack > 0 && (
        <p className={`exchange__note ${hasCustomer ? "" : "is-warn"}`}>
          {hasCustomer
            ? `Taking back ${m.extraBack} extra bottle${m.extraBack > 1 ? "s" : ""} from the customer`
            : "Select the customer to take back extra bottles"}
        </p>
      )}
    </div>
  );
}

export default function Cart({ lines, hasCustomer, discount, onDiscount, onChange, onRemove, onClear,
                               onCharge, onKhata = null, problems, canCharge, delivery, onWaive }) {
  const t = cartTotals(lines, delivery ? 0 : discount);
  const fee = delivery?.amount || 0;
  const total = t.total + fee;

  if (!lines.length) {
    return (
      <aside className="cart cart--empty" aria-label="Current sale">
        <span className="cart__empty-icon"><BottleIcon size={30} full={false} /></span>
        <strong>No items yet</strong>
        <p className="muted">Click a product to start the sale.</p>
      </aside>
    );
  }

  return (
    <aside className="cart" aria-label="Current sale">
      <header className="cart__head">
        <h2>Current sale</h2>
        <button className="btn btn--text btn--sm" onClick={onClear}>Clear</button>
      </header>

      <ul className="cart__lines">
        {lines.map((l) => {
          const m = lineMath(l);
          return (
            <li key={l.key} className="line">
              <div className="line__top">
                <div className="line__name">
                  <strong>{l.product.name}</strong>
                  <span className="muted">{l.qty} × {rs(l.product.unit_price)}</span>
                </div>
                <div className="line__right">
                  <strong className="line__amount">{rs(m.total)}</strong>
                  <button className="icon-btn" onClick={() => onRemove(l.key)} aria-label={`Remove ${l.product.name}`}>×</button>
                </div>
              </div>

              {isWater(l.product) ? (
                delivery && l.product.kind === "WATER_RETURNABLE" ? (
                  <div className="exchange">
                    <div className="exchange__cell">
                      <span className="exchange__label">Full bottles</span>
                      <Stepper label="full bottles" value={l.qty} min={1} onChange={(qty) => onChange(l.key, { qty })} />
                    </div>
                    <p className="exchange__note">Empties: choose how they come back when placing the order.</p>
                  </div>
                ) : <BottleExchange line={l} hasCustomer={hasCustomer} onChange={(patch) => onChange(l.key, patch)} />
              ) : (
                <Stepper label={`${l.product.name} quantity`} value={l.qty} min={1}
                         onChange={(qty) => onChange(l.key, { qty })} />
              )}
            </li>
          );
        })}
      </ul>

      <div className="cart__foot">
        <dl className="totals">
          <div><dt>Water and goods</dt><dd>{rs(t.goods)}</dd></div>
          {t.deposit > 0 && <div><dt>Bottle deposit</dt><dd>{rs(t.deposit)}</dd></div>}
          {onDiscount && <div className="totals__discount">
            <dt><label htmlFor="discount">Discount</label></dt>
            <dd>
              <input id="discount" type="number" min="0" inputMode="decimal" value={discount || ""}
                     placeholder="0" onChange={(e) => onDiscount(e.target.value)} />
            </dd>
          </div>}
          {delivery && delivery.rows.map((r) => (
            <div key={r.label} className={`totals__fee ${delivery.waived ? "is-waived" : ""}`}>
              <dt>{r.label}</dt><dd>{r.amount > 0 ? rs(r.amount) : "Free"}</dd>
            </div>
          ))}
          {delivery && !delivery.active && <div className="totals__fee"><dt>Delivery charge</dt><dd>Not set</dd></div>}
          {delivery && delivery.rows.some((r) => r.amount > 0) && delivery.canWaive && (
            <div className="totals__fee"><dt><label className="totals__waive">
              <input type="checkbox" checked={delivery.waived} onChange={(e) => onWaive(e.target.checked)} /> No delivery charge this time</label></dt><dd></dd></div>
          )}
          <div className="totals__grand"><dt>{delivery ? "Total amount" : "Total"}</dt><dd>{rs(total)}</dd></div>
        </dl>

        {t.out > 0 && (
          <p className="cart__bottles">
            <BottleIcon size={16} /> {t.out} full out <span aria-hidden="true">·</span> <BottleIcon size={16} full={false} /> {t.back} empty in
          </p>
        )}

        {problems.length > 0 && (
          <ul className="alert alert--warn alert--list">{problems.map((p) => <li key={p}>{p}</li>)}</ul>
        )}

        <div className={onKhata ? "cart__pay cart__pay--two" : "cart__pay"}>
          {onKhata && (
            <button className="btn btn--ghost btn--khata" onClick={onKhata} disabled={!canCharge}
                    title="The customer takes the goods now and pays later (F8)">
              Put on khata <span className="btn__hint">· F8</span>
            </button>
          )}
          <button className="btn btn--primary btn--charge" onClick={onCharge} disabled={!canCharge}>
            {delivery ? `Place delivery order ${rs(total)}` : `Charge ${rs(total)}`} <span className="btn__hint">· F9</span>
          </button>
        </div>
      </div>
    </aside>
  );
}
