import { useCompany } from "../company.js";

// Demo server only: a strip that says the data resets every night, with the contact for buying
export default function DemoBanner() {
  const demo = useCompany().demo;
  if (!demo) return null;
  return (
    <div className="demo-banner" role="note">
      <strong>Demo system</strong>
      <span>Try everything freely: the data goes back to the start every night.</span>
      {demo.contact && <span className="demo-banner__cta">{demo.contact}</span>}
    </div>
  );
}
