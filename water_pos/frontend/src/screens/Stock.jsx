import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { can, num, today } from "../format.js";
import BottleIcon from "../components/BottleIcon.jsx";
import Modal from "../components/Modal.jsx";

const MOVE_LABEL = {
  SALE: "Sold", EMPTY_RETURN: "Empties back", REFILL_CONSUME: "Used for refill", REFILL_PRODUCE: "Refilled",
  MATERIAL_CONSUME: "Used in refill", PURCHASE: "Received", DAMAGE: "Damaged", ADJUSTMENT: "Adjusted",
  OPENING: "Opening stock", VOID_REVERSAL: "Void reversed", TRANSFER_IN: "Transfer in", TRANSFER_OUT: "Transfer out",
  LOAD: "Loaded on vehicle", UNLOAD: "Unloaded",
};
const STATE_LABEL = { FILLED: "Filled", EMPTY: "Empty", DAMAGED: "Damaged", GOOD: "In stock" };

function useForm(initial) {
  const [form, setForm] = useState(initial);
  const set = (k) => (e) => setForm((f) => ({ ...f, [k]: e.target.value }));
  return [form, set, setForm];
}

function ActionCard({ title, children, onSubmit, busy, message, error, submitLabel }) {
  return (
    <form className="panel" onSubmit={onSubmit}>
      <h2>{title}</h2>
      {children}
      {message && <p className="alert alert--ok" role="status">{message}</p>}
      {error && <p className="alert alert--error" role="alert">{error}</p>}
      <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : submitLabel}</button>
    </form>
  );
}

