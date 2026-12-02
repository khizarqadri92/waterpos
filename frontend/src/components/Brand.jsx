import { logoUrl, useCompany } from "../company.js";
import BottleIcon from "./BottleIcon.jsx";

// Company logo (or the bottle mark when there is none)
export function BrandLogo({ size = 36, className = "" }) {
  const c = useCompany();
  const url = logoUrl(c);
  return url
    ? <img className={`brand-logo ${className}`} src={url} alt="" style={{ width: size, height: size }} />
    : <span className={`sidebar__logo ${className}`} style={{ width: size, height: size }}><BottleIcon size={Math.round(size * 0.6)} full={false} /></span>;
}

export function useCompanyName() {
  return useCompany().name || "Water POS";
}
