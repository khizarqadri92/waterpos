// Counter: bottles in the shop and on the riders' vehicles, per bottle size
import { useCompany } from "../company.js";

export default function BottleStrip({ products, vehicles }) {
  const simple = useCompany().rider_stock === "SHOP";
  const containers = products.filter((p) => p.kind === "CONTAINER");
  if (!containers.length) return null;
  const veh = (pid, state) => (vehicles?.items || []).filter((i) => i.product_id === pid && i.state === state).reduce((a, i) => a + Number(i.qty), 0);
  return (
    <div className="bottle-strip" aria-label="Bottles in the shop and on vehicles">
      {containers.map((c) => {
        // the refill of this bottle size (same container, or the same size word such as "19L")
        const size = (n) => (n || "").split(" ")[0].toLowerCase();
        const refills = products.filter((p) => p.kind === "WATER_RETURNABLE");
        const refill = refills.find((p) => p.container_product_id === c.product_id)
          || refills.find((p) => size(p.name) === size(c.name)) || (containers.length === 1 ? refills[0] : null);
        const shopFull = Number(refill?.available_qty ?? 0);
        const shopEmpty = Number(c.available_qty ?? 0);
        const vFull = veh(c.product_id, "FILLED");
        const vEmpty = veh(c.product_id, "EMPTY");
        return (
          <div key={c.product_id} className="bottle-strip__row">
            <strong>{c.name.replace(/ ?bottle$/i, "")}</strong>
            <span className="bottle-strip__grp"><small>In shop</small><b>{shopFull}</b> full · <b>{shopEmpty}</b> empty</span>
            {simple && !vFull && !vEmpty ? <span className="bottle-strip__note bottle-strip__note--ok">Rider deliveries update these at once</span> : null}
            {(!simple || vFull > 0 || vEmpty > 0) && <span className="bottle-strip__grp bottle-strip__veh" title={(vehicles?.riders || []).map((r) => `${r.rider}: ${r.filled} full, ${r.empty} empty`).join("\n")}>
              <small>On vehicles</small><b>{vFull}</b> full · <b>{vEmpty}</b> empty
            </span>}
            {vEmpty > 0 && <span className="bottle-strip__note">{vEmpty} empt{vEmpty === 1 ? "y" : "ies"} to unload</span>}
          </div>
        );
      })}
    </div>
  );
}