function useAction(fn, after) {
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  async function run(e, ...args) {
    e.preventDefault();
    setBusy(true); setError(""); setMessage("");
    try {
      setMessage(await fn(...args));
      after();
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }
  return { busy, message, error, run };
}

export default function Stock({ user, branch }) {
  const branchId = branch.branch_id;
  const canRefill = can(user, "stock.refill");
  const canReceive = can(user, "stock.receive");
  const canAdjust = can(user, "stock.adjust");
  const [summary, setSummary] = useState([]);
  const [products, setProducts] = useState([]);
  const [activity, setActivity] = useState([]);
  const [low, setLow] = useState([]);
  const [error, setError] = useState("");

  const load = useCallback(() => {
    Promise.all([
      api.stock(branchId),
      api.report(branchId, "stock-activity", { date_from: today(), date_to: today() }),
      api.lowStock(branchId),
    ])
      .then(([s, a, l]) => { setSummary(s); setActivity(a); setLow(l); setError(""); })
      .catch((e) => setError(e.message));
  }, [branchId]);

  useEffect(() => {
    load();
    api.products().then(setProducts).catch((e) => setError(e.message));
  }, [load]);

  const containers = products.filter((p) => p.kind === "CONTAINER");
  const receivable = products.filter((p) => ["CONTAINER", "RETAIL", "MATERIAL"].includes(p.kind));
  const stockable = receivable;
  const emptyOf = (id) => summary.find((s) => s.product_id === Number(id))?.empty ?? 0;

  // ---- refill
  const [refill, setRefillField, setRefill] = useForm({ container_product_id: "", qty: "" });
  const refillId = refill.container_product_id || containers[0]?.product_id || "";
  const refillAction = useAction(async () => {
    const r = await api.refill(branchId, { container_product_id: Number(refillId), qty: Number(refill.qty) });
    setRefill((f) => ({ ...f, qty: "" }));
    return `${r.qty} bottles refilled (${r.batch_no})`;
  }, load);

  // ---- receive
  const [recv, setRecvField, setRecv] = useForm({ product_id: "", qty: "", state: "", reference: "", amount_paid: "", paid_from: "CASH_DRAWER" });
  const recvProduct = products.find((p) => p.product_id === Number(recv.product_id));
  const receiveAction = useAction(async () => {
    const item = { product_id: Number(recv.product_id), qty: Number(recv.qty) };
    if (recvProduct?.kind === "CONTAINER") item.state = recv.state || "EMPTY";
    const r = await api.receiveStock(branchId, {
      items: [item], reference: recv.reference || null,
      amount_paid: Number(recv.amount_paid) > 0 ? Number(recv.amount_paid) : null, paid_from: recv.paid_from,
    });
    setRecv({ product_id: "", qty: "", state: "", reference: "", amount_paid: "", paid_from: "CASH_DRAWER" });
    return r.expense_no ? `Received (${r.grn_no}) and payment saved as expense ${r.expense_no}` : `Received (${r.grn_no})`;
  }, load);

  // ---- adjust
  const [adj, setAdjField, setAdj] = useForm({ product_id: "", type: "DAMAGE", state: "", qty: "", reason: "" });
  const adjProduct = products.find((p) => p.product_id === Number(adj.product_id));
  const adjStates = (adjProduct?.kind === "CONTAINER" ? ["FILLED", "EMPTY", "DAMAGED"] : ["GOOD"])
    .filter((st) => adj.type !== "DAMAGE" || st !== "DAMAGED");
  const adjState = adjStates.includes(adj.state) ? adj.state : adjStates[0];
  const adjustAction = useAction(async () => {
    const r = await api.adjustStock(branchId, {
      product_id: Number(adj.product_id), state: adjState, qty: Number(adj.qty), reason: adj.reason, type: adj.type,
    });
    setAdj((f) => ({ ...f, qty: "", reason: "" }));
    return `Saved (${r.adjustment_no})`;
  }, load);

  return (
    <main className="page">
      <header className="page__head"><h1>Stock</h1></header>
      {low.length > 0 && (
        <div className="alert alert--warn low-stock" role="status">
          <strong>Running low:</strong>{" "}
          {low.map((l) => `${l.product_name} ${l.qty}${l.kind === "CONTAINER" ? " filled" : ""} (minimum ${l.min_stock})`).join(" · ")}
        </div>
      )}
      {error && <p className="alert alert--error">{error}</p>}

      <div className="table-wrap">
        <table className="table">
          <thead>
            <tr><th>Item</th><th className="num">Filled</th><th className="num">Empty</th>
                <th className="num">Damaged</th><th className="num">In stock</th></tr>
          </thead>
          <tbody>
            {summary.filter((s) => s.kind !== "WATER_RETURNABLE").map((s) => (
              <tr key={s.product_id}>
                <td className="stock-name">
                  {s.kind === "CONTAINER" && <BottleIcon size={20} />} {s.product_name}
                </td>
                <td className="num">{s.kind === "CONTAINER" ? <strong>{num(s.filled)}</strong> : ""}</td>
                <td className="num">{s.kind === "CONTAINER" ? num(s.empty) : ""}</td>
                <td className="num">{s.kind === "CONTAINER" && s.damaged ? num(s.damaged) : ""}</td>
                <td className="num">{s.kind !== "CONTAINER" ? <strong>{num(s.good)}</strong> : ""}</td>
              </tr>
            ))}
            {!summary.length && <tr><td colSpan={5} className="table__empty">No stock recorded yet.</td></tr>}
          </tbody>
        </table>
      </div>

      <div className="panels">
        {canRefill && (
          <ActionCard title="Refill bottles" submitLabel="Record refill" {...refillAction}
                      onSubmit={(e) => refillAction.run(e)}>
            <p className="muted">Turns empty bottles into filled ones and uses caps and seals.</p>
            {containers.length > 1 && (
              <label className="field">
                <span>Bottle</span>
                <select value={refillId} onChange={setRefillField("container_product_id")}>
                  {containers.map((c) => <option key={c.product_id} value={c.product_id}>{c.name}</option>)}
                </select>
              </label>
            )}
            <label className="field">
              <span>Bottles filled ({num(emptyOf(refillId))} empties available)</span>
              <input type="number" min="1" required value={refill.qty} onChange={setRefillField("qty")} />
            </label>
          </ActionCard>
        )}

        {canReceive && (
          <ActionCard title="Receive stock" submitLabel="Add to stock" {...receiveAction}
                      onSubmit={(e) => receiveAction.run(e)}>
            <p className="muted">New bottles, packs, caps or seals from a supplier.</p>
            <label className="field">
              <span>Item</span>
              <select required value={recv.product_id} onChange={setRecvField("product_id")}>
                <option value="">Choose…</option>
                {receivable.map((p) => <option key={p.product_id} value={p.product_id}>{p.name}</option>)}
              </select>
            </label>
            {recvProduct?.kind === "CONTAINER" && (
              <label className="field">
                <span>Bottles arrive</span>
                <select value={recv.state || "EMPTY"} onChange={setRecvField("state")}>
                  <option value="EMPTY">Empty</option>
                  <option value="FILLED">Filled</option>
                </select>
              </label>
            )}
            <div className="form-grid">
              <label className="field">
                <span>Quantity</span>
                <input type="number" min="1" required value={recv.qty} onChange={setRecvField("qty")} />
              </label>
              <label className="field">
                <span>Supplier bill no.</span>
                <input value={recv.reference} onChange={setRecvField("reference")} />
              </label>
              <label className="field">
                <span>Amount paid (optional)</span>
                <input type="number" min="0" step="any" value={recv.amount_paid} onChange={setRecvField("amount_paid")} />
              </label>
              {Number(recv.amount_paid) > 0 && (
                <label className="field">
                  <span>Paid from</span>
                  <select value={recv.paid_from} onChange={setRecvField("paid_from")}>
                    <option value="CASH_DRAWER">Cash drawer</option>
                    <option value="BANK">Bank / JazzCash</option>
                    <option value="OWNER">Owner paid</option>
                  </select>
                </label>
              )}
            </div>
          </ActionCard>
        )}

        {canAdjust && (
          <ActionCard title="Correct stock" submitLabel="Save correction" {...adjustAction}
                      onSubmit={(e) => adjustAction.run(e)}>
            <div className="pay__methods" role="radiogroup" aria-label="Correction type">
              {[["DAMAGE", "Mark damaged"], ["ADJUSTMENT", "Count correction"]].map(([id, label]) => (
                <button key={id} type="button" role="radio" aria-checked={adj.type === id}
                        className={`chip ${adj.type === id ? "is-on" : ""}`}
                        onClick={() => setAdj((f) => ({ ...f, type: id }))}>{label}</button>
              ))}
            </div>
            <label className="field">
              <span>Item</span>
              <select required value={adj.product_id} onChange={setAdjField("product_id")}>
                <option value="">Choose…</option>
                {stockable.map((p) => <option key={p.product_id} value={p.product_id}>{p.name}</option>)}
              </select>
            </label>
            <div className="form-grid">
              {adjStates.length > 1 && (
                <label className="field">
                  <span>{adj.type === "DAMAGE" ? "Damaged from" : "Which stock"}</span>
                  <select value={adjState} onChange={setAdjField("state")}>
                    {adjStates.map((st) => <option key={st} value={st}>{STATE_LABEL[st]}</option>)}
                  </select>
                </label>
              )}
              <label className="field">
                <span>{adj.type === "DAMAGE" ? "Quantity" : "Change (+ or −)"}</span>
                <input type="number" required min={adj.type === "DAMAGE" ? 1 : undefined}
                       value={adj.qty} onChange={setAdjField("qty")} />
              </label>
            </div>
            <label className="field">
              <span>Reason</span>
              <input required minLength={3} value={adj.reason} onChange={setAdjField("reason")}
                     placeholder="Cracked during loading, stock count…" />
            </label>
          </ActionCard>
        )}
      </div>

      <Transfers user={user} branch={branch} onChanged={load} />

      <h2 className="page__section">Today's movements</h2>
      <div className="table-wrap">
        <table className="table">
          <thead><tr><th>Item</th><th>What happened</th><th>Stock</th><th className="num">Change</th></tr></thead>
          <tbody>
            {activity.map((a, i) => (
              <tr key={i}>
                <td>{a.product_name}</td>
                <td>{MOVE_LABEL[a.movement_type] || a.movement_type}</td>
                <td>{STATE_LABEL[a.stock_state]}</td>
                <td className={`num ${a.qty < 0 ? "neg" : "pos"}`}>{a.qty > 0 ? "+" : ""}{num(a.qty)}</td>
              </tr>
            ))}
            {!activity.length && <tr><td colSpan={4} className="table__empty">No stock movements today.</td></tr>}
          </tbody>
        </table>
      </div>
    </main>
  );
}

// ===========================================================================
// Transfers between branches
// ===========================================================================
function ReceiveModal({ transfer, onClose, onDone }) {
  const [qty, setQty] = useState(Object.fromEntries(transfer.lines.map((l) => [`${l.product_id}-${l.state}`, String(l.qty)])));
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    try {
      const items = transfer.lines.map((l) => ({ product_id: l.product_id, state: l.state,
                                                  received_qty: Number(qty[`${l.product_id}-${l.state}`]) || 0 }));
      const r = await api.receiveTransfer(transfer.transfer_id, { items });
      onDone(r.short ? `Received, ${r.short} missing` : "Received in full");
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }
  return (
    <Modal title={`Receive ${transfer.transfer_no} from ${transfer.from_branch}`} onClose={onClose}>
      <form className="pay" onSubmit={submit}>
        <p className="muted">Count what actually arrived. Anything missing is recorded.</p>
        {transfer.lines.map((l) => {
          const k = `${l.product_id}-${l.state}`;
          return (
            <label className="vehicle-row" key={k}>
              <span>{l.product}, {STATE_LABEL[l.state].toLowerCase()} <small className="muted">({l.qty} sent)</small></span>
              <input type="number" min="0" max={l.qty} value={qty[k]} onChange={(e) => setQty({ ...qty, [k]: e.target.value })} />
            </label>
          );
        })}
        {error && <p className="alert alert--error">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy}>{busy ? "Saving…" : "Receive into stock"}</button>
      </form>
    </Modal>
  );
}

function SendModal({ branch, onClose, onDone }) {
  const [branches, setBranches] = useState([]);
  const [to, setTo] = useState("");
  const [rows, setRows] = useState([]);
  const [notes, setNotes] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    Promise.all([api.branchNames(), api.products(), api.stock(branch.branch_id)]).then(([bs, ps, st]) => {
      const others = bs.filter((b) => b.branch_id !== branch.branch_id);
      setBranches(others);
      setTo(String(others[0]?.branch_id ?? ""));
      const s = new Map(st.map((x) => [x.product_id, x]));
      const list = [];
      for (const p of ps) {
        if (p.kind === "CONTAINER") {
          list.push({ product_id: p.product_id, state: "FILLED", label: `${p.name}, filled`, available: s.get(p.product_id)?.filled ?? 0, qty: "" });
          list.push({ product_id: p.product_id, state: "EMPTY", label: `${p.name}, empty`, available: s.get(p.product_id)?.empty ?? 0, qty: "" });
        } else if (p.kind === "RETAIL" || p.kind === "MATERIAL") {
          list.push({ product_id: p.product_id, state: "GOOD", label: p.name, available: s.get(p.product_id)?.good ?? 0, qty: "" });
        }
      }
      setRows(list.filter((r) => r.available > 0));
    }).catch((e) => setError(e.message));
  }, [branch.branch_id]);

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    try {
      const items = rows.filter((r) => Number(r.qty) > 0).map((r) => ({ product_id: r.product_id, state: r.state, qty: Number(r.qty) }));
      const r = await api.sendTransfer(branch.branch_id, { to_branch_id: Number(to), items, notes: notes || null });
      onDone(`Sent (${r.transfer_no}). The other branch now needs to receive it.`);
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title="Send stock to another branch" onClose={onClose}>
      <form className="pay" onSubmit={submit}>
        {!branches.length && !error && <p className="muted">There is no other open branch.</p>}
        {branches.length > 0 && (
          <label className="field"><span>Send to</span>
            <select value={to} onChange={(e) => setTo(e.target.value)}>
              {branches.map((b) => <option key={b.branch_id} value={b.branch_id}>{b.name}</option>)}
            </select></label>
        )}
        {rows.map((r, i) => (
          <label className="vehicle-row" key={`${r.product_id}-${r.state}`}>
            <span>{r.label} <small className="muted">({r.available} here)</small></span>
            <input type="number" min="0" max={r.available} value={r.qty} placeholder="0"
                   onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, qty: e.target.value } : x)))} />
          </label>
        ))}
        <label className="field"><span>Note</span><input value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Driver, vehicle…" /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy || !to || !rows.some((r) => Number(r.qty) > 0)}>
          {busy ? "Sending…" : "Send"}
        </button>
      </form>
    </Modal>
  );
}

