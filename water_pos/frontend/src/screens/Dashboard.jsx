import { useEffect, useState } from "react";
import {
  Bar, BarChart, CartesianGrid, Cell, ComposedChart, Legend, Line, Pie, PieChart,
  ResponsiveContainer, Tooltip, XAxis, YAxis,
} from "recharts";
import { api } from "../api.js";
import { can, num, rs } from "../format.js";
import Icon from "../components/Icon.jsx";
import { cssVar, useColours } from "../theme.js";
import Avatar from "../components/Avatar.jsx";
import DashClock from "../components/DashClock.jsx";
import CloseDayModal from "../components/CloseDayModal.jsx";

// Chart colours: one blue family plus contrasting hues that also differ in lightness
const C = { get blue() { return cssVar("--accent", "#1E40AF"); }, sky: "#60A5FA", teal: "#0E9384", amber: "#F79009", violet: "#7A5AF8", grey: "#98A2B3", red: "#D92D20" };
const pie = () => [C.blue, C.teal, C.amber, C.violet, C.sky, C.grey, C.red];
const METHOD = { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", CARD: "Card", BANK: "Bank" };
const CHANNEL = { COUNTER: "Counter", DELIVERY: "Delivery" };
const PERIODS = [[7, "7 days"], [30, "30 days"], [90, "90 days"]];

const short = (v) => {
  const n = Number(v) || 0;
  if (Math.abs(n) >= 100000) return `${(n / 100000).toFixed(n % 100000 ? 1 : 0)} lac`;
  if (Math.abs(n) >= 1000) return `${(n / 1000).toFixed(n % 1000 ? 1 : 0)}k`;
  return String(n);
};
const dayLabel = (d) => new Date(d + "T00:00:00").toLocaleDateString("en-PK", { day: "numeric", month: "short" });
// chart colours follow the theme and light / dark mode (read when drawing)
const axisStyle = () => ({ fontSize: 12, fill: cssVar("--ink-soft", "#5B6472") });
const gridLine = () => cssVar("--line", "#EAECF0");
const tipStyle = () => ({
  contentStyle: { borderRadius: 8, border: `1px solid ${cssVar("--line", "#E4E7EC")}`, fontSize: 13,
                  background: cssVar("--surface", "#FFFFFF"), color: cssVar("--ink", "#111827") },
  itemStyle: { color: cssVar("--ink-2", "#374151") },
  cursor: { fill: cssVar("--chip", "#F2F4F7") },
});
const money = (v) => rs(v);

function Kpi({ label, value, sub, tone, icon }) {
  return (
    <div className="kpi">
      <div className="kpi__top">
        <span className="kpi__label">{label}</span>
        {icon && <span className="kpi__icon"><Icon name={icon} size={16} /></span>}
      </div>
      <strong className={`kpi__value ${tone ? `tone-${tone}` : ""}`}>{value}</strong>
      {sub && <span className="kpi__sub">{sub}</span>}
    </div>
  );
}

function ChartCard({ title, note, wide, empty, children }) {
  return (
    <section className={`chart-card ${wide ? "chart-card--wide" : ""}`}>
      <header className="chart-card__head">
        <h2>{title}</h2>
        {note && <span className="muted">{note}</span>}
      </header>
      {empty ? <div className="chart-card__empty">No data for this period yet</div> : <div className="chart-card__body">{children}</div>}
    </section>
  );
}

function Donut({ data, nameKey, valueKey, format = money }) {
  return (
    <ResponsiveContainer width="100%" height={260}>
      <PieChart>
        <Pie data={data} dataKey={valueKey} nameKey={nameKey} innerRadius={62} outerRadius={96} paddingAngle={2} stroke="none">
          {data.map((_, i) => <Cell key={i} fill={pie()[i % 7]} />)}
        </Pie>
        <Tooltip {...tipStyle()} formatter={(v) => format(v)} />
        <Legend verticalAlign="bottom" iconType="circle" wrapperStyle={{ fontSize: 13 }} />
      </PieChart>
    </ResponsiveContainer>
  );
}

function HBar({ data, dataKey, nameKey = "name", color = C.blue, format = money }) {
  return (
    <ResponsiveContainer width="100%" height={Math.max(160, data.length * 38 + 30)}>
      <BarChart data={data} layout="vertical" margin={{ left: 8, right: 24 }}>
        <CartesianGrid stroke={gridLine()} horizontal={false} />
        <XAxis type="number" tick={axisStyle()} tickFormatter={short} axisLine={false} tickLine={false} />
        <YAxis type="category" dataKey={nameKey} tick={axisStyle()} width={150} axisLine={false} tickLine={false} />
        <Tooltip {...tipStyle()} formatter={(v) => format(v)} />
        <Bar dataKey={dataKey} fill={color} radius={[0, 4, 4, 0]} barSize={18} />
      </BarChart>
    </ResponsiveContainer>
  );
}

export default function Dashboard({ user, branch }) {
  const [veh, setVeh] = useState(null);
  useEffect(() => {
    const get = () => api.vehicleStock(branch.branch_id).then(setVeh).catch(() => {});
    get();
    const t = setInterval(get, 30000);
    return () => clearInterval(t);
  }, [branch.branch_id]);
  const vehFull = (veh?.items || []).filter((x) => x.state === "FILLED").reduce((a, x) => a + Number(x.qty), 0);
  const vehEmpty = (veh?.items || []).filter((x) => x.state === "EMPTY").reduce((a, x) => a + Number(x.qty), 0);
  const [closing, setClosing] = useState(false);
  const [dayKey, setDayKey] = useState(0);
  useColours();
  const [days, setDays] = useState(30);
  const [d, setD] = useState(null);
  const [branches, setBranches] = useState([]);
  const [error, setError] = useState("");
  const [updated, setUpdated] = useState(null);
  const compare = can(user, "dashboard.branches");

  useEffect(() => {
    let alive = true;
    const load = () => Promise.all([
      api.dashboard(branch.branch_id, days),
      compare ? api.branchComparison(days) : Promise.resolve([]),
    ]).then(([data, br]) => { if (alive) { setD(data); setBranches(br); setError(""); setUpdated(new Date()); } })
      .catch((e) => alive && setError(e.message));
    load();
    const t = setInterval(load, 120000);   // refresh every 2 minutes
    return () => { alive = false; clearInterval(t); };
  }, [branch.branch_id, days, compare]);

  if (!d) return <main className="page">{error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading dashboard…</p>}</main>;

  const full = d.full_access;   // money figures: the server decides
  const k = d.kpi;
  const change = Number(k.sales_yesterday) > 0
    ? Math.round(((Number(k.sales_today) - Number(k.sales_yesterday)) / Number(k.sales_yesterday)) * 100) : null;
  const daily = d.daily.map((x) => ({ ...x, label: dayLabel(x.day), sales: Number(x.sales), collected: Number(x.collected),
                                      expenses: x.expenses == null ? null : Number(x.expenses) }));
  const hours = d.hourly.filter((h) => h.hour >= 6 || Number(h.sales) > 0).map((h) => ({ ...h, label: `${h.hour}:00`, sales: Number(h.sales) }));
  const products = d.products.map((p) => ({ ...p, revenue: Number(p.revenue) }));
  const methods = d.payment_methods.map((m) => ({ name: METHOD[m.method] || m.method, amount: Number(m.amount) }));
  const channels = d.channels.map((c) => ({ name: CHANNEL[c.channel] || c.channel, sales: Number(c.sales) }));
  const expenses = (d.expense_categories || []).map((e) => ({ name: e.category, amount: Number(e.amount) }));
  const customers = (d.top_customers || []).map((c) => ({ ...c, sales: Number(c.sales) }));
  const stock = d.stock.map((s) => ({ ...s, label: s.kind === "CONTAINER" ? `${s.name} (filled)` : s.name }));
  const periodTotal = daily.reduce((a, x) => a + x.sales, 0);
  const anySales = periodTotal > 0;

  return (
    <main className="page dashboard">
      <header className="dash-head">
        <div className="dash-hello">
          <Avatar name={user.full_name} photoKey={user.photo_key} size={52} />
          <div>
            <h1>{(() => { const h = new Date().getHours(); return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"; })()}, {user.full_name.split(" ")[0]}</h1>
            <p>Dashboard · {branch.name} · updated {updated?.toLocaleTimeString("en-PK", { hour: "2-digit", minute: "2-digit" })}</p>
            <div className="chips dash-period" role="radiogroup" aria-label="Period">
              {PERIODS.map(([n, label]) => (
                <button key={n} role="radio" aria-checked={days === n} className={`chip ${days === n ? "is-on" : ""}`}
                        onClick={() => setDays(n)}>{label}</button>
              ))}
            </div>
          </div>
        </div>
        <DashClock branchId={branch.branch_id} refreshKey={dayKey}
                   onCloseDay={can(user, "day.close") ? () => setClosing(true) : null} />
      </header>
      {error && <p className="alert alert--error">{error}</p>}

      <div className="kpis">
        <Kpi label="Sales today" icon="receipt" value={rs(k.sales_today)}
             sub={change == null ? `${k.invoices_today} sales` : `${change >= 0 ? "▲" : "▼"} ${Math.abs(change)}% vs yesterday · ${k.invoices_today} sales`} />
        <Kpi label="Money received today" icon="wallet" value={rs(k.collected_today)}
             sub={Number(k.credit_today) > 0 ? `${rs(k.credit_today)} given on credit` : "Nothing on credit today"} />
        {full && <Kpi label="Expenses today" icon="wallet" value={rs(k.expenses_today)} />}
        {full && <Kpi label="Sales minus expenses" icon="chart" value={rs(k.profit_today)} tone={Number(k.profit_today) < 0 ? "owes" : "clear"} sub="today" />}
        <Kpi label="Bottles out today" icon="counter" value={num(k.refills_today)}
             sub={`${num(k.filled_in_shop)} filled · ${num(k.empty_in_shop)} empty in shop` +
                  (vehFull || vehEmpty ? ` · ${num(vehFull)} full, ${num(vehEmpty)} empty on vehicles` : "")} />
        <Kpi label="Deliveries today" icon="truck" value={`${k.deliveries_done} done`}
             sub={`${k.deliveries_open} still open${k.deliveries_failed ? ` · ${k.deliveries_failed} not delivered` : ""}`} />
        <Kpi label="Our bottles with customers" icon="users" value={num(k.bottles_with_customers)} />
        {full && <Kpi label="Customers owe" icon="users" value={rs(k.money_owed)} tone={Number(k.money_owed) > 0 ? "owes" : null} sub={`${k.customers_owing} customers`} />}
        <Kpi label="Low stock" icon="box" value={k.low_stock_items ? `${k.low_stock_items} items` : "All fine"} tone={k.low_stock_items ? "owes" : "clear"} />
      </div>

      <div className="charts">
        <ChartCard title={full ? "Sales, money received and expenses" : "Sales and money received"} wide
                   note={`${rs(periodTotal)} sold in ${days} days`} empty={!anySales && !daily.some((x) => x.expenses)}>
          <ResponsiveContainer width="100%" height={290}>
            <ComposedChart data={daily} margin={{ left: 0, right: 8, top: 8 }}>
              <CartesianGrid stroke={gridLine()} vertical={false} />
              <XAxis dataKey="label" tick={axisStyle()} axisLine={false} tickLine={false} interval="preserveStartEnd" minTickGap={16} />
              <YAxis tick={axisStyle()} tickFormatter={short} axisLine={false} tickLine={false} width={48} />
              <Tooltip {...tipStyle()} formatter={(v) => money(v)} />
              <Legend iconType="circle" wrapperStyle={{ fontSize: 13 }} />
              <Bar dataKey="sales" name="Sales" fill={C.blue} radius={[4, 4, 0, 0]} maxBarSize={28} />
              <Line dataKey="collected" name="Money received" stroke={C.teal} strokeWidth={2} dot={false} />
              {full && <Line dataKey="expenses" name="Expenses" stroke={C.amber} strokeWidth={2} dot={false} />}
            </ComposedChart>
          </ResponsiveContainer>
        </ChartCard>

        <ChartCard title="Sales by hour today" note={`${k.invoices_today} sales`} empty={!Number(k.sales_today)}>
          <ResponsiveContainer width="100%" height={260}>
            <BarChart data={hours} margin={{ left: 0, right: 8, top: 8 }}>
              <CartesianGrid stroke={gridLine()} vertical={false} />
              <XAxis dataKey="label" tick={axisStyle()} axisLine={false} tickLine={false} interval={2} />
              <YAxis tick={axisStyle()} tickFormatter={short} axisLine={false} tickLine={false} width={44} />
              <Tooltip {...tipStyle()} formatter={(v) => money(v)} />
              <Bar dataKey="sales" name="Sales" fill={C.blue} radius={[4, 4, 0, 0]} />
            </BarChart>
          </ResponsiveContainer>
        </ChartCard>

        <ChartCard title="Bottles: full out and empties back" note="per day" empty={!daily.some((x) => x.full_out || x.empties_in)}>
          <ResponsiveContainer width="100%" height={260}>
            <BarChart data={daily} margin={{ left: 0, right: 8, top: 8 }}>
              <CartesianGrid stroke={gridLine()} vertical={false} />
              <XAxis dataKey="label" tick={axisStyle()} axisLine={false} tickLine={false} interval="preserveStartEnd" minTickGap={16} />
              <YAxis tick={axisStyle()} axisLine={false} tickLine={false} width={36} allowDecimals={false} />
              <Tooltip {...tipStyle()} />
              <Legend iconType="circle" wrapperStyle={{ fontSize: 13 }} />
              <Bar dataKey="full_out" name="Full out" fill={C.blue} radius={[3, 3, 0, 0]} maxBarSize={16} />
              <Bar dataKey="empties_in" name="Empties back" fill={C.grey} radius={[3, 3, 0, 0]} maxBarSize={16} />
            </BarChart>
          </ResponsiveContainer>
        </ChartCard>

        <ChartCard title="Best-selling products" note={`${days} days`} empty={!products.length}>
          <HBar data={products} dataKey="revenue" />
        </ChartCard>

        <ChartCard title="How customers paid" note={`${days} days`} empty={!methods.length}>
          <Donut data={methods} nameKey="name" valueKey="amount" />
        </ChartCard>

        <ChartCard title="Counter and delivery sales" note={`${days} days`} empty={!channels.length}>
          <Donut data={channels} nameKey="name" valueKey="sales" />
        </ChartCard>

        {full && (
          <ChartCard title="Expenses by type" note={`${days} days`} empty={!expenses.length}>
            <Donut data={expenses} nameKey="name" valueKey="amount" />
          </ChartCard>
        )}

        {full && (
          <ChartCard title="Top customers" note={`${days} days`} empty={!customers.length}>
            <HBar data={customers} dataKey="sales" color={C.teal} />
          </ChartCard>
        )}

        <ChartCard title="Riders" note={`deliveries, ${days} days`} empty={!d.riders.length}>
          <ResponsiveContainer width="100%" height={Math.max(160, d.riders.length * 44 + 40)}>
            <BarChart data={d.riders} layout="vertical" margin={{ left: 8, right: 24 }}>
              <CartesianGrid stroke={gridLine()} horizontal={false} />
              <XAxis type="number" tick={axisStyle()} axisLine={false} tickLine={false} allowDecimals={false} />
              <YAxis type="category" dataKey="name" tick={axisStyle()} width={120} axisLine={false} tickLine={false} />
              <Tooltip {...tipStyle()} />
              <Legend iconType="circle" wrapperStyle={{ fontSize: 13 }} />
              <Bar dataKey="delivered" name="Delivered" stackId="r" fill={C.blue} barSize={18} />
              <Bar dataKey="failed" name="Not delivered" stackId="r" fill={C.amber} radius={[0, 4, 4, 0]} barSize={18} />
            </BarChart>
          </ResponsiveContainer>
        </ChartCard>

        <ChartCard title="Stock and minimum level" note="in the shop now" empty={!stock.length}>
          <ResponsiveContainer width="100%" height={Math.max(160, stock.length * 44 + 40)}>
            <BarChart data={stock} layout="vertical" margin={{ left: 8, right: 24 }}>
              <CartesianGrid stroke={gridLine()} horizontal={false} />
              <XAxis type="number" tick={axisStyle()} axisLine={false} tickLine={false} allowDecimals={false} />
              <YAxis type="category" dataKey="label" tick={axisStyle()} width={170} axisLine={false} tickLine={false} />
              <Tooltip {...tipStyle()} />
              <Legend iconType="circle" wrapperStyle={{ fontSize: 13 }} />
              <Bar dataKey="qty" name="In stock" barSize={14} radius={[0, 4, 4, 0]}>
                {stock.map((s, i) => <Cell key={i} fill={s.min_stock > 0 && s.qty <= s.min_stock ? C.amber : C.blue} />)}
              </Bar>
              <Bar dataKey="min_stock" name="Minimum" fill={C.grey} barSize={6} radius={[0, 3, 3, 0]} />
            </BarChart>
          </ResponsiveContainer>
        </ChartCard>

        {compare && branches.length > 1 && (
          <ChartCard title="Branches compared" note={`${days} days`} wide>
            <ResponsiveContainer width="100%" height={280}>
              <BarChart data={branches.map((b) => ({ ...b, sales: Number(b.sales), expenses: Number(b.expenses) }))} margin={{ left: 0, right: 8, top: 8 }}>
                <CartesianGrid stroke={gridLine()} vertical={false} />
                <XAxis dataKey="name" tick={axisStyle()} axisLine={false} tickLine={false} />
                <YAxis tick={axisStyle()} tickFormatter={short} axisLine={false} tickLine={false} width={48} />
                <Tooltip {...tipStyle()} formatter={(v) => money(v)} />
                <Legend iconType="circle" wrapperStyle={{ fontSize: 13 }} />
                <Bar dataKey="sales" name="Sales" fill={C.blue} radius={[4, 4, 0, 0]} maxBarSize={48} />
                <Bar dataKey="expenses" name="Expenses" fill={C.amber} radius={[4, 4, 0, 0]} maxBarSize={48} />
              </BarChart>
            </ResponsiveContainer>
          </ChartCard>
        )}
      </div>
      {closing && <CloseDayModal user={user} branch={branch} onClose={() => { setClosing(false); setDayKey((n) => n + 1); }}
                                 onClosed={() => setDayKey((n) => n + 1)} />}
    </main>
  );
}
