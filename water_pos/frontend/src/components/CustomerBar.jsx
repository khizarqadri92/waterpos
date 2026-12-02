import { useEffect, useRef, useState } from "react";
import { api } from "../api.js";
import { balanceLabel, rs } from "../format.js";
import Icon from "./Icon.jsx";

const todayText = () =>
  new Date().toLocaleDateString("en-PK", { weekday: "long", day: "numeric", month: "long" });
const initials = (name) => name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join("").toUpperCase();

// Counter header (title + customer search) and the selected-customer card
export default function CustomerBar({ branchId, visible = true, customer, onSelect, onClear, onNew,
                                      onReceivePayment, onReturnBottles, onSchedule, onCloseDay }) {
  // a handler is only passed when the user has permission for it
  const [q, setQ] = useState("");
  const [results, setResults] = useState([]);
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);
  const [error, setError] = useState("");
  const inputRef = useRef(null);

  // "/" jumps to the search box from anywhere on the counter
  useEffect(() => {
    const onKey = (e) => {
      if (visible && e.key === "/" && !["INPUT", "TEXTAREA", "SELECT"].includes(document.activeElement?.tagName)) {
        e.preventDefault();
        inputRef.current?.focus();
      }
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [visible]);

  useEffect(() => {
    if (q.trim().length < 2) { setResults([]); return; }
    const t = setTimeout(async () => {
      try {
        setError("");
        setResults(await api.searchCustomers(branchId, q.trim()));
        setActive(0);
        setOpen(true);
      } catch (err) {
        setError(err.message);
      }
    }, 250);
    return () => clearTimeout(t);
  }, [q, branchId]);

  function pick(c) {
    onSelect(c.customer_id);
    setQ("");
    setResults([]);
    setOpen(false);
    inputRef.current?.blur();
  }

  function onKeyDown(e) {
    if (!open || !results.length) return;
    if (e.key === "ArrowDown") { e.preventDefault(); setActive((a) => Math.min(a + 1, results.length - 1)); }
    if (e.key === "ArrowUp")   { e.preventDefault(); setActive((a) => Math.max(a - 1, 0)); }
    if (e.key === "Enter")     { e.preventDefault(); pick(results[active]); }
    if (e.key === "Escape")    setOpen(false);
  }

  const bal = customer ? balanceLabel(customer.account_balance) : null;

  return (
    <>
      <header className="page-header">
        <div className="page-header__title">
          <h1>Counter</h1>
          <p>{todayText()}</p>
        </div>
        <div className="page-header__tools">
          <div className="search">
            <label className="search__box">
              <Icon name="search" size={16} />
              <input
                ref={inputRef}
                className="search__input"
                placeholder="Search customer by phone or name"
                value={q}
                onChange={(e) => setQ(e.target.value)}
                onKeyDown={onKeyDown}
                onFocus={() => results.length && setOpen(true)}
                onBlur={() => setTimeout(() => setOpen(false), 150)}
                aria-label="Search customer"
                aria-expanded={open}
                aria-controls="customer-results"
              />
              <kbd>/</kbd>
            </label>
            {open && (
              <ul className="search__results" id="customer-results" role="listbox">
                {results.length === 0 && <li className="search__empty">No customer found. Add them as a new customer.</li>}
                {results.map((c, i) => (
                  <li key={c.customer_id} role="option" aria-selected={i === active}
                      className={i === active ? "is-active" : ""}
                      onMouseDown={() => pick(c)} onMouseEnter={() => setActive(i)}>
                    <span className="avatar avatar--sm">{initials(c.full_name)}</span>
                    <span className="search__who">
                      <strong>{c.full_name}</strong>
                      <span>{c.phone}{c.area ? ` · ${c.area}` : ""}</span>
                    </span>
                    <span className="search__meta">
                      {c.billing_mode === "MONTHLY" ? "Monthly · " : ""}{balanceLabel(c.account_balance).text}
                      <span>{c.bottles_held} bottles held</span>
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </div>
          {onNew && <button className="btn btn--ghost" onClick={onNew}><Icon name="plus" size={16} />New customer</button>}
          {onCloseDay && <button className="btn btn--ghost" onClick={onCloseDay} title="Count the cash and close today"><Icon name="lock" size={16} />Close the day</button>}
        </div>
      </header>
      {error && <p className="alert alert--error">{error}</p>}

      {customer ? (
        <section className="customer-card" aria-label="Selected customer">
          <div className="customer-card__who">
            <span className="avatar avatar--accent">{initials(customer.full_name)}</span>
            <span>
              <strong>{customer.full_name}</strong>
              <span className="muted">
                {customer.phone}{customer.address_line ? ` · ${customer.address_line}` : ""}{customer.area ? `, ${customer.area}` : ""}
              </span>
            </span>
          </div>
          <dl className="customer-card__stats">
            <div><dt>Account</dt><dd className={`tone-${bal.tone}`}>{bal.text}</dd></div>
            <div><dt>Khata</dt><dd>{customer.billing_mode === "MONTHLY" ? "Monthly bill, no limit"
              : customer.billing_mode === "CREDIT" ? `Up to ${rs(customer.credit_limit)}` : "None, pays each time"}</dd></div>
            <div><dt>Our bottles held</dt><dd>{customer.bottles_held}</dd></div>
            <div><dt>Deposit held</dt><dd>{rs(customer.deposit_held)}</dd></div>
            {Number(customer.bottles_owned) > 0 && <div><dt>Own bottles</dt><dd>{customer.bottles_owned}</dd></div>}
            {customer.billing_mode === "CREDIT" && <div><dt>Credit left</dt><dd>{rs(customer.credit_available)}</dd></div>}
          </dl>
          <div className="customer-card__actions">
            {onReceivePayment && <button className="btn btn--ghost btn--sm" onClick={onReceivePayment}>Receive payment</button>}
            {onReturnBottles && Number(customer.bottles_held) > 0 && (
              <button className="btn btn--ghost btn--sm" onClick={onReturnBottles}>Return bottles</button>
            )}
            {onSchedule && <button className="btn btn--ghost btn--sm" onClick={onSchedule}>Regular deliveries</button>}
            <button className="btn btn--text btn--sm" onClick={onClear}>Clear</button>
          </div>
        </section>
      ) : (
        <section className="customer-card customer-card--walkin" aria-label="Customer">
          <span className="avatar"><Icon name="user" size={18} /></span>
          <span>
            <strong>Walk-in sale</strong>
            <span className="muted">Search a customer to sell on account, take a deposit or give bottles on loan.</span>
          </span>
        </section>
      )}
    </>
  );
}
