const money = new Intl.NumberFormat("en-PK", { minimumFractionDigits: 0, maximumFractionDigits: 2 });

export const rs = (n) => "Rs " + money.format(Number(n || 0));
export const num = (n) => money.format(Number(n || 0));

export const dateTime = (iso) =>
  new Date(iso).toLocaleString("en-PK", {
    day: "2-digit", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit",
  });

export const timeOnly = (iso) =>
  new Date(iso).toLocaleTimeString("en-PK", { hour: "2-digit", minute: "2-digit" });

// yyyy-mm-dd in local time (for <input type="date"> and API dates)
export function today() {
  const d = new Date();
  return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10);
}

// Account balance: positive = customer owes, negative = advance
export function balanceLabel(balance) {
  const b = Number(balance || 0);
  if (b > 0) return { text: `Owes ${rs(b)}`, tone: "owes" };
  if (b < 0) return { text: `Advance ${rs(-b)}`, tone: "advance" };
  return { text: "Account clear", tone: "clear" };
}

// Permission check: the super admin can do everything; everyone else needs one of the codes
export const can = (user, ...codes) =>
  !!user && (user.role === "OWNER" || codes.some((c) => (user.permissions || []).includes(c)));
export const isSuperAdmin = (user) => user?.role === "OWNER";
