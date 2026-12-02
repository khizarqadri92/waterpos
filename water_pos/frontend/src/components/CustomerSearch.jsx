import { useEffect, useState } from "react";
import { api } from "../api.js";
import { balanceLabel } from "../format.js";

// Compact customer picker for dialogs
export default function CustomerSearch({ branchId, onPick, autoFocus }) {
  const [q, setQ] = useState("");
  const [results, setResults] = useState([]);
  const [error, setError] = useState("");

  useEffect(() => {
    if (q.trim().length < 2) { setResults([]); return; }
    const t = setTimeout(() => {
      api.searchCustomers(branchId, q.trim())
        .then((r) => { setResults(r); setError(""); })
        .catch((e) => setError(e.message));
    }, 250);
    return () => clearTimeout(t);
  }, [q, branchId]);

  return (
    <div className="picker">
      <input className="search__input" placeholder="Customer phone or name" value={q} autoFocus={autoFocus}
             onChange={(e) => setQ(e.target.value)} aria-label="Search customer" />
      {results.length > 0 && (
        <ul className="picker__list">
          {results.map((c) => (
            <li key={c.customer_id}>
              <button type="button" onClick={() => onPick(c)}>
                <strong>{c.full_name}</strong>
                <span className="muted">{c.phone}{c.area ? `, ${c.area}` : ""} · {balanceLabel(c.account_balance).text}</span>
              </button>
            </li>
          ))}
        </ul>
      )}
      {q.trim().length >= 2 && !results.length && !error && <p className="muted">No customer found.</p>}
      {error && <p className="alert alert--error">{error}</p>}
    </div>
  );
}
