import { useEffect, useState } from "react";
import { Bar, BarChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { api } from "../api.js";
import { rs } from "../format.js";
import { cssVar, useColours } from "../theme.js";

const dayLabel = (d) => new Date(d + "T00:00:00").toLocaleDateString("en-PK", { weekday: "short" });

// A rider's last 7 days: deliveries and cash collected
export default function RiderWeek({ refreshKey }) {
  useColours();
  const [data, setData] = useState(null);
  useEffect(() => {
    api.myDashboard(7).then((d) => setData(d.daily.map((x) => ({ ...x, label: dayLabel(x.day), collected: Number(x.collected) }))))
      .catch(() => setData([]));
  }, [refreshKey]);
  if (!data || !data.length) return null;
  const total = data.reduce((a, x) => a + x.delivered, 0);
  const cash = data.reduce((a, x) => a + x.collected, 0);
  return (
    <section className="chart-card">
      <header className="chart-card__head"><h2>My last 7 days</h2><span className="muted">{total} delivered · {rs(cash)} collected</span></header>
      <div className="chart-card__body">
        <ResponsiveContainer width="100%" height={160}>
          <BarChart data={data} margin={{ left: 0, right: 4, top: 8 }}>
            <CartesianGrid stroke={cssVar("--line", "#EAECF0")} vertical={false} />
            <XAxis dataKey="label" tick={{ fontSize: 12, fill: cssVar("--ink-soft", "#5B6472") }} axisLine={false} tickLine={false} />
            <YAxis allowDecimals={false} tick={{ fontSize: 12, fill: cssVar("--ink-soft", "#5B6472") }} axisLine={false} tickLine={false} width={28} />
            <Tooltip formatter={(v, n) => (n === "Cash collected" ? rs(v) : v)} contentStyle={{ borderRadius: 8, fontSize: 13, background: cssVar("--surface", "#FFFFFF"), color: cssVar("--ink", "#111827") }} cursor={{ fill: cssVar("--chip", "#F2F4F7") }} />
            <Bar dataKey="delivered" name="Delivered" fill={cssVar("--accent", "#1E40AF")} radius={[4, 4, 0, 0]} maxBarSize={26} />
            <Bar dataKey="failed" name="Not delivered" fill="#F79009" radius={[4, 4, 0, 0]} maxBarSize={26} />
          </BarChart>
        </ResponsiveContainer>
      </div>
    </section>
  );
}
