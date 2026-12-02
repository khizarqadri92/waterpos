import { useState } from "react";
import { BrandLogo, useCompanyName } from "./Brand.jsx";
import ChangePasswordModal from "./ChangePasswordModal.jsx";
import MfaModal from "./MfaModal.jsx";
import ProfileModal from "./ProfileModal.jsx";
import AboutModal from "./AboutModal.jsx";
import Avatar from "./Avatar.jsx";
import ModeSwitch from "./ModeSwitch.jsx";
import LangSwitch from "./LangSwitch.jsx";
import Notifications from "./Notifications.jsx";
import { can } from "../format.js";
import { APP_VERSION } from "../version.js";
import Icon from "./Icon.jsx";

const ROLE = { OWNER: "Owner", MANAGER: "Manager", CASHIER: "Cashier", RIDER: "Rider" };

export default function Sidebar({ user, branch, tabs, tab, onTab, onSwitchBranch, onLogout }) {
  const [pw, setPw] = useState(false);
  const [mfa, setMfa] = useState(false);
  const [profile, setProfile] = useState(false);
  const [about, setAbout] = useState(false);
  const companyName = useCompanyName();
  return (
    <aside className="sidebar">
      <div className="sidebar__brand">
        <BrandLogo size={36} />
        <span className="sidebar__brand-text">
          <strong title={companyName}>{companyName}</strong>
          <span>{branch.name}</span>
        </span>
        {(can(user, "deliveries.view") || can(user, "riders.settle")) && (
          <Notifications branchId={branch.branch_id}
                         onOpenDeliveries={tabs.some((t) => t.id === "deliveries") ? () => onTab("deliveries") : null}
                         onOpenBilling={tabs.some((t) => t.id === "billing") ? () => onTab("billing") : null} />
        )}
      </div>

      <nav className="sidebar__nav" aria-label="Sections">
        {tabs.map((t) => (
          <button key={t.id} className={`nav-item ${t.id === tab ? "is-on" : ""}`}
                  aria-current={t.id === tab ? "page" : undefined} onClick={() => onTab(t.id)}>
            <Icon name={t.icon} />
            <span>{t.label}</span>
          </button>
        ))}
      </nav>

      <div className="sidebar__user">
        <ModeSwitch />
        <LangSwitch />
        <button type="button" className="sidebar__me" onClick={() => setProfile(true)} title="My profile">
          <Avatar name={user.full_name} photoKey={user.photo_key} size={40} />
          <span className="sidebar__me-text">
            <strong>{user.full_name}</strong>
            <span>{user.role === "OWNER" ? "Super admin" : user.profile_name || ROLE[user.role]}</span>
          </span>
        </button>
        <div className="sidebar__actions">
          <button className="nav-item nav-item--small" onClick={() => setProfile(true)}><Icon name="user" size={16} /><span>My profile</span></button>
          <button className="nav-item nav-item--small" onClick={() => setPw(true)}><Icon name="key" size={16} /><span>Change password</span></button>
          <button className="nav-item nav-item--small" onClick={() => setMfa(true)}><Icon name="shield" size={16} /><span>Two-step sign-in</span></button>
          {onSwitchBranch && (
            <button className="nav-item nav-item--small" onClick={onSwitchBranch}><Icon name="swap" size={16} /><span>Switch branch</span></button>
          )}
          <button className="nav-item nav-item--small" onClick={() => setAbout(true)}><Icon name="info" size={16} /><span>About</span></button>
          <button className="nav-item nav-item--small" onClick={onLogout}><Icon name="logout" size={16} /><span>Sign out</span></button>
        </div>
      </div>
      <p className="app-version">{APP_VERSION}</p>
      {pw && <ChangePasswordModal onClose={() => setPw(false)} />}
      {mfa && <MfaModal user={user} onClose={() => setMfa(false)} />}
      {profile && <ProfileModal onClose={() => setProfile(false)} />}
      {about && <AboutModal onClose={() => setAbout(false)} />}
    </aside>
  );
}
