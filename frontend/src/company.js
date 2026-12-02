// Company name and logo, shared by the sign-in page, menu, receipts and bills.
import { useEffect, useState } from "react";
import { api } from "./api.js";
import { applyTheme } from "./theme.js";

let current = { name: "", tagline: "", has_logo: false, logo_version: 0, loaded: false };
const listeners = new Set();

function publish(next) {
  current = { ...current, ...next, loaded: true };
  if (current.name) document.title = current.name;
  if (next.theme) applyTheme(next.theme);
  listeners.forEach((fn) => fn(current));
}

export function refreshCompany() {
  return api.publicCompany().then(publish).catch(() => publish({}));
}

export const companyNow = () => current;

export const logoUrl = (c) => (c.has_logo ? `/api/v1/public/company/logo?v=${c.logo_version}` : null);

export function useCompany() {
  const [c, setC] = useState(current);
  useEffect(() => {
    listeners.add(setC);
    if (!current.loaded) refreshCompany();
    return () => listeners.delete(setC);
  }, []);
  return c;
}
