import { useCallback, useEffect, useState } from "react";
import { api } from "../api.js";
import { refreshCompany, useCompany } from "../company.js";
import { rs } from "../format.js";
import BottleIcon from "../components/BottleIcon.jsx";
import Modal from "../components/Modal.jsx";

const UNITS = ["pcs", "pack", "carton", "dozen", "litre"];
const SUGGESTED_CATEGORIES = ["Small bottled water", "Large bottled water", "Accessories", "Refill materials"];

// Save first, then bring the shop's stock count in line with what was typed
async function syncCount(branchId, productId, state, current, wanted, hadStock) {
  if (wanted === "" || wanted == null) return;
  const diff = Number(wanted) - Number(current || 0);
  if (!diff) return;
  await api.adjustStock(branchId, {
    product_id: productId, state, qty: diff, type: hadStock ? "ADJUSTMENT" : "OPENING",
    reason: "Stock count entered in product setup",
  });
}

function Hint({ children }) { return <small className="muted field__hint">{children}</small>; }

// ---------------------------------------------------------------------------
function BottleSizeModal({ size, stock, materials, materialProducts, branch, canEdit, onClose, onSaved }) {
  const isNew = !size;
  const [f, setF] = useState({
    size_label: size?.size_label ?? "",
    refill_price: size?.refill_price ?? "",
    sells_new: size ? !!size.new_bottle_active : true,
    new_bottle_price: size?.new_bottle_price ?? "",
    empty_bottle_price: size?.empty_bottle_price ?? "",
    deposit: size?.deposit ?? "",
    min_stock: size?.min_stock ?? 0,
    is_active: size?.is_active ?? true,
    filled: stock ? String(stock.filled) : "",
    empty: stock ? String(stock.empty) : "",
  });
  const [bom, setBom] = useState(size
    ? materials.filter((m) => m.container_product_id === size.container_product_id)
        .map((m) => ({ material_product_id: m.material_product_id, qty_per_unit: m.qty_per_unit }))
    : []);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value });
  const suggestedNew = (Number(f.refill_price) || 0) + (Number(f.empty_bottle_price) || 0);

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const r = await api.saveBottleSize({
        container_product_id: size?.container_product_id ?? null,
        size_label: f.size_label.trim(),
        refill_price: Number(f.refill_price),
        deposit: Number(f.deposit) || 0,
        empty_bottle_price: Number(f.empty_bottle_price) || 0,
        new_bottle_price: f.sells_new ? Number(f.new_bottle_price === "" ? suggestedNew : f.new_bottle_price) : null,
        min_stock: Number(f.min_stock) || 0,
        is_active: f.is_active,
      });
      const id = r.container_product_id;
      await api.setMaterials(id, bom.filter((b) => b.material_product_id)
        .map((b) => ({ material_product_id: Number(b.material_product_id), qty_per_unit: Number(b.qty_per_unit) || 1 })));
      const had = !!stock && (stock.filled || stock.empty);
      await syncCount(branch.branch_id, id, "FILLED", stock?.filled, f.filled, had);
      await syncCount(branch.branch_id, id, "EMPTY", stock?.empty, f.empty, had);
      onSaved();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title={isNew ? "Add bottle size" : `${size.size_label} bottle`} onClose={onClose} wide>
      <form className="form-grid" onSubmit={submit}>
        <fieldset className="form-grid field--wide" disabled={!canEdit} style={{ border: 0, padding: 0, margin: 0 }}>
          <label className="field">
            <span>Bottle size</span>
            <input value={f.size_label} onChange={set("size_label")} required placeholder="19L" maxLength={20} />
            <Hint>Shown in names: "{f.size_label || "19L"} Refill", "{f.size_label || "19L"} Empty Bottle"</Hint>
          </label>
          <label className="field">
            <span>Refill price</span>
            <input type="number" min="0" step="any" value={f.refill_price} onChange={set("refill_price")} required />
            <Hint>Customer brings an empty and takes a full one</Hint>
          </label>

          <div className="field field--wide product-option">
            <label className="check-field">
              <input type="checkbox" checked={f.sells_new} onChange={set("sells_new")} />
              <span>Sell as <strong>new bottle + water</strong> (customer buys a filled bottle and keeps it)</span>
            </label>
            {f.sells_new && (
              <label className="field">
                <span>New bottle + water price</span>
                <input type="number" min="0" step="any" value={f.new_bottle_price} onChange={set("new_bottle_price")}
                       placeholder={String(suggestedNew)} />
                <Hint>Empty: {rs(suggestedNew)} (refill + empty bottle)</Hint>
              </label>
            )}
          </div>

          <label className="field">
            <span>Empty bottle price</span>
            <input type="number" min="0" step="any" value={f.empty_bottle_price} onChange={set("empty_bottle_price")} />
            <Hint>Selling an empty bottle, or "Sell" when a bottle goes out without an empty</Hint>
          </label>
          <label className="field">
            <span>Bottle deposit</span>
            <input type="number" min="0" step="any" value={f.deposit} onChange={set("deposit")} />
            <Hint>Refundable. Taken when our bottle goes out on deposit</Hint>
          </label>
          <label className="field">
            <span>Minimum filled bottles</span>
            <input type="number" min="0" value={f.min_stock} onChange={set("min_stock")} />
            <Hint>A warning shows when filled stock is at or below this</Hint>
          </label>
          <label className="check-field" style={{ alignSelf: "center" }}>
            <input type="checkbox" checked={f.is_active} onChange={set("is_active")} />
            <span>Active (shown on the counter)</span>
          </label>

          <div className="field field--wide">
            <span>Stock at {branch.name} now</span>
            <div className="form-grid">
              <label className="field"><span className="muted">Filled bottles</span>
                <input type="number" min="0" value={f.filled} onChange={set("filled")} placeholder="0" /></label>
              <label className="field"><span className="muted">Empty bottles</span>
                <input type="number" min="0" value={f.empty} onChange={set("empty")} placeholder="0" /></label>
            </div>
            <Hint>Change these only after counting. The difference is recorded as a stock correction.</Hint>
          </div>

          <div className="field field--wide">
            <span>Used for each refill</span>
            {bom.map((b, i) => (
              <div className="order-line" key={i}>
                <select value={b.material_product_id} aria-label="Material"
                        onChange={(e) => setBom(bom.map((x, j) => (j === i ? { ...x, material_product_id: e.target.value } : x)))}>
                  <option value="">Choose…</option>
                  {materialProducts.map((m) => <option key={m.product_id} value={m.product_id}>{m.name}</option>)}
                </select>
                <input type="number" min="1" value={b.qty_per_unit} aria-label="Quantity per refill"
                       onChange={(e) => setBom(bom.map((x, j) => (j === i ? { ...x, qty_per_unit: e.target.value } : x)))} />
                <button type="button" className="icon-btn" aria-label="Remove" onClick={() => setBom(bom.filter((_, j) => j !== i))}>×</button>
              </div>
            ))}
            {materialProducts.length > 0
              ? <button type="button" className="btn btn--text btn--sm" style={{ justifySelf: "start" }}
                        onClick={() => setBom([...bom, { material_product_id: "", qty_per_unit: 1 }])}>Add cap, seal or label</button>
              : <Hint>Add caps and seals under "Other products" as refill materials to track them here.</Hint>}
          </div>
        </fieldset>

        {error && <p className="alert alert--error field--wide">{error}</p>}
        {canEdit
          ? <div className="field--wide form-actions">
              <button type="button" className="btn btn--ghost" onClick={onClose}>Cancel</button>
              <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : isNew ? "Add bottle size" : "Save changes"}</button>
            </div>
          : <p className="muted field--wide">You do not have permission to change products.</p>}
      </form>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
