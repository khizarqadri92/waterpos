import { Suspense, lazy, useState } from "react";
import DemoBanner from "./components/DemoBanner.jsx";
import Sidebar from "./components/Sidebar.jsx";
import MobileNav, { useIsPhone } from "./components/MobileNav.jsx";
import { can } from "./format.js";
import Pos from "./screens/Pos.jsx";
import Deliveries from "./screens/Deliveries.jsx";
import Sales from "./screens/Sales.jsx";
import Stock from "./screens/Stock.jsx";
import Reports from "./screens/Reports.jsx";
import RiderApp from "./screens/RiderApp.jsx";
import Customers from "./screens/Customers.jsx";
import Settings from "./screens/Settings.jsx";
import Expenses from "./screens/Expenses.jsx";
import Billing from "./screens/Billing.jsx";
// charts library is large: load the dashboard only when opened
const Dashboard = lazy(() => import("./screens/Dashboard.jsx"));

// Each screen appears only for people with at least one of its permissions
const TABS = [
  { id: "dashboard", label: "Dashboard", icon: "grid", perms: ["dashboard.view"] },
  { id: "pos", label: "Counter", icon: "counter", perms: ["sales.create"] },
  { id: "deliveries", label: "Deliveries", icon: "truck", perms: ["deliveries.view"] },
  { id: "customers", label: "Customers", icon: "users", perms: ["customers.view"] },
  { id: "billing", label: "Khata & bills", icon: "bill", perms: ["billing.view"] },
  { id: "sales", label: "Sales", icon: "receipt", perms: ["sales.view"] },
  { id: "expenses", label: "Expenses", icon: "wallet", perms: ["expenses.view", "expenses.create"] },
  { id: "stock", label: "Stock", icon: "box", perms: ["stock.view"] },
  { id: "reports", label: "Reports", icon: "chart", perms: ["reports.view", "reports.money", "day.close"] },
  { id: "settings", label: "Settings", icon: "settings",
    perms: ["company.manage", "branch.edit_own", "products.manage", "prices.manage", "users.manage", "branches.manage"] },
];

export default function Shell({ user, branch, onSwitchBranch, onBranchRenamed, onLogout }) {
  const tabs = TABS.filter((t) => can(user, ...t.perms));
  // people who see money figures land on the dashboard, counter staff on the counter
  const first = tabs.find((t) => t.id === (can(user, "dashboard.money") ? "dashboard" : "pos")) || tabs[0];
  const [chosen, setTab] = useState(first?.id);
  const tab = tabs.some((t) => t.id === chosen) ? chosen : first?.id;   // access may change while signed in
  // bumps when money or stock changes so other screens refetch when opened
  const [version, setVersion] = useState(0);
  const bump = () => setVersion((v) => v + 1);
  const phone = useIsPhone();

  if (user.role === "RIDER") {
    return <RiderApp user={user} branch={branch} onLogout={onLogout} />;
  }

  return (
    <div className={`shell ${phone ? "shell--phone" : ""}`}>
      <DemoBanner />
      {phone
        ? <MobileNav user={user} branch={branch} tabs={tabs} tab={tab} onTab={setTab} onSwitchBranch={onSwitchBranch} onLogout={onLogout} />
        : <Sidebar user={user} branch={branch} tabs={tabs} tab={tab} onTab={setTab}
                   onSwitchBranch={onSwitchBranch} onLogout={onLogout} />}
      <div className="shell__main">
      {/* The counter stays mounted so a half-built sale survives a look at another tab */}
      {!tabs.length && (
        <main className="page">
          <div className="panel">
            <h1>No access yet</h1>
            <p className="muted">Your account has no screens. Ask the super admin to give you access.</p>
          </div>
        </main>
      )}
      {can(user, "sales.create") && (
        <div className="shell__view" hidden={tab !== "pos"}>
          <Pos user={user} branch={branch} active={tab === "pos"} onSaleSaved={bump} />
        </div>
      )}
      {tab === "dashboard" && (
        <Suspense fallback={<main className="page"><p className="muted">Loading dashboard…</p></main>}>
          <Dashboard user={user} branch={branch} key={`db${version}`} />
        </Suspense>
      )}
      {tab === "deliveries" && <Deliveries user={user} branch={branch} onChanged={bump} />}
      {tab === "customers" && <Customers user={user} branch={branch} key={`c${version}`} onChanged={bump} />}
      {tab === "billing" && <Billing user={user} branch={branch} onChanged={bump} />}
      {tab === "expenses" && <Expenses user={user} branch={branch} onChanged={bump} />}
      {tab === "settings" && <Settings user={user} branch={branch} onBranchRenamed={onBranchRenamed} />}
      {tab === "sales" && <Sales user={user} branch={branch} key={`s${version}`} />}
      {tab === "stock" && <Stock user={user} branch={branch} key={`k${version}`} />}
      {tab === "reports" && <Reports user={user} branch={branch} key={`r${version}`} />}
      </div>
    </div>
  );
}
