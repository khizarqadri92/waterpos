import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { rs } from "../format.js";
import Modal from "../components/Modal.jsx";
import CustomerSearch from "../components/CustomerSearch.jsx";
import Icon from "../components/Icon.jsx";
import Avatar from "../components/Avatar.jsx";
import WaterProducts from "./WaterProducts.jsx";
import AccessSettings from "./AccessSettings.jsx";
import CompanySettings, { BranchDetails } from "./CompanySettings.jsx";
import DeliverySettings from "./DeliverySettings.jsx";
import { can } from "../format.js";

const ROLES = { OWNER: "Super admin", MANAGER: "Manager", CASHIER: "Cashier", RIDER: "Rider" };

function useLoad(fn) {
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const load = useCallback(() => fn().then((d) => { setData(d); setError(""); }).catch((e) => setError(e.message)), [fn]);
  useEffect(() => { load(); }, [load]);
  return [data, error, load];
}

function SaveButton({ busy, label = "Save" }) {
  return <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : label}</button>;
}

// One helper for every settings form: run an async save, show errors
function useSubmit(fn, onDone) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const submit = async (e) => {
    e?.preventDefault();
    setBusy(true);
    setError("");
    try {
      await fn();
      onDone();
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };
  return { busy, error, submit };
}

// =====================================================================
// USERS
// =====================================================================
function UserModal({ me, existing, branches, onClose, onSaved }) {
  const owner = me.role === "OWNER";
  const roleChoices = owner ? Object.keys(ROLES) : ["MANAGER", "CASHIER", "RIDER"];
  const [f, setF] = useState(existing
    ? { full_name: existing.full_name, phone: existing.phone || "", role: existing.role,
        branch_ids: existing.branch_ids, is_active: existing.is_active }
    : { username: "", password: "", full_name: "", phone: "", role: "CASHIER",
        branch_ids: branches.length === 1 ? [branches[0].branch_id] : [], is_active: true });
  const [newPw, setNewPw] = useState("");
  const [pwDone, setPwDone] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value });
  const toggleBranch = (id) =>
    setF({ ...f, branch_ids: f.branch_ids.includes(id) ? f.branch_ids.filter((b) => b !== id) : [...f.branch_ids, id] });

  const save = useSubmit(async () => {
    const body = { full_name: f.full_name, phone: f.phone || null, role: f.role, branch_ids: f.branch_ids };
    if (existing) await api.updateUser(existing.user_id, { ...body, is_active: f.is_active });
    else await api.createUser({ ...body, username: f.username, password: f.password });
  }, onSaved);

  const [mfaBusy, setMfaBusy] = useState(false);
  const [mfaMsg, setMfaMsg] = useState("");
  async function resetMfa() {
    if (!window.confirm(`Reset two-step sign-in for ${existing.full_name}?`)) return;
    setMfaBusy(true);
    try { await api.resetUserMfa(existing.user_id); setMfaMsg("Reset. They will set it up again."); onSaved(); }
    catch (e) { setMfaMsg(e.message); }
    finally { setMfaBusy(false); }
  }
  const reset = useSubmit(async () => {
    await api.resetPassword(existing.user_id, newPw);
    setNewPw("");
    setPwDone(true);
  }, () => {});

  return (
    <Modal title={existing ? `${existing.full_name} (${existing.username})` : "Add user"} onClose={onClose} wide>
      <form className="form-grid" onSubmit={save.submit}>
        {!existing && (
          <>
            <label className="field"><span>Username (for signing in)</span>
              <input value={f.username} onChange={set("username")} required pattern="[A-Za-z0-9_.]{3,30}"
                     title="3 to 30 letters, numbers, dots or underscores" autoComplete="off" /></label>
            <label className="field"><span>Password (at least 8 characters)</span>
              <input type="password" value={f.password} onChange={set("password")} required minLength={8} autoComplete="new-password" /></label>
          </>
        )}
        <label className="field"><span>Full name</span><input value={f.full_name} onChange={set("full_name")} required minLength={2} /></label>
        <label className="field"><span>Phone</span><input value={f.phone} onChange={set("phone")} inputMode="tel" /></label>
        <label className="field"><span>Type of account</span>
          <select value={f.role} onChange={set("role")}>
            {roleChoices.map((r) => <option key={r} value={r}>{ROLES[r]}</option>)}
          </select>
          <small className="muted field__hint">
            {f.role === "OWNER" ? "Full access to everything, including who can do what."
              : f.role === "RIDER" ? "Uses the phone delivery screen and gets a vehicle."
              : "What they can open and do is set by the super admin under Settings > Access."}
          </small></label>
        {f.role !== "OWNER" && (
          <div className="field field--wide">
            <span>Works in</span>
            <div className="pay__methods">
              {branches.map((b) => (
                <button key={b.branch_id} type="button" aria-pressed={f.branch_ids.includes(b.branch_id)}
                        className={`chip ${f.branch_ids.includes(b.branch_id) ? "is-on" : ""}`}
                        onClick={() => toggleBranch(b.branch_id)}>{b.name}</button>
              ))}
            </div>
            {f.role === "RIDER" && <small className="muted">A rider's vehicle belongs to the first branch chosen.</small>}
          </div>
        )}
        {existing && (
          <label className="check-field field--wide">
            <input type="checkbox" checked={f.is_active} onChange={set("is_active")} disabled={existing.user_id === me.user_id} />
            <span>Can sign in (untick when someone leaves)</span>
          </label>
        )}
        {save.error && <p className="alert alert--error field--wide">{save.error}</p>}
        <div className="field--wide form-actions"><SaveButton busy={save.busy} label={existing ? "Save changes" : "Add user"} /></div>
      </form>

      {existing && existing.user_id !== me.user_id && (
        <form className="panel panel--flat" onSubmit={reset.submit} style={{ marginTop: "1rem" }}>
          <h3>Set a new password</h3>
          <p className="muted">Use this when they forget it. Tell them the new password and ask them to change it.</p>
          <div className="order-line">
            <input type="text" value={newPw} onChange={(e) => { setNewPw(e.target.value); setPwDone(false); }}
                   minLength={8} required placeholder="New password" aria-label="New password" autoComplete="off" />
            <SaveButton busy={reset.busy} label="Set password" />
          </div>
          {reset.error && <p className="alert alert--error">{reset.error}</p>}
          {pwDone && <p className="alert alert--ok">Password changed.</p>}
        </form>
      )}

      {existing && existing.user_id !== me.user_id && existing.mfa_enabled && (
        <div className="panel panel--flat" style={{ marginTop: "1rem" }}>
          <h3>Two-step sign-in is on</h3>
          <p className="muted">Lost phone? Reset it: they sign in with their password and set it up again
            (straight away if the company requires it).</p>
          <div><button type="button" className="btn btn--ghost" disabled={mfaBusy} onClick={resetMfa}>Reset two-step sign-in</button></div>
          {mfaMsg && <p className="alert alert--ok">{mfaMsg}</p>}
        </div>
      )}
    </Modal>
  );
}

