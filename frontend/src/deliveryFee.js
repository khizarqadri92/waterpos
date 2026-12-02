// Home delivery charge, worked out the same way as the server does it on delivery:
// a charge per round (delivery) and/or per bottle of water, free from N bottles,
// and a rule for orders where the customer buys a bottle.
import { rs } from "./format.js";

const WATER = ["WATER_RETURNABLE", "WATER_NEW_BOTTLE"];

// bottles of water the customer buys (keeps) in this item
function boughtWater(i) {
  if (i.kind === "WATER_NEW_BOTTLE") return Number(i.qty) || 0;
  if (i.kind === "WATER_RETURNABLE" && i.mode === "SOLD") return Math.max((Number(i.qty) || 0) - (Number(i.empties) || 0), 0);
  return 0;
}

// items: [{ kind, qty, mode?, empties? }]
export function deliveryFee(info, items, waived = false) {
  const water = items.filter((i) => WATER.includes(i.kind)).reduce((a, i) => a + (Number(i.qty) || 0), 0);
  const boughtW = items.reduce((a, i) => a + boughtWater(i), 0);
  const bought = boughtW + items.filter((i) => i.kind === "CONTAINER").reduce((a, i) => a + (Number(i.qty) || 0), 0);
  const out = { bottles: water, bought, rows: [], amount: 0, active: !!info?.active, waived, free: false };
  if (!info?.active) return out;
  if (info.free_from && water >= info.free_from) {
    out.free = true;
    out.rows.push({ label: `Free delivery (${info.free_from}+ bottles)`, amount: 0 });
    return out;
  }
  if (info.new_bottle === "FREE_ORDER" && bought > 0) {
    out.free = true;
    out.rows.push({ label: "Free delivery (bottle bought)", amount: 0 });
    return out;
  }
  const count = info.new_bottle === "FREE_BOTTLES" ? Math.max(water - boughtW, 0) : water;
  const fixed = info.fixed?.active ? Number(info.fixed.price) || 0 : 0;
  const per = info.per_bottle?.active ? Number(info.per_bottle.price) || 0 : 0;
  if (fixed > 0) out.rows.push({ label: "Delivery charge (per round)", amount: fixed });
  if (per > 0 && count > 0) out.rows.push({ label: `Per bottle: ${count} × ${rs(per)}`, amount: per * count });
  if (per > 0 && info.new_bottle === "FREE_BOTTLES" && boughtW > 0) out.rows.push({ label: `${boughtW} bought bottle${boughtW === 1 ? "" : "s"}: no charge`, amount: 0 });
  if (!out.rows.length) out.rows.push({ label: "Delivery charge", amount: 0 });
  out.amount = waived ? 0 : out.rows.reduce((a, r) => a + r.amount, 0);
  return out;
}

export const isFeeLine = (kind) => kind === "SERVICE";
