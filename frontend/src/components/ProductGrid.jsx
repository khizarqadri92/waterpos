import { useMemo, useState } from "react";
import { rs } from "../format.js";
import BottleIcon from "./BottleIcon.jsx";
import Icon from "./Icon.jsx";

const FILLED_KINDS = ["WATER_RETURNABLE", "WATER_NEW_BOTTLE"];

function stockBadge(p) {
  const n = Number(p.available_qty);
  const min = Number(p.min_stock) || 0;
  if (n <= 0) return { tone: "bad", text: "Out of stock" };
  if (min > 0 ? n <= min : n <= 10) return { tone: "warn", text: `${n} left` };
  const what = FILLED_KINDS.includes(p.kind) ? "filled" : p.kind === "CONTAINER" ? "empty" : "";
  return { tone: "ok", text: `${n}${what ? ` ${what}` : ""} in stock` };
}

export default function ProductGrid({ products: allProducts, onAdd, loading, inCart = {} }) {
  const products = allProducts.filter((p) => p.kind !== "SERVICE");   // e.g. delivery charge: added automatically
  const categories = useMemo(() => ["All", ...new Set(products.map((p) => p.category_name || "Other"))], [products]);
  const [cat, setCat] = useState("All");
  const shown = cat === "All" ? products : products.filter((p) => (p.category_name || "Other") === cat);

  return (
    <section className="catalog" aria-label="Products">
      <div className="chips" role="tablist" aria-label="Category">
        {categories.map((c) => (
          <button key={c} role="tab" aria-selected={c === cat} className={`chip ${c === cat ? "is-on" : ""}`}
                  onClick={() => setCat(c)}>{c}</button>
        ))}
      </div>

      {loading && !products.length && <p className="muted">Loading products…</p>}

      <div className="tiles">
        {shown.map((p) => {
          const badge = stockBadge(p);
          const qty = inCart[p.product_id];
          return (
            <button key={p.product_id} className={`tile ${qty ? "is-in" : ""}`} onClick={() => onAdd(p)}
                    disabled={badge.tone === "bad"} aria-label={`Add ${p.name}${qty ? `, ${qty} in sale` : ""}`}>
              <span className={`tile__icon ${FILLED_KINDS.includes(p.kind) ? "tile__icon--accent" : ""}`}>
                {(FILLED_KINDS.includes(p.kind) || p.kind === "CONTAINER") && <BottleIcon size={22} full={false} />}
                {!FILLED_KINDS.includes(p.kind) && p.kind !== "CONTAINER" && <Icon name="box" size={20} />}
              </span>
              {qty > 0 && <span className="tile__qty">{qty}</span>}
              <span className="tile__name">{p.name}</span>
              <span className="tile__price">{rs(p.unit_price)}</span>
              <span className={`badge badge--${badge.tone}`}>{badge.text}</span>
            </button>
          );
        })}
      </div>
    </section>
  );
}