function Users({ me }) {
  const [users, error, load] = useLoad(api.users);
  const [branches] = useLoad(api.branches);
  const [modal, setModal] = useState(null);
  const myBranches = (branches || []).filter((b) => b.is_active && (me.role === "OWNER" || me.branches.some((x) => x.branch_id === b.branch_id)));

  return (
    <section className="settings-section">
      <div className="settings-section__head">
        <p className="muted">People who can sign in. Riders get the phone screen for deliveries.</p>
        <button className="btn btn--primary" onClick={() => setModal({})} disabled={!branches}>Add user</button>
      </div>
      {error && <p className="alert alert--error">{error}</p>}
      <div className="table-wrap">
        <table className="table table--click">
          <thead><tr><th>Name</th><th>Username</th><th>Type</th><th>Access</th><th>Branches</th><th>Two-step</th><th>Status</th></tr></thead>
          <tbody>
            {(users || []).map((u) => (
              <tr key={u.user_id} onClick={() => setModal({ user: u })} className={u.is_active ? "" : "is-void"}>
                <td><span className="user-cell"><Avatar name={u.full_name} photoKey={u.photo_key} size={30} />
                  <span><strong>{u.full_name}</strong>{u.user_id === me.user_id && <span className="muted"> (you)</span>}</span></span></td>
                <td>{u.username}</td>
                <td>{ROLES[u.role]}</td>
                <td>{u.profile_name || <span className="muted">none</span>}</td>
                <td>{u.role === "OWNER" ? "All" : u.branch_names}</td>
                <td>{u.mfa_enabled ? <span className="pill pill--clear">On</span> : <span className="muted">Off</span>}</td>
                <td><span className={`pill ${u.is_active ? "pill--clear" : "pill--void"}`}>{u.is_active ? "Active" : "Can't sign in"}</span></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {modal && (
        <UserModal me={me} existing={modal.user} branches={myBranches} onClose={() => setModal(null)}
                   onSaved={() => { setModal(null); load(); }} />
      )}
    </section>
  );
}

// =====================================================================
// PRICES
// =====================================================================
function PriceCell({ list, product, onSaved, owner }) {
  const item = list.prices.find((p) => p.product_id === product.product_id);
  const [price, setPrice] = useState(item ? String(item.unit_price) : "");
  const [deposit, setDeposit] = useState(item?.deposit_amount != null ? String(item.deposit_amount) : "");
  const [state, setState] = useState("");

  async function save() {
    const samePrice = (item ? String(item.unit_price) : "") === price;
    const sameDep = (item?.deposit_amount != null ? String(item.deposit_amount) : "") === deposit;
    if (samePrice && sameDep) return;
    setState("saving");
    try {
      if (price === "" && deposit === "") {
        if (item) await api.removePrice(list.price_list_id, product.product_id);
      } else {
        await api.setPrice({ price_list_id: list.price_list_id, product_id: product.product_id,
                             unit_price: price === "" ? Number(product.base_price) : Number(price),
                             deposit_amount: deposit === "" ? null : Number(deposit) });
      }
      setState("saved");
      onSaved();
    } catch (e) {
      setState(e.message);
    }
  }

  return (
    <td className={`price-cell ${state === "saved" ? "is-saved" : ""}`}>
      <input type="number" min="0" step="any" value={price} placeholder={String(Number(product.base_price))} disabled={!owner}
             onChange={(e) => { setPrice(e.target.value); setState(""); }} onBlur={save} aria-label={`${product.name} price in ${list.name}`} />
      {product.kind === "CONTAINER" && (
        <input type="number" min="0" step="any" value={deposit} placeholder={`dep ${Number(product.default_deposit)}`} disabled={!owner}
               onChange={(e) => { setDeposit(e.target.value); setState(""); }} onBlur={save} aria-label={`${product.name} deposit in ${list.name}`} />
      )}
      {state && state !== "saved" && state !== "saving" && <small className="neg">{state}</small>}
    </td>
  );
}

// Customers on one price list: see them, add, take off
function ListCustomersModal({ list, branch, onClose, onChanged }) {
  const [rows, setRows] = useState(null);
  const [error, setError] = useState("");
  const [msg, setMsg] = useState("");
  const load = useCallback(() => api.priceListCustomers(list.price_list_id).then(setRows).catch((e) => setError(e.message)), [list.price_list_id]);
  useEffect(() => { load(); }, [load]);

  async function attach(c) {
    setError(""); setMsg("");
    if (c.price_list_id === list.price_list_id) { setMsg(`${c.full_name} is already on ${list.name}.`); return; }
    if (c.price_list_id && !window.confirm(`${c.full_name} is on "${c.price_list_name}". Move them to "${list.name}"?`)) return;
    try {
      await api.setCustomersPriceList(list.price_list_id, [c.customer_id]);
      setMsg(`${c.full_name} now gets ${list.name} prices.`);
      load(); onChanged();
    } catch (e) { setError(e.message); }
  }
  async function detach(c) {
    setError(""); setMsg("");
    try {
      await api.setCustomersPriceList(null, [c.customer_id]);
      setMsg(`${c.full_name} is back on normal prices.`);
      load(); onChanged();
    } catch (e) { setError(e.message); }
  }

  return (
    <Modal title={`Customers on ${list.name}`} onClose={onClose} wide>
      <div className="pay">
        <p className="muted">These customers get <strong>{list.name}</strong> prices at the counter and on deliveries.
          Products without a price in this list stay at the normal price.</p>
        <div className="panel panel--flat">
          <h3>Add a customer of {branch.name}</h3>
          <CustomerSearch branchId={branch.branch_id} onPick={attach} />
        </div>
        {msg && <p className="alert alert--ok">{msg}</p>}
        {error && <p className="alert alert--error">{error}</p>}
        <div className="table-wrap">
          <table className="table table--compact">
            <thead><tr><th>Customer</th><th>Phone</th><th>Area</th><th>Branch</th><th></th></tr></thead>
            <tbody>
              {(rows || []).map((c) => (
                <tr key={c.customer_id} className={c.is_active ? "" : "is-void"}>
                  <td><strong>{c.full_name}</strong> <span className="muted">{c.code}</span></td>
                  <td>{c.phone}</td><td>{c.area || ""}</td><td>{c.branch_name}</td>
                  <td className="num"><button className="btn btn--text btn--sm" onClick={() => detach(c)}>Take off list</button></td>
                </tr>
              ))}
              {rows && !rows.length && <tr><td colSpan={5} className="table__empty">No customers on this list yet. Search above to add one.</td></tr>}
              {!rows && <tr><td colSpan={5} className="table__empty">Loading…</td></tr>}
            </tbody>
          </table>
        </div>
      </div>
    </Modal>
  );
}

function RenameListModal({ list, onClose, onDone }) {
  const [name, setName] = useState(list.name);
  const save = useSubmit(async () => { await api.renamePriceList(list.price_list_id, name.trim()); }, onDone);
  return (
    <Modal title="Rename price list" onClose={onClose}>
      <form className="pay" onSubmit={save.submit}>
        <label className="field"><span>Name</span><input value={name} onChange={(e) => setName(e.target.value)} required minLength={2} autoFocus /></label>
        {save.error && <p className="alert alert--error">{save.error}</p>}
        <div className="form-actions"><button type="button" className="btn btn--ghost" onClick={onClose}>Cancel</button><SaveButton busy={save.busy} label="Save" /></div>
      </form>
    </Modal>
  );
}

function DeleteListModal({ list, lists, onClose, onDone }) {
  const [moveTo, setMoveTo] = useState("");
  const others = lists.filter((l) => l.price_list_id !== list.price_list_id);
  const del = useSubmit(async () => {
    await api.deletePriceList(list.price_list_id, moveTo === "" ? null : Number(moveTo));
  }, onDone);
  return (
    <Modal title={`Delete ${list.name}?`} onClose={onClose}>
      <form className="pay" onSubmit={del.submit}>
        <p>The list and its {list.items} special price{list.items === 1 ? "" : "s"} will be deleted. Past sales keep the prices they were sold at.</p>
        {list.customers > 0 ? (
          <label className="field">
            <span>{list.customers} customer{list.customers === 1 ? " uses" : "s use"} this list. Move {list.customers === 1 ? "them" : "them"} to</span>
            <select value={moveTo} onChange={(e) => setMoveTo(e.target.value)}>
              <option value="">Normal prices</option>
              {others.map((l) => <option key={l.price_list_id} value={l.price_list_id}>{l.name}</option>)}
            </select>
          </label>
        ) : <p className="muted">No customers use this list.</p>}
        {list.default_for && <p className="alert alert--warn">It is the default list for {list.default_for}; that branch goes back to normal prices.</p>}
        {del.error && <p className="alert alert--error">{del.error}</p>}
        <div className="form-actions">
          <button type="button" className="btn btn--ghost" onClick={onClose}>Cancel</button>
          <button className="btn btn--danger" disabled={del.busy}>{del.busy ? "Deleting…" : "Delete price list"}</button>
        </div>
      </form>
    </Modal>
  );
}

function Prices({ owner, branch }) {
  const [lists, error, load] = useLoad(api.priceLists);
  const fetchProducts = useCallback(() => api.products(false), []);
  const [products] = useLoad(fetchProducts);
  const [name, setName] = useState("");
  const [modal, setModal] = useState(null);
  const add = useSubmit(async () => { await api.createPriceList(name); setName(""); }, load);
  const sellable = (products || []).filter((p) => p.kind !== "MATERIAL");
  const done = () => { setModal(null); load(); };

  return (
    <section className="settings-section">
      <ol className="howto">
        <li><strong>Make a list</strong><span>e.g. Offices, Wholesale, Schools.</span></li>
        <li><strong>Enter its prices</strong><span>Only the products that differ. An empty box means the normal price.</span></li>
        <li><strong>Attach customers</strong><span>With <em>Customers</em> on the list below, or on the customer's Details page (Price list).</span></li>
        <li><strong>Sell</strong><span>The counter and deliveries use the list automatically. A branch can also have a default list (Branches).</span></li>
      </ol>
      {error && <p className="alert alert--error">{error}</p>}

      <div className="table-wrap">
        <table className="table price-table">
          <thead>
            <tr><th>Product</th><th className="num">Normal price</th>
              {(lists || []).map((l) => (
                <th key={l.price_list_id} className="price-list-head">
                  <strong>{l.name}</strong>
                  <div className="muted small">{l.default_for ? `Default for ${l.default_for}` : `${l.items} special price${l.items === 1 ? "" : "s"}`}</div>
                  <div className="price-list-head__actions">
                    <button type="button" className="btn btn--ghost btn--sm" onClick={() => setModal({ type: "customers", list: l })}>
                      {l.customers} customer{l.customers === 1 ? "" : "s"}
                    </button>
                    {owner && <button type="button" className="icon-btn" title="Rename" aria-label={`Rename ${l.name}`} onClick={() => setModal({ type: "rename", list: l })}>
                      <Icon name="edit" size={15} /></button>}
                    {owner && <button type="button" className="icon-btn icon-btn--danger" title="Delete" aria-label={`Delete ${l.name}`} onClick={() => setModal({ type: "delete", list: l })}>
                      <Icon name="trash" size={15} /></button>}
                  </div>
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {lists && sellable.map((p) => (
              <tr key={p.product_id}>
                <td><strong>{p.name}</strong></td>
                <td className="num">{rs(p.base_price)}{p.kind === "CONTAINER" && <div className="muted small">deposit {rs(p.default_deposit)}</div>}</td>
                {lists.map((l) => <PriceCell key={`${l.price_list_id}-${p.product_id}`} list={l} product={p} onSaved={load} owner={owner} />)}
              </tr>
            ))}
            {lists && !lists.length && <tr><td colSpan={2} className="table__empty">No price lists yet. Everyone pays the normal price.</td></tr>}
          </tbody>
        </table>
      </div>
      {owner && (
        <form className="inline-form" onSubmit={add.submit}>
          <input value={name} onChange={(e) => setName(e.target.value)} placeholder="New price list, e.g. Wholesale" minLength={2} required aria-label="New price list" />
          <SaveButton busy={add.busy} label="Add price list" />
          {add.error && <span className="alert alert--error">{add.error}</span>}
        </form>
      )}

      {modal?.type === "customers" && <ListCustomersModal list={modal.list} branch={branch} onClose={() => { setModal(null); load(); }} onChanged={load} />}
      {modal?.type === "rename" && <RenameListModal list={modal.list} onClose={() => setModal(null)} onDone={done} />}
      {modal?.type === "delete" && <DeleteListModal list={modal.list} lists={lists} onClose={() => setModal(null)} onDone={done} />}
    </section>
  );
}

// =====================================================================
// BRANCHES
// =====================================================================
function BranchModal({ existing, lists, onClose, onSaved }) {
  const [f, setF] = useState(existing
    ? { name: existing.name, address: existing.address || "", phone: existing.phone || "",
        default_price_list_id: existing.default_price_list_id ?? "", is_active: existing.is_active }
    : { code: "", name: "", address: "", phone: "", default_price_list_id: lists[0]?.price_list_id ?? "", is_active: true });
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value });
  const save = useSubmit(async () => {
    const body = { name: f.name, address: f.address || null, phone: f.phone || null,
                   default_price_list_id: f.default_price_list_id === "" ? null : Number(f.default_price_list_id) };
    if (existing) await api.updateBranch(existing.branch_id, { ...body, is_active: f.is_active });
    else await api.createBranch({ ...body, code: f.code.toUpperCase() });
  }, onSaved);

  return (
    <Modal title={existing ? existing.name : "Add branch"} onClose={onClose}>
      <form className="form-grid" onSubmit={save.submit}>
        {!existing && (
          <label className="field"><span>Short code (on invoices)</span>
            <input value={f.code} onChange={set("code")} required pattern="[A-Za-z0-9]{2,8}" placeholder="LHR3" /></label>
        )}
        <label className="field"><span>Name</span><input value={f.name} onChange={set("name")} required minLength={2} /></label>
        <label className="field field--wide"><span>Address</span><input value={f.address} onChange={set("address")} /></label>
        <label className="field"><span>Phone</span><input value={f.phone} onChange={set("phone")} /></label>
        <label className="field"><span>Default price list</span>
          <select value={f.default_price_list_id} onChange={set("default_price_list_id")}>
            <option value="">Normal prices</option>
            {lists.map((l) => <option key={l.price_list_id} value={l.price_list_id}>{l.name}</option>)}
          </select></label>
        {existing && (
          <label className="check-field field--wide">
            <input type="checkbox" checked={f.is_active} onChange={set("is_active")} /><span>Branch is open</span>
          </label>
        )}
        {save.error && <p className="alert alert--error field--wide">{save.error}</p>}
        {!existing && <p className="muted field--wide">After adding, sign out and in again to see the new branch.</p>}
        <div className="field--wide form-actions"><SaveButton busy={save.busy} label={existing ? "Save changes" : "Add branch"} /></div>
      </form>
    </Modal>
  );
}

function Branches({ owner }) {
  const [branches, error, load] = useLoad(api.branches);
  const [lists] = useLoad(api.priceLists);
  const [modal, setModal] = useState(null);
  return (
    <section className="settings-section">
      <div className="settings-section__head">
        <p className="muted">{owner ? "Click a branch to change it." : "You can look but not change branches."}</p>
        {owner && <button className="btn btn--primary" onClick={() => setModal({})} disabled={!lists}>Add branch</button>}
      </div>
      {error && <p className="alert alert--error">{error}</p>}
      <div className="table-wrap">
        <table className={`table ${owner ? "table--click" : ""}`}>
          <thead><tr><th>Code</th><th>Name</th><th>Address</th><th>Phone</th><th>Price list</th><th>Status</th></tr></thead>
          <tbody>
            {(branches || []).map((b) => (
              <tr key={b.branch_id} onClick={owner ? () => setModal({ branch: b }) : undefined} className={b.is_active ? "" : "is-void"}>
                <td>{b.code}</td><td><strong>{b.name}</strong></td><td>{b.address}</td><td>{b.phone}</td>
                <td>{b.price_list_name || "Normal"}</td>
                <td><span className={`pill ${b.is_active ? "pill--clear" : "pill--void"}`}>{b.is_active ? "Open" : "Closed"}</span></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {modal && lists && (
        <BranchModal existing={modal.branch} lists={lists} onClose={() => setModal(null)}
                     onSaved={() => { setModal(null); load(); }} />
      )}
    </section>
  );
}

// =====================================================================
export default function Settings({ user, branch, onBranchRenamed }) {
  const sections = [
    ["company", "Company", can(user, "company.manage")],
    ["branch", "Branch details", can(user, "branch.edit_own", "branches.manage")],
    ["products", "Water products", can(user, "products.manage")],
    ["delivery", "Delivery charges", can(user, "products.manage")],
    ["prices", "Prices", can(user, "prices.manage")],
    ["users", "Users", can(user, "users.manage")],
    ["access", "Access", user.role === "OWNER"],
    ["branches", "Branches", can(user, "branches.manage")],
  ].filter((s) => s[2]);
  const [chosen, setSection] = useState(sections[0]?.[0]);
  const section = sections.some((s) => s[0] === chosen) ? chosen : sections[0]?.[0];
  return (
    <main className="page">
      <header className="page__head"><h1>Settings</h1></header>
      <div className="chips" role="tablist">
        {sections.map(([id, label]) => (
          <button key={id} role="tab" aria-selected={section === id} className={`chip ${section === id ? "is-on" : ""}`}
                  onClick={() => setSection(id)}>{label}</button>
        ))}
      </div>
      {section === "users" && <Users me={user} />}
      {section === "products" && <WaterProducts user={user} branch={branch} />}
      {section === "prices" && <Prices owner={can(user, "prices.manage")} branch={branch} />}
      {section === "branches" && <Branches owner={can(user, "branches.manage")} />}
      {section === "access" && <AccessSettings me={user} />}
      {section === "company" && <CompanySettings />}
      {section === "delivery" && <DeliverySettings branch={branch} canEdit={can(user, "products.manage")} />}
      {section === "branch" && <BranchDetails branch={branch} onRenamed={onBranchRenamed} />}
    </main>
  );
}
