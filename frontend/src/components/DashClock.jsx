import { useEffect, useState } from "react";
import { api } from "../api.js";
import { today } from "../format.js";

// Islamic (Hijri) date, e.g. "27 Rabiʻ II 1448" (empty if the browser cannot do it)
function hijri(d) {
  try {
    const parts = new Intl.DateTimeFormat("en-u-ca-islamic-umalqura", { day: "numeric", month: "long", year: "numeric" }).formatToParts(d);
    const get = (t) => parts.find((p) => p.type === t)?.value || "";
    return `${get("day")} ${get("month")} ${get("year")}`.trim();
  } catch {
    return "";
  }
}

// Dashboard header: calendar tile, live clock, full and Islamic date, day open / closed
export default function DashClock({ branchId = null, className = "", onCloseDay = null, refreshKey = 0 }) {
  const [now, setNow] = useState(new Date());
  const [day, setDay] = useState(null);           // null = unknown (no permission), else { closed, at }

  useEffect(() => { const t = setInterval(() => setNow(new Date()), 1000); return () => clearInterval(t); }, []);

  const date = today();
  useEffect(() => {
    if (!branchId) return undefined;            // e.g. before a branch is chosen: date and time only
    let alive = true;
    const load = () => api.daySummary(branchId, date)
      .then((d) => alive && setDay({ closed: !!d.closing, at: d.closing?.closed_at }))
      .catch(() => alive && setDay(null));
    load();
    const t = setInterval(load, 120000);
    return () => { alive = false; clearInterval(t); };
  }, [branchId, date, refreshKey]);

  const hh = now.toLocaleTimeString("en-PK", { hour: "numeric", minute: "2-digit", hour12: true });
  const [hm, ampm] = [hh.replace(/\s?[ap]\.?m\.?$/i, ""), /p/i.test(hh.slice(-4)) ? "PM" : "AM"];
  const ss = String(now.getSeconds()).padStart(2, "0");
  const islamic = hijri(now);

  return (
    <div className={`dash-clock ${className}`} aria-label="Date and time">
      <div className="dash-cal" aria-hidden="true">
        <span className="dash-cal__month">{now.toLocaleDateString("en-PK", { month: "short" }).toUpperCase()}</span>
        <span className="dash-cal__day">{String(now.getDate()).padStart(2, "0")}</span>
        <span className="dash-cal__wd">{now.toLocaleDateString("en-PK", { weekday: "short" })}</span>
      </div>
      <div className="dash-time">
        <strong><time dateTime={now.toISOString()}>{hm}<span className="dash-time__sec">:{ss}</span></time> <small>{ampm}</small></strong>
        <span>{now.toLocaleDateString("en-PK", { weekday: "long", day: "numeric", month: "long", year: "numeric" })}{islamic ? ` · ${islamic}` : ""}</span>
      </div>
      {day && (
        <>
          <span className="dash-clock__sep" aria-hidden="true" />
          <div className="dash-day">
            <span className={`dash-day__badge ${day.closed ? "is-closed" : "is-open"}`}><i />{day.closed ? "Day closed" : "Day open"}</span>
            {!day.closed && onCloseDay
              ? <button type="button" className="btn btn--primary btn--sm dash-day__close" onClick={onCloseDay}>Close the day</button>
              : <small>{day.closed ? `Closed at ${new Date(day.at).toLocaleTimeString("en-PK", { hour: "numeric", minute: "2-digit" })}` : "Not closed yet"}</small>}
          </div>
        </>
      )}
    </div>
  );
}
