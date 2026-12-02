import BottleIcon from "./BottleIcon.jsx";

export default function Topbar({ user, branch, tabs, tab, onTab, onSwitchBranch, onLogout }) {
  return (
    <header className="topbar">
      <div className="topbar__brand">
        <BottleIcon size={26} />
        <span>{branch.name}</span>
      </div>
      <nav className="topbar__nav" aria-label="Sections">
        {tabs.map((t) => (
          <button key={t.id} className={t.id === tab ? "is-on" : ""} aria-current={t.id === tab ? "page" : undefined}
                  onClick={() => onTab(t.id)}>
            {t.label}
          </button>
        ))}
      </nav>
      <div className="topbar__user">
        <span>{user.full_name}</span>
        {onSwitchBranch && <button className="link-btn" onClick={onSwitchBranch}>Switch branch</button>}
        <button className="link-btn" onClick={onLogout}>Sign out</button>
      </div>
    </header>
  );
}
