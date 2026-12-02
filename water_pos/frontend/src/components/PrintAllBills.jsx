import { useEffect, useState } from "react";
import { printDoc } from "../print.js";
import { api } from "../api.js";
import { useCompany } from "../company.js";
import { BillSheet } from "./BillModal.jsx";
import Modal from "./Modal.jsx";

// Loads every bill in the list and prints them together, one bill per page
export default function PrintAllBills({ rows, onClose }) {
  const company = useCompany();
  const [skipPaid, setSkipPaid] = useState(true);
  const list = rows.filter((r) => r.status !== "CANCELLED" && (!skipPaid || Number(r.remaining) > 0));
  const [bills, setBills] = useState(null);
  const [done, setDone] = useState(0);
  const [error, setError] = useState("");
  const ids = list.map((r) => r.bill_id).join(",");

  useEffect(() => {
    let alive = true;
    setBills(null); setDone(0); setError("");
    const todo = ids ? ids.split(",").map(Number) : [];
    const out = new Array(todo.length);
    let next = 0, count = 0;
    // a few at a time, so a long list does not overload the server
    const worker = async () => {
      while (alive && next < todo.length) {
        const i = next++;
        out[i] = await api.bill(todo[i]);
        count += 1;
        if (alive) setDone(count);
      }
    };
    Promise.all(Array.from({ length: Math.min(4, todo.length) }, worker))
      .then(() => alive && setBills(out))
      .catch((e) => alive && setError(e.message));
    return () => { alive = false; };
  }, [ids]);

  return (
    <Modal title="Print all bills" onClose={onClose}
           footer={<>
             <button className="btn btn--ghost" onClick={onClose}>Close</button>
             <button className="btn btn--primary" disabled={!bills || !bills.length} onClick={() => printDoc("bill")}>
               {bills ? `Print ${bills.length} bill${bills.length === 1 ? "" : "s"}` : "Getting bills ready…"}</button>
           </>}>
      <div className="pay">
        <label className="check-field">
          <input type="checkbox" checked={skipPaid} onChange={(e) => setSkipPaid(e.target.checked)} />
          <span>Only bills with money still to pay</span>
        </label>
        <p>{list.length} bill{list.length === 1 ? "" : "s"} from the list on screen, one per page
          {list.length ? `, from ${list[list.length - 1]?.customer_name} to ${list[0]?.customer_name}` : ""}.</p>
        {!bills && !error && list.length > 0 && (
          <div className="progress"><div className="progress__bar" style={{ width: `${Math.round((done / list.length) * 100)}%` }} />
            <span>{done} of {list.length} ready</span></div>
        )}
        {!list.length && <p className="muted">No bills to print with this choice.</p>}
        {error && <p className="alert alert--error">{error}</p>}
        {bills && <p className="alert alert--ok">Ready. Choose your printer, or "Save as PDF" to keep a copy.</p>}
      </div>
      {bills && (
        <div id="print-area" className="print-only bills-print">
          {bills.map((b) => <BillSheet key={b.bill_id} b={b} company={company} />)}
        </div>
      )}
    </Modal>
  );
}
