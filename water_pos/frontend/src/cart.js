// Pure cart maths. The server recalculates everything; this is for display.

export const isWater = (p) => p.kind === "WATER_RETURNABLE";

export function newLine(product, hasCustomer) {
  return {
    key: product.product_id,
    product,
    qty: 1,
    empties: isWater(product) ? 1 : 0, // default: a straight exchange
    mode: hasCustomer ? "DEPOSIT" : "SOLD",
  };
}

export function lineMath(line) {
  const p = line.product;
  const goods = line.qty * Number(p.unit_price);
  if (!isWater(p)) return { goods, issued: 0, extraBack: 0, deposit: 0, bottle: 0, total: goods };
  const issued = Math.max(line.qty - line.empties, 0);
  const extraBack = Math.max(line.empties - line.qty, 0);
  const deposit = line.mode === "DEPOSIT" ? issued * Number(p.deposit_per_bottle || 0) : 0;
  const bottle = line.mode === "SOLD" ? issued * Number(p.bottle_price || 0) : 0;
  return { goods, issued, extraBack, deposit, bottle, total: goods + deposit + bottle };
}

export function cartTotals(lines, discount = 0) {
  const t = lines.reduce(
    (acc, l) => {
      const m = lineMath(l);
      acc.goods += m.goods + m.bottle;
      acc.deposit += m.deposit;
      acc.out += isWater(l.product) ? l.qty : 0;
      acc.back += l.empties;
      return acc;
    },
    { goods: 0, deposit: 0, out: 0, back: 0 }
  );
  const d = Math.min(Number(discount) || 0, t.goods);
  return { ...t, discount: d, total: t.goods - d + t.deposit };
}

// Problems that would make the server refuse the sale - shown before charging
export function cartProblems(lines, customer) {
  const problems = [];
  for (const l of lines) {
    const m = lineMath(l);
    if (l.qty > Number(l.product.available_qty)) {
      problems.push(`Only ${l.product.available_qty} ${l.product.name} in stock`);
    }
    if (!customer && m.extraBack > 0) problems.push("Select the customer to take back extra bottles");
    if (!customer && m.issued > 0 && l.mode !== "SOLD") problems.push("Deposit and loan need a registered customer");
  }
  return problems;
}

export function toApiLines(lines) {
  return lines.map((l) => {
    const out = { product_id: l.product.product_id, qty: l.qty };
    if (isWater(l.product)) {
      out.empties_returned = l.empties;
      if (l.qty > l.empties) out.issue_mode = l.mode;
    }
    return out;
  });
}
