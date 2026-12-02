import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { rs, today } from "../format.js";
import DayClosing from "./DayClosing.jsx";
import Modal from "./Modal.jsx";

// What each rider still has open: orders, bottles, money (for the warning before closing)
async function riderIssues(branchId) {
  const riders = await api.riders(branchId).catch(() => []);
  const out = [];
  for (const r of riders) {
    const p = await api.settlementPreview(branchId, r.rider_user_id).catch(() => null);
    if (!p) continue;
    const t = p.totals;
    const notDelivered = p.with_rider || [];
    const bottlesToGo = notDelivered.reduce((a, o) => a + ((o.items || "").match(/(\d+) ×/g) || []).reduce((b, m) => b + Number(m.split(" ")[0]), 0), 0);
    const lines = [];
    if (notDelivered.length) lines.push(`${notDelivered.length} order${notDelivered.length === 1 ? "" : "s"} not delivered yet (${bottlesToGo} bottle${bottlesToGo === 1 ? "" : "s"}): ${notDelivered.map((o) => o.customer).join(", ")}`);
    if (Number(t.cash_to_hand_in) > 0) lines.push(`${rs(t.cash_to_hand_in)} cash not handed in`);
    if (Number(t.digital_to_check) > 0) lines.push(`${rs(t.digital_to_check)} JazzCash / Easypaisa / bank to confirm`);
    if (Number(t.paid_at_counter) > 0 || Number(t.on_khata) > 0) lines.push("deliveries not settled yet (paid at counter / khata to confirm)");
    if (Number(r.filled_on_vehicle) > 0 || Number(r.empty_on_vehicle) > 0)
      lines.push(`on his vehicle: ${r.filled_on_vehicle} full and ${r.empty_on_vehicle} empty bottles (not unloaded)`);
    if (lines.length) out.push({ name: r.rider_name, out: notDelivered.length > 0, lines });
  }
  return out;
}

// "Close the day" from the header: warns about riders still out, then today's figures and the cash count
export default function CloseDayModal({ user, branch, onClose, onClosed }) {
  const [day, setDay] = useState(null);
  const [issues, setIssues] = useState(null);
  const [goAhead, setGoAhead] = useState(false);
  const [error, setError] = useState("");
  const load = useCallback(() => api.daySummary(branch.branch_id, today()).then(setDay).catch((e) => setError(e.message)), [branch.branch_id]);
  useEffect(() => { load(); riderIssues(branch.branch_id).then(setIssues); }, [load, branch.branch_id]);

  const closed = !!day?.closing;
  const warn = !closed && issues && issues.length > 0 && !goAhead;

  return (
    <Modal title={`Close the day: ${branch.name}`} onClose={onClose} xl>
      {error && <p className="alert alert--error">{error}</p>}
      {(!day || !issues) && !error && <p className="muted">Checking today's figures and riders…</p>}
      {day && issues && warn && (
        <div className="close-warn">
          <h3>Before you close: riders still have work open</h3>
          {issues.map((r) => (
            <div key={r.name} className="close-warn__rider">
              <strong>{r.name}{r.out ? " is still out" : ""}</strong>
              <ul>{r.lines.map((l) => <li key={l}>{l}</li>)}</ul>
            </div>
          ))}
          <p className="muted">Rider cash is not in the counter drawer: settle each rider on the Deliveries screen first, then unload the bottles.
            If you close now, these stay open and are settled tomorrow.</p>
          <div className="form-actions">
            <button type="button" className="btn btn--ghost" onClick={onClose}>Go back and settle</button>
            <button type="button" className="btn btn--danger" onClick={() => setGoAhead(true)}>Close the day anyway</button>
          </div>
        </div>
      )}
      {day && issues && !warn && (
        <>
          {issues.length > 0 && !closed && <p className="alert alert--warn">Closing with riders still open: {issues.map((r) => r.name).join(", ")}.</p>}
          <DayClosing day={day} user={user} branchId={branch.branch_id} onClosed={() => { load(); onClosed?.(); }} />
        </>
      )}
    </Modal>
  );
}