function ProductModal({ product, stock, categories, branch, canEdit, onClose, onSaved }) {
  const isNew = !product;
  const [f, setF] = useState({
    name: product?.name ?? "",
    kind: product?.kind ?? "RETAIL",
    category: product?.category_name ?? SUGGESTED_CATEGORIES[0],
    price: product?.base_price ?? "",
    unit: product?.unit ?? "pcs",
    min_stock: product?.min_stock ?? 0,
    barcode: product?.barcode ?? "",
    is_active: product?.is_active ?? true,
    count: stock ? String(stock.good) : "",
  });
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value });
  const catNames = [...new Set([...SUGGESTED_CATEGORIES, ...categories.map((c) => c.name)])];

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const r = await api.saveSimpleProduct({
        product_id: product?.product_id ?? null, name: f.name.trim(), kind: f.kind, category: f.category || null,
        price: Number(f.price), unit: f.unit, min_stock: Number(f.min_stock) || 0, is_active: f.is_active,
        barcode: f.barcode || null,
      });
      await syncCount(branch.branch_id, r.product_id, "GOOD", stock?.good, f.count, !!stock?.good);
      onSaved();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title={isNew ? "Add product" : product.name} onClose={onClose} wide>
      <form className="form-grid" onSubmit={submit}>
        <fieldset className="form-grid field--wide" disabled={!canEdit} style={{ border: 0, padding: 0, margin: 0 }}>
          <label className="field field--wide">
            <span>Name</span>
            <input value={f.name} onChange={set("name")} required minLength={2} placeholder="1.5L Bottle, 500ml × 12 carton, Water dispenser…" />
          </label>
          <div className="field field--wide">
            <span>What is it?</span>
            <div className="chips" role="radiogroup" aria-label="Product type">
              <button type="button" role="radio" aria-checked={f.kind === "RETAIL"} className={`chip ${f.kind === "RETAIL" ? "is-on" : ""}`}
                      onClick={() => setF({ ...f, kind: "RETAIL" })}>Sold to customers</button>
              <button type="button" role="radio" aria-checked={f.kind === "MATERIAL"} className={`chip ${f.kind === "MATERIAL" ? "is-on" : ""}`}
                      onClick={() => setF({ ...f, kind: "MATERIAL", category: "Refill materials" })}>Refill material (caps, seals)</button>
            </div>
          </div>
          <label className="field">
            <span>Category</span>
            <input list="product-categories" value={f.category} onChange={set("category")} />
            <datalist id="product-categories">{catNames.map((c) => <option key={c} value={c} />)}</datalist>
          </label>
          <label className="field">
            <span>{f.kind === "MATERIAL" ? "Cost per unit (for reference)" : "Price"}</span>
            <input type="number" min="0" step="any" value={f.price} onChange={set("price")} required />
          </label>
          <label className="field">
            <span>Sold by</span>
            <select value={f.unit} onChange={set("unit")}>
              {[...new Set([...UNITS, f.unit])].map((u) => <option key={u} value={u}>{u}</option>)}
            </select>
          </label>
          <label className="field">
            <span>Minimum stock</span>
            <input type="number" min="0" value={f.min_stock} onChange={set("min_stock")} />
            <Hint>A warning shows when stock is at or below this</Hint>
          </label>
          <label className="field">
            <span>Stock at {branch.name} now</span>
            <input type="number" min="0" value={f.count} onChange={set("count")} placeholder="0" />
            <Hint>Change only after counting</Hint>
          </label>
          <label className="field">
            <span>Barcode (optional)</span>
            <input value={f.barcode} onChange={set("barcode")} />
          </label>
          <label className="check-field field--wide">
            <input type="checkbox" checked={f.is_active} onChange={set("is_active")} />
            <span>Active {f.kind === "RETAIL" ? "(shown on the counter)" : ""}</span>
          </label>
        </fieldset>
        {error && <p className="alert alert--error field--wide">{error}</p>}
        {canEdit
          ? <div className="field--wide form-actions">
              <button type="button" className="btn btn--ghost" onClick={onClose}>Cancel</button>
              <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : isNew ? "Add product" : "Save changes"}</button>
            </div>
          : <p className="muted field--wide">You do not have permission to change products.</p>}
      </form>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
