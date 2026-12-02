import { useEffect, useState } from "react";
import { api } from "../api.js";
import { BrandLogo } from "../components/Brand.jsx";
import { useCompany } from "../company.js";
import { rs } from "../format.js";
import Avatar from "../components/Avatar.jsx";
import DashClock from "../components/DashClock.jsx";

// Per-person, per-computer choice: last branch opened, and whether to open it straight away
const prefsKey = (userId) => `waterpos.branchPrefs.${userId}`;
export function loadBranchPrefs(userId) {
  try { return JSON.parse(localStorage.getItem(prefsKey(userId))) || {}; } catch { return {}; }
}
export function saveBranchPrefs(userId, prefs) {
  try { localStorage.setItem(prefsKey(userId), JSON.stringify({ ...loadBranchPrefs(userId), ...prefs })); } catch { /* blocked */ }
}

function greeting() {
  const h = new Date().getHours();
  return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening";
}

export default function BranchPicker({ user, onPick, onLogout }) {
  const company = useCompany();
  const prefs = loadBranchPrefs(user.user_id);
  const [auto, setAuto] = useState(!!prefs.auto);
  const [rows, setRows] = useState(user.branches);             // names right away, figures when they arrive
  useEffect(() => { api.myBranches().then(setRows).catch(() => {}); }, []);

  // last used first, the rest by name
  const list = [...rows].sort((a, b) => (b.branch_id === prefs.last) - (a.branch_id === prefs.last) || a.name.localeCompare(b.name));

  function open(b) {
    saveBranchPrefs(user.user_id, { last: b.branch_id, auto });
    onPick(user.branches.find((x) => x.branch_id === b.branch_id) || b);
  }

  return (
    <main className="term">
      <header className="term__top">
        <div className="term__brand">
          <BrandLogo size={44} className="term__logo" />
          <strong>{company.name || "Water POS"}</strong>
        </div>
        <DashClock className="dash-clock--term" />
        <div className="term__who">
          <span className="term__me"><Avatar name={user.full_name} photoKey={user.photo_key} size={36} className="term__avatar term__avatar--sm" />{user.full_name}</span>
          <button type="button" className="term__ghost" onClick={onLogout}>Sign out</button>
        </div>
      </header>

      <section className="term__main">
        <div className="term__heading">
          <h1>{greeting()}, {user.full_name}</h1>
          <p>Which branch do you want to open?</p>
        </div>

        <div className="branch-cards">
          {list.map((b) => {
            const last = b.branch_id === prefs.last;
            const figures = b.sales_today != null || b.deliveries_open != null;
            return (
              <button key={b.branch_id} type="button" className={`branch-card ${last ? "is-last" : ""}`} onClick={() => open(b)}>
                <span className="branch-card__top">
                  <span className="branch-card__code">{b.code}</span>
                  {last && <span className="branch-card__tag">Last used</span>}
                </span>
                <span className="branch-card__name">
                  <strong>{b.name}</strong>
                  {b.address && <span>{b.address}</span>}
                </span>
                {figures && (
                  <span className="branch-card__figs">
                    {b.sales_today != null && <span><small>Sales today</small><strong>{rs(b.sales_today)}</strong></span>}
                    {b.deliveries_open != null && <span><small>Deliveries open</small><strong>{b.deliveries_open}</strong></span>}
                  </span>
                )}
                <span className="branch-card__go">Open {b.name}</span>
              </button>
            );
          })}
        </div>

        <label className="term__check">
          <input type="checkbox" checked={auto} onChange={(e) => { setAuto(e.target.checked); saveBranchPrefs(user.user_id, { auto: e.target.checked }); }} />
          Open the last used branch automatically next time
        </label>
      </section>

      <footer className="term__foot">
        <span>You can switch branch any time from the menu.</span>
        {company.phone && <span>Help: {company.phone}</span>}
      </footer>
    </main>
  );
}
