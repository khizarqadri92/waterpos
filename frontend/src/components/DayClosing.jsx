import { useState } from "react";
import { api } from "../api.js";
import { can, rs } from "../format.js";

const METHOD = { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", CARD: "Card", BANK: "Bank transfer" };

function Section({ title, children, note }) {
  return (
    <section className="report">
      <header className="report__head">
        <h2>{title}</h2>
        {note && <span className="muted">{note}</span>}
      </header>
      {children}
    </section>
  );
}

// ---------------------------------------------------------------------------
export default function DayClosing({ day, user, branchId, onClosed }) {
  const closed = day.closing;
  const canClose = closed ? can(user, "day.reclose") : can(user, "day.close");
  const [counted, setCounted] = useState("");
  const [left, setLeft] = useState("");
  const [notes, setNotes] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const diff = counted === "" ? null : Number(counted) - Number(day.expected_cash);

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      await api.closeDay(branchId, { business_date: day.business_date, cash_counted: Number(counted),
                                     cash_left: Number(left) || 0, notes: notes || null });
      setCounted(""); setLeft(""); setNotes("");
      onClosed();
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  const row = (label, value, cls = "") => <tr key={label}><td>{label}</td><td className={`num ${cls}`}>{value}</td></tr>;
  return (
    <Section title="Cash drawer and closing" note={closed ? `Closed by ${closed.closed_by}` : "Count the drawer at the end of the day"}>
      <div className="closing">
        <table className="table table--compact">
          <tbody>
            {Number(day.opening_cash) > 0 && row("Left in the drawer from last closing", rs(day.opening_cash))}
            {row("Cash taken at the counter", rs(day.counter_cash))}
            {Number(day.rider_cash_handed_in) > 0 && row("Cash handed in by riders", rs(day.rider_cash_handed_in))}
            {Number(day.deposit_refunds_cash) > 0 && row("Deposits refunded in cash", `−${rs(day.deposit_refunds_cash)}`, "neg")}
            {Number(day.expenses_from_drawer) > 0 && row("Expenses paid from the drawer", `−${rs(day.expenses_from_drawer)}`, "neg")}
            <tr className="table__total"><td>Cash that should be in the drawer</td><td className="num">{rs(day.expected_cash)}</td></tr>
            {Object.entries(day.payments_by_method).filter(([m]) => m !== "CASH").map(([m, v]) =>
              row(`${METHOD[m]} received (check in the app or bank)`, rs(v)))}
            {Number(day.rider_cash_collected) > Number(day.rider_cash_handed_in) &&
              row("Riders collected but not yet handed in", rs(Number(day.rider_cash_collected) - Number(day.rider_cash_handed_in)), "muted")}
            {row("Sales minus expenses today", rs(day.profit), Number(day.profit) < 0 ? "neg" : "pos")}
          </tbody>
        </table>

        <div className="closing__form">
          {closed && (
            <p className={`alert ${Number(closed.difference) === 0 ? "alert--ok" : "alert--warn"}`}>
              Counted {rs(closed.cash_counted)} against {rs(closed.cash_expected)}:
              {" "}{Number(closed.difference) === 0 ? "exact." : Number(closed.difference) < 0 ? `short by ${rs(-closed.difference)}.` : `${rs(closed.difference)} extra.`}
              {Number(closed.cash_left) > 0 && ` ${rs(closed.cash_left)} left in the drawer for tomorrow.`}
              {closed.notes && ` Note: ${closed.notes}`}
            </p>
          )}
          {canClose && (
            <form className="pay" onSubmit={submit}>
              <label className="field"><span>{closed ? "Count again (manager)" : "Cash counted in the drawer"}</span>
                <input type="number" min="0" step="any" inputMode="decimal" required value={counted} onChange={(e) => setCounted(e.target.value)} /></label>
              {diff !== null && diff !== 0 && (
                <p className={`pay__change ${diff < 0 ? "is-short" : ""}`}>{diff < 0 ? `Short by ${rs(-diff)}` : `${rs(diff)} extra`}</p>
              )}
              <label className="field"><span>Cash left in the drawer for tomorrow</span>
                <input type="number" min="0" step="any" inputMode="decimal" value={left} placeholder="0" onChange={(e) => setLeft(e.target.value)} /></label>
              <label className="field"><span>Note</span><input value={notes} onChange={(e) => setNotes(e.target.value)} /></label>
              {error && <p className="alert alert--error">{error}</p>}
              <button className="btn btn--primary" disabled={busy || counted === ""}>{busy ? "Saving…" : closed ? "Close the day again" : "Close the day"}</button>
            </form>
          )}
        </div>
      </div>
    </Section>
  );
}