function Transfers({ user, branch, onChanged }) {
  const canSend = can(user, "stock.transfer_send");
  const canReceive = can(user, "stock.transfer_receive");
  const [list, setList] = useState([]);
  const [modal, setModal] = useState(null);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const load = useCallback(() => {
    api.transfers(branch.branch_id).then(setList).catch((e) => setError(e.message));
  }, [branch.branch_id]);
  useEffect(() => { load(); }, [load]);

  const done = (msg) => { setModal(null); setMessage(msg); load(); onChanged(); };
  async function cancel(t) {
    const reason = window.prompt(`Why cancel ${t.transfer_no}? The stock goes back to ${t.from_branch}.`);
    if (!reason) return;
    try {
      await api.cancelTransfer(t.transfer_id, reason);
      done("Transfer cancelled, stock is back.");
    } catch (e) {
      setError(e.message);
    }
  }
  const linesText = (t) => t.lines.map((l) => `${l.qty} ${l.product}${l.state !== "GOOD" ? ` (${STATE_LABEL[l.state].toLowerCase()})` : ""}` +
    (l.received_qty != null && l.received_qty !== l.qty ? `, ${l.received_qty} arrived` : "")).join("; ");
  const STATUS = { DISPATCHED: ["On the way", "owes"], RECEIVED: ["Received", "clear"], CANCELLED: ["Cancelled", "void"] };

  return (
    <section className="report">
      <header className="report__head">
        <h2>Between branches</h2>
        {canSend && <button className="btn btn--ghost" onClick={() => setModal({ type: "send" })}>Send to another branch</button>}
      </header>
      {message && <p className="alert alert--ok">{message}</p>}
      {error && <p className="alert alert--error">{error}</p>}
      <div className="table-wrap">
        <table className="table">
          <thead><tr><th>Transfer</th><th>From</th><th>To</th><th>Items</th><th>Status</th><th></th></tr></thead>
          <tbody>
            {list.map((t) => (
              <tr key={t.transfer_id}>
                <td>{t.transfer_no}</td><td>{t.from_branch}</td><td>{t.to_branch}</td>
                <td className="wrap">{linesText(t)}</td>
                <td><span className={`pill pill--${STATUS[t.status][1]}`}>{STATUS[t.status][0]}</span></td>
                <td>
                  {t.status === "DISPATCHED" && t.direction === "in" && canReceive && (
                    <button className="btn btn--primary" onClick={() => setModal({ type: "receive", t })}>Receive</button>
                  )}
                  {t.status === "DISPATCHED" && t.direction === "out" && canSend && (
                    <button className="link-btn" onClick={() => cancel(t)}>Cancel</button>
                  )}
                </td>
              </tr>
            ))}
            {!list.length && <tr><td colSpan={6} className="table__empty">No transfers yet.</td></tr>}
          </tbody>
        </table>
      </div>
      {modal?.type === "send" && <SendModal branch={branch} onClose={() => setModal(null)} onDone={done} />}
      {modal?.type === "receive" && <ReceiveModal transfer={modal.t} onClose={() => setModal(null)} onDone={done} />}
    </section>
  );
}