// How rider deliveries move bottles: through the vehicle, or straight from / back to the shop
function RiderStockSetting({ canEdit }) {
  const company = useCompany();
  const [mode, setMode] = useState(null);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  const now = mode || company.rider_stock || "VEHICLE";
  async function pick(m) {
    if (!canEdit || m === now) return;
    setError(""); setMsg("");
    try { await api.setRiderStock(m); await refreshCompany(); setMode(m); setMsg("Saved. It applies to every delivery from now on."); }
    catch (e) { setError(e.message); }
  }
  return (
    <div className="panel">
      <h2>Rider bottles</h2>
      <p className="muted">How full and empty bottles are counted when riders deliver.</p>
      <div className="charge-types" role="radiogroup" aria-label="Rider bottles" style={{ gridTemplateColumns: "repeat(2, minmax(0, 1fr))" }}>
        <button type="button" role="radio" aria-checked={now === "VEHICLE"} disabled={!canEdit}
                className={`charge-type ${now === "VEHICLE" ? "is-on" : ""}`} onClick={() => pick("VEHICLE")}>
          <strong>Load and unload the vehicle</strong>
          <small>Full bottles leave the shop when loaded. Empties from customers stay on the vehicle and enter the shop when unloaded.
            The Counter shows "In shop" and "On vehicles" separately. Most exact.</small>
        </button>
        <button type="button" role="radio" aria-checked={now === "SHOP"} disabled={!canEdit}
                className={`charge-type ${now === "SHOP" ? "is-on" : ""}`} onClick={() => pick("SHOP")}>
          <strong>Simple: straight from the shop</strong>
          <small>No loading needed. Each delivery takes its full bottles from the shop and the empties it brings back count in the shop at once,
            so the Counter changes as soon as the rider presses Delivered.</small>
        </button>
      </div>
      {msg && <p className="alert alert--ok">{msg}</p>}
      {error && <p className="alert alert--error">{error}</p>}
    </div>
  );
}

