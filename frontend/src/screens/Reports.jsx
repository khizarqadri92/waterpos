import { t as tr } from "../i18n/index.js";
import { useEffect, useMemo, useState } from "react";
import { api } from "../api.js";
import { can, dateTime, num, rs, today } from "../format.js";
import DayClosing from "../components/DayClosing.jsx";
import Icon from "../components/Icon.jsx";
import { ALL_REPORTS, ENUMS, GROUPS } from "../reports/reportDefs.js";

const SHOW_ROWS = 500;   // on screen; print and export always include everything

// ---------- dates ----------
const iso = (d) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10);
function presets() {
  const t = new Date();
  const y = new Date(t); y.setDate(t.getDate() - 1);
  const w = new Date(t); w.setDate(t.getDate() - 6);
  const m1 = new Date(t.getFullYear(), t.getMonth(), 1);
  const lm1 = new Date(t.getFullYear(), t.getMonth() - 1, 1);
  const lm2 = new Date(t.getFullYear(), t.getMonth(), 0);
  return [
    ["today", "Today", iso(t), iso(t)],
    ["yesterday", "Yesterday", iso(y), iso(y)],
    ["7days", "Last 7 days", iso(w), iso(t)],
    ["month", "This month", iso(m1), iso(t)],
    ["lastmonth", "Last month", iso(lm1), iso(lm2)],
  ];
}
const prettyDate = (d) => new Date(d + "T00:00:00").toLocaleDateString("en-PK", { day: "numeric", month: "short", year: "numeric" });

// ---------- formatting ----------
function cell(value, type = "text") {
  if (value === null || value === undefined || value === "") return "";
  if (type === "money") return rs(value);
  if (type === "signedMoney") return `${Number(value) > 0 ? "+" : ""}${rs(value)}`;
  if (type === "int") return num(value);
  if (type === "signedInt") return `${Number(value) > 0 ? "+" : ""}${num(value)}`;
  if (type === "pct") return `${Number(value).toFixed(1)}%`;
  if (type === "date") return prettyDate(value);
  if (type === "datetime") return dateTime(value);
  if (type === "bool") return value ? "Low" : "";
  if (type.startsWith("enum:")) return ENUMS[type.slice(5)]?.[value] ?? value;
  return String(value);
}
const isNumeric = (t) => ["money", "signedMoney", "int", "signedInt", "pct"].includes(t);
const tone = (v, t) => (t?.startsWith("signed") && Number(v) < 0 ? "neg" : t?.startsWith("signed") && Number(v) > 0 ? "pos" : "");

function toCsv(def, rows, totals) {
  const esc = (v) => { const s = v == null ? "" : String(v); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s; };
  const raw = (v, t) => (isNumeric(t) || !t || t === "text" ? v : cell(v, t));
  const lines = [def.columns.map((c) => esc(tr(c.label || c.key))).join(",")];
  rows.forEach((r) => lines.push(def.columns.map((c) => { const v = raw(r[c.key], c.type); return esc(typeof v === "string" && c.type?.startsWith("enum:") ? tr(v) : v); }).join(",")));
  if (totals) lines.push(def.columns.map((c, i) => esc(i === 0 ? tr("Total") : c.total ? totals[c.key] : "")).join(","));
  return "\uFEFF" + lines.join("\r\n");   // BOM so Excel reads Urdu / Rs correctly
}

