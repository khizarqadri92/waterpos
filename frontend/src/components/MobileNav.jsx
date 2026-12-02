import { useEffect, useState } from "react";
import Avatar from "./Avatar.jsx";
import { BrandLogo, useCompanyName } from "./Brand.jsx";
import ChangePasswordModal from "./ChangePasswordModal.jsx";
import Icon from "./Icon.jsx";
import MfaModal from "./MfaModal.jsx";
import Modal from "./Modal.jsx";
import ModeSwitch from "./ModeSwitch.jsx";
import LangSwitch from "./LangSwitch.jsx";
import Notifications from "./Notifications.jsx";
import ProfileModal from "./ProfileModal.jsx";
import AboutModal from "./AboutModal.jsx";
import { can } from "../format.js";
import { useInstall } from "../pwa.js";
import { APP_VERSION } from "../version.js";

// phones and small tablets get the app layout: top bar + bottom tabs
export function useIsPhone(max = 760) {
  const q = `(max-width: ${max}px)`;
  const [is, setIs] = useState(() => typeof window !== "undefined" && window.matchMedia?.(q).matches);
  useEffect(() => {
    const m = window.matchMedia(q);
    const f = () => setIs(m.matches);
    m.addEventListener("change", f);
    return () => m.removeEventListener("change", f);
  }, [q]);
  return is;
}

// the four tabs at the bottom, by what the person does most; everything else is under "More"
const PRIORITY = ["dashboard", "pos", "deliveries", "customers", "billing", "sales", "expenses", "stock", "reports", "settings"];
const SHORT = { dashboard: "Home", pos: "Counter", deliveries: "Deliveries", customers: "Customers", billing: "Khata", sales: "Sales",
                expenses: "Expenses", stock: "Stock", reports: "Reports", settings: "Settings" };
const ROLE = { OWNER: "Owner", MANAGER: "Manager", CASHIER: "Cashier" };

export default function MobileNav({ user, branch, tabs, tab, onTab, onSwitchBranch, onLogout }) {
  const company = useCompanyName();
  const install = useInstall();
  const [more, setMore] = useState(false);
  const [modal, setModal] = useState(null);         // profile | pw | mfa
  const counterFirst = !can(user, "dashboard.money");
  const order = counterFirst ? ["pos", "customers", "deliveries", "sales", ...PRIORITY] : PRIORITY;
  const sorted = [...new Set(order)].map((id) => tabs.find((t) => t.id === id)).filter(Boolean);
  const main = sorted.slice(0, 4);
  const rest = sorted.slice(4);
  const inMore = !main.some((t) => t.id === tab);
  const go = (id) => { setMore(false); onTab(id); window.scrollTo({ top: 0 }); };

  return (
    <>
      <header className="m-bar">
        <div className="m-bar__brand">
          <BrandLogo size={34} />
          <div><strong>{company}</strong><span>{branch.name}</span></div>
        </div>
        {(can(user, "deliveries.view") || can(user, "riders.settle")) && (
          <Notifications branchId={branch.branch_id}
                         onOpenDeliveries={tabs.some((t) => t.id === "deliveries") ? () => go("deliveries") : null}
                         onOpenBilling={tabs.some((t) => t.id === "billing") ? () => go("billing") : null} />
        )}
        <button type="button" className="m-bar__me" onClick={() => setMore(true)} aria-label="My account and more">
          <Avatar name={user.full_name} photoKey={user.photo_key} size={36} />
        </button>
      </header>

      <nav className="m-tabs" aria-label="Sections">
        {main.map((t) => (
          <button key={t.id} type="button" className={t.id === tab ? "is-on" : ""} aria-current={t.id === tab ? "page" : undefined} onClick={() => go(t.id)}>
            <span className="m-tabs__icon"><Icon name={t.icon} size={22} /></span>{SHORT[t.id] || t.label}
          </button>
        ))}
        <button type="button" className={inMore || more ? "is-on" : ""} onClick={() => setMore(true)}>
          <span className="m-tabs__icon"><Icon name="menu" size={22} /></span>More
        </button>
      </nav>

      {more && (
        <Modal title="More" onClose={() => setMore(false)}>
          <div className="m-more">
            <div className="m-more__me">
              <Avatar name={user.full_name} photoKey={user.photo_key} size={52} />
              <div><strong>{user.full_name}</strong><span>{user.profile_name || ROLE[user.role] || ""} · {branch.name}</span></div>
            </div>
            {rest.length > 0 && (
              <div className="m-more__grid">
                {rest.map((t) => (
                  <button key={t.id} type="button" className={t.id === tab ? "is-on" : ""} onClick={() => go(t.id)}>
                    <Icon name={t.icon} size={22} /><span>{t.label}</span>
                  </button>
                ))}
              </div>
            )}
            {install.can && <button type="button" className="btn btn--primary" onClick={install.prompt}>Install Water POS on this phone</button>}
            {!install.can && !install.installed && (
              <p className="m-more__hint">{install.ios ? <>Install: Safari <b>Share</b> → <b>Add to Home Screen</b>.</>
                                                       : <>Install: Chrome <b>⋮</b> menu → <b>Install app</b>.</>}</p>
            )}
            <a className="m-more__apk" href="/app/#staff">Download the Android app (.apk)</a>
            <div className="m-more__list">
              <button type="button" onClick={() => setModal("profile")}><Icon name="user" size={20} /><span>My profile and photo</span></button>
              <button type="button" onClick={() => setModal("pw")}><Icon name="key" size={20} /><span>Change password</span></button>
              <button type="button" onClick={() => setModal("mfa")}><Icon name="shield" size={20} /><span>Two-step sign-in</span></button>
              {onSwitchBranch && <button type="button" onClick={() => { setMore(false); onSwitchBranch(); }}><Icon name="swap" size={20} /><span>Switch branch</span></button>}
              <div className="m-more__plain"><ModeSwitch /></div>
              <div className="m-more__plain"><LangSwitch /></div>
              <button type="button" onClick={() => setModal("about")}><Icon name="info" size={20} /><span>About</span></button>
              <button type="button" className="is-danger" onClick={onLogout}><Icon name="logout" size={20} /><span>Sign out</span></button>
            </div>
            <p className="app-version">{APP_VERSION}</p>
          </div>
        </Modal>
      )}
      {modal === "profile" && <ProfileModal onClose={() => setModal(null)} />}
      {modal === "pw" && <ChangePasswordModal onClose={() => setModal(null)} />}
      {modal === "mfa" && <MfaModal user={user} onClose={() => setModal(null)} />}
      {modal === "about" && <AboutModal onClose={() => setModal(null)} />}
    </>
  );
}