export default function WaterProducts({ user, branch }) {
  const owner = user.role === "OWNER" || (user.permissions || []).includes("products.manage");
  const [data, setData] = useState(null);
  const [stock, setStock] = useState(new Map());
  const [materials, setMaterials] = useState([]);
  const [cat, setCat] = useState("All");
  const [modal, setModal] = useState(null);
  const [error, setError] = useState("");

  const load = useCallback(() => {
    Promise.all([api.waterProducts(), api.stock(branch.branch_id), api.materials()])
      .then(([d, s, m]) => { setData(d); setStock(new Map(s.map((x) => [x.product_id, x]))); setMaterials(m); setError(""); })
      .catch((e) => setError(e.message));
  }, [branch.branch_id]);
  useEffect(() => { load(); }, [load]);

  if (!data) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;

  const others = data.products;
  const cats = ["All", ...new Set(others.map((p) => p.category_name || "Other"))];
  const shown = cat === "All" ? others : others.filter((p) => (p.category_name || "Other") === cat);
  const materialProducts = others.filter((p) => p.kind === "MATERIAL" && p.is_active);
  const saved = () => { setModal(null); load(); };
  const lowTone = (qty, min) => (min > 0 && qty <= min ? "badge--warn" : "");

  return (
    <section className="settings-section">
      <p className="muted">
        Everything you sell, with normal prices and minimum stock. Special prices for offices or other groups are
        under Prices. {owner ? "" : "You do not have permission to make changes."}
      </p>
      {error && <p className="alert alert--error">{error}</p>}

      <div className="report__head">
        <h2>Returnable bottles</h2>
        {owner && <button className="btn btn--primary" onClick={() => setModal({ type: "size" })}>Add bottle size</button>}
      </div>
      <div className="table-wrap">
        <table className="table table--click">
          <thead>
            <tr>
              <th>Size</th><th className="num">Refill</th><th className="num">New bottle + water</th>
              <th className="num">Empty bottle</th><th className="num">Deposit</th>
              <th className="num">Filled</th><th className="num">Empty</th><th className="num">Min.</th><th>Status</th>
            </tr>
          </thead>
          <tbody>
            {data.bottle_sizes.map((b) => {
              const s = stock.get(b.container_product_id);
              const filled = s?.filled ?? 0;
              return (
                <tr key={b.container_product_id} onClick={() => setModal({ type: "size", size: b })} className={b.is_active ? "" : "is-void"}>
                  <td className="stock-name"><BottleIcon size={18} full={false} /> <strong>{b.size_label}</strong></td>
                  <td className="num">{b.refill_price != null ? rs(b.refill_price) : "–"}</td>
                  <td className="num">{b.new_bottle_active ? rs(b.new_bottle_price) : <span className="muted">not sold</span>}</td>
                  <td className="num">{rs(b.empty_bottle_price)}</td>
                  <td className="num">{rs(b.deposit)}</td>
                  <td className="num"><span className={`badge ${lowTone(filled, b.min_stock)}`}>{filled}</span></td>
                  <td className="num">{s?.empty ?? 0}</td>
                  <td className="num">{b.min_stock || ""}</td>
                  <td><span className={`pill ${b.is_active ? "pill--clear" : "pill--void"}`}>{b.is_active ? "Active" : "Hidden"}</span></td>
                </tr>
              );
            })}
            {!data.bottle_sizes.length && <tr><td colSpan={9} className="table__empty">No bottle sizes yet. Add 19L first.</td></tr>}
          </tbody>
        </table>
      </div>

      <RiderStockSetting canEdit={owner} />

      <div className="report__head" style={{ marginTop: 8 }}>
        <h2>Other products</h2>
        {owner && <button className="btn btn--primary" onClick={() => setModal({ type: "product" })}>Add product</button>}
      </div>
      {cats.length > 2 && (
        <div className="chips" role="tablist" aria-label="Category">
          {cats.map((c) => (
            <button key={c} role="tab" aria-selected={c === cat} className={`chip ${c === cat ? "is-on" : ""}`} onClick={() => setCat(c)}>{c}</button>
          ))}
        </div>
      )}
      <div className="table-wrap">
        <table className="table table--click">
          <thead>
            <tr><th>Product</th><th>Category</th><th className="num">Price</th><th>Sold by</th>
              <th className="num">In stock</th><th className="num">Min.</th><th>Status</th></tr>
          </thead>
          <tbody>
            {shown.map((p) => {
              const qty = stock.get(p.product_id)?.good ?? 0;
              return (
                <tr key={p.product_id} onClick={() => setModal({ type: "product", product: p })} className={p.is_active ? "" : "is-void"}>
                  <td><strong>{p.name}</strong>{p.kind === "MATERIAL" && <span className="muted"> · material</span>}</td>
                  <td>{p.category_name || ""}</td>
                  <td className="num">{rs(p.base_price)}</td>
                  <td>{p.unit}</td>
                  <td className="num"><span className={`badge ${lowTone(qty, p.min_stock)}`}>{qty}</span></td>
                  <td className="num">{p.min_stock || ""}</td>
                  <td><span className={`pill ${p.is_active ? "pill--clear" : "pill--void"}`}>{p.is_active ? "Active" : "Hidden"}</span></td>
                </tr>
              );
            })}
            {!shown.length && <tr><td colSpan={7} className="table__empty">No products here yet.</td></tr>}
          </tbody>
        </table>
      </div>

      {modal?.type === "size" && (
        <BottleSizeModal size={modal.size} stock={modal.size ? stock.get(modal.size.container_product_id) : null}
                         materials={materials} materialProducts={materialProducts} branch={branch} canEdit={owner}
                         onClose={() => setModal(null)} onSaved={saved} />
      )}
      {modal?.type === "product" && (
        <ProductModal product={modal.product} stock={modal.product ? stock.get(modal.product.product_id) : null}
                      categories={data.categories} branch={branch} canEdit={owner}
                      onClose={() => setModal(null)} onSaved={saved} />
      )}
    </section>
  );
}