// ---------- viewer ----------
function ReportView({ def, branch, user }) {
  const list = presets();
  const [preset, setPreset] = useState(def.date === "single" ? "today" : "month");
  const [from, setFrom] = useState(def.date === "single" ? today() : list[3][2]);
  const [to, setTo] = useState(today());
  const [filters, setFilters] = useState({});
  const [lookups, setLookups] = useState(null);
  const [rows, setRows] = useState(null);
  const [sort, setSort] = useState(null);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(false);
  const [version, setVersion] = useState(0);

  useEffect(() => {
    if (def.filters?.some((f) => ["users", "products", "expense_categories"].includes(f.options)) && !lookups) {
      api.runReport(branch.branch_id, "lookups").then(setLookups).catch(() => setLookups({}));
    }
  }, [def, branch.branch_id, lookups]);

  useEffect(() => {
    if (def.special) return;
    setLoading(true);
    const q = { ...filters };
    if (def.date !== "none") { q.date_from = from; q.date_to = def.date === "single" ? from : to; }
    api.runReport(branch.branch_id, def.code, q)
      .then((r) => { setRows(r); setError(""); })
      .catch((e) => { setRows([]); setError(e.message); })
      .finally(() => setLoading(false));
  }, [def, branch.branch_id, from, to, filters, version]);

  const choose = (key) => {
    const p = list.find((x) => x[0] === key);
    setPreset(key);
    if (p) { setFrom(p[2]); setTo(p[3]); }
  };

  const totals = useMemo(() => {
    if (!rows || !def.columns?.some((c) => c.total)) return null;
    const t = {};
    def.columns.forEach((c) => { if (c.total) t[c.key] = rows.reduce((a, r) => a + (Number(r[c.key]) || 0), 0); });
    return t;
  }, [rows, def]);

  const sorted = useMemo(() => {
    if (!rows || !sort) return rows;
    const { key, dir } = sort;
    return [...rows].sort((a, b) => {
      const x = a[key], y = b[key];
      if (x == null) return 1; if (y == null) return -1;
      const n = Number(x) - Number(y);
      return (Number.isNaN(n) ? String(x).localeCompare(String(y)) : n) * dir;
    });
  }, [rows, sort]);

  const options = (f) => {
    if (ENUMS[f.options]) return Object.entries(ENUMS[f.options]).map(([id, name]) => ({ id, name }));
    return lookups?.[f.options] || [];
  };
  const period = def.date === "none" ? `As of ${dateTime(new Date().toISOString())}`
    : def.date === "single" || from === to ? prettyDate(from) : `${prettyDate(from)} to ${prettyDate(to)}`;

  function exportCsv() {
    const blob = new Blob([toCsv(def, sorted, totals)], { type: "text/csv;charset=utf-8" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `${def.code}_${def.date === "none" ? today() : `${from}_${to}`}.csv`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  return (
    <section className="report-view">
      <header className="report-view__head no-print">
        <div>
          <h2>{def.title}</h2>
          <p className="muted">{def.description}</p>
        </div>
        {!def.special && (
          <div className="report-view__actions">
            <button className="btn btn--ghost btn--sm" onClick={() => setVersion((v) => v + 1)}><Icon name="refresh" size={15} />Refresh</button>
            <button className="btn btn--ghost btn--sm" onClick={exportCsv} disabled={!rows?.length}>Export to Excel</button>
            <button className="btn btn--ghost btn--sm" onClick={() => window.print()} disabled={!rows?.length}>Print</button>
          </div>
        )}
      </header>

      <div className="report-filters no-print">
        {def.date === "range" && (
          <>
            <div className="chips" role="radiogroup" aria-label="Period">
              {list.map(([k, label]) => (
                <button key={k} role="radio" aria-checked={preset === k} className={`chip ${preset === k ? "is-on" : ""}`} onClick={() => choose(k)}>{label}</button>
              ))}
            </div>
            <label className="field field--inline"><span>From</span>
              <input type="date" value={from} max={today()} onChange={(e) => { setPreset("custom"); setFrom(e.target.value); if (e.target.value > to) setTo(e.target.value); }} /></label>
            <label className="field field--inline"><span>To</span>
              <input type="date" value={to} min={from} max={today()} onChange={(e) => { setPreset("custom"); setTo(e.target.value); }} /></label>
          </>
        )}
        {def.date === "single" && (
          <label className="field field--inline"><span>Day</span>
            <input type="date" value={from} max={today()} onChange={(e) => setFrom(e.target.value)} /></label>
        )}
        {def.filters?.map((f) => (
          <label key={f.key} className="field field--inline"><span>{f.label}</span>
            <select value={filters[f.key] ?? ""} onChange={(e) => setFilters({ ...filters, [f.key]: e.target.value || undefined })}>
              <option value="">All</option>
              {options(f).map((o) => <option key={o.id} value={o.id}>{o.name}</option>)}
            </select>
          </label>
        ))}
      </div>

      {def.special && def.code === "cash_drawer" && <CashDrawer branch={branch} user={user} day={from} />}

      {!def.special && (
        <div id="print-area" className="report-print">
          <div className="report-print__head">
            <strong>{branch.name}</strong> · {def.title}
            <span>{period}{Object.keys(filters).filter((k) => filters[k]).length ? " · filtered" : ""}</span>
          </div>

          {error && <p className="alert alert--error">{error}</p>}
          {totals && def.columns.some((c) => c.summary) && (
            <dl className="figures report-figures">
              <div><dt>Rows</dt><dd>{num(rows.length)}</dd></div>
              {def.columns.filter((c) => c.summary).map((c) => (
                <div key={c.key}><dt>{c.label}</dt><dd className={tone(totals[c.key], c.type)}>{cell(totals[c.key], c.type) || "0"}</dd></div>
              ))}
            </dl>
          )}

          <div className="table-wrap">
            <table className="table table--compact report-table">
              <thead>
                <tr>
                  {def.columns.map((c) => (
                    <th key={c.key} className={isNumeric(c.type) ? "num" : ""}>
                      <button className="th-sort" onClick={() => setSort((s) => ({ key: c.key, dir: s?.key === c.key ? -s.dir : (isNumeric(c.type) ? -1 : 1) }))}>
                        {c.label}{sort?.key === c.key ? (sort.dir > 0 ? " ▲" : " ▼") : ""}
                      </button>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {loading && !rows && <tr><td colSpan={def.columns.length} className="table__empty">Loading…</td></tr>}
                {sorted?.slice(0, SHOW_ROWS).map((r, i) => (
                  <tr key={i} className={r.low ? "is-low" : ""}>
                    {def.columns.map((c) => (
                      <td key={c.key} className={`${isNumeric(c.type) ? "num" : ""} ${c.wrap ? "wrap" : ""} ${tone(r[c.key], c.type)}`}>
                        {c.type === "bool" ? (r[c.key] ? <span className="badge badge--warn">Low</span> : "") : cell(r[c.key], c.type)}
                      </td>
                    ))}
                  </tr>
                ))}
                {sorted && !sorted.length && !loading && (
                  <tr><td colSpan={def.columns.length} className="table__empty">Nothing to show for this period.</td></tr>
                )}
                {totals && sorted?.length > 0 && (
                  <tr className="table__total">
                    {def.columns.map((c, i) => (
                      <td key={c.key} className={`${isNumeric(c.type) ? "num" : ""} ${tone(totals[c.key], c.type)}`}>
                        {i === 0 ? "Total" : c.total ? cell(totals[c.key], c.type) || "0" : ""}
                      </td>
                    ))}
                  </tr>
                )}
              </tbody>
            </table>
          </div>
          {rows?.length > SHOW_ROWS && (
            <p className="muted no-print">Showing the first {SHOW_ROWS} of {num(rows.length)} rows. Export or print to get all of them.</p>
          )}
          <p className="report-print__foot">Printed {dateTime(new Date().toISOString())}</p>
        </div>
      )}
    </section>
  );
}

function CashDrawer({ branch, user, day }) {
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const [version, setVersion] = useState(0);
  useEffect(() => {
    api.daySummary(branch.branch_id, day).then((d) => { setData(d); setError(""); }).catch((e) => setError(e.message));
  }, [branch.branch_id, day, version]);
  if (error) return <p className="alert alert--error">{error}</p>;
  if (!data) return <p className="muted">Loading…</p>;
  return <DayClosing day={data} user={user} branchId={branch.branch_id} onClosed={() => setVersion((v) => v + 1)} />;
}

// ---------- catalogue ----------
export default function Reports({ user, branch }) {
  const allowed = useMemo(() => ALL_REPORTS.filter((r) => can(user, ...r.perms)), [user]);
  const [code, setCode] = useState(allowed.find((r) => r.code === "daily_sales")?.code || allowed[0]?.code);
  const [q, setQ] = useState("");
  const def = allowed.find((r) => r.code === code) || allowed[0];
  const match = (r) => !q.trim() || `${r.title} ${r.description} ${r.group}`.toLowerCase().includes(q.trim().toLowerCase());

  if (!allowed.length) {
    return <main className="page"><div className="panel"><h1>Reports</h1><p className="muted">You do not have access to any report.</p></div></main>;
  }

  return (
    <main className="page page--wide reports-page">
      <header className="page__head no-print"><h1>Reports</h1></header>
      <div className="reports-layout">
        <nav className="report-menu no-print" aria-label="Reports">
          <input className="search__input" placeholder="Find a report" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Find a report" />
          {GROUPS.map((g) => {
            const items = g.reports.filter((r) => allowed.some((a) => a.code === r.code) && match({ ...r, group: g.name }));
            if (!items.length) return null;
            return (
              <div key={g.name} className="report-menu__group">
                <h3>{g.name}</h3>
                {items.map((r) => (
                  <button key={r.code} className={`report-menu__item ${def?.code === r.code ? "is-on" : ""}`} onClick={() => setCode(r.code)}>
                    {r.title}
                  </button>
                ))}
              </div>
            );
          })}
        </nav>
        {def && <ReportView key={def.code} def={def} branch={branch} user={user} />}
      </div>
    </main>
  );
}
