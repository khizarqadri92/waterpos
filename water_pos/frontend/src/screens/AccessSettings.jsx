import { useCallback, useEffect, useMemo, useState } from "react";
import { api } from "../api.js";
import Modal from "../components/Modal.jsx";

// Permissions grouped by screen, in catalogue order
function groupByModule(permissions) {
  const groups = [];
  for (const p of permissions) {
    let g = groups.find((x) => x.module === p.module);
    if (!g) groups.push((g = { module: p.module, items: [] }));
    g.items.push(p);
  }
  return groups;
}

// ---------------------------------------------------------------------------
// A profile: name + the set of permissions
function ProfileModal({ profile, groups, onClose, onSaved }) {
  const [name, setName] = useState(profile?.name ?? "");
  const [description, setDescription] = useState(profile?.description ?? "");
  const [set, setSet] = useState(new Set(profile?.permissions ?? []));
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const toggle = (code) => setSet((s) => { const n = new Set(s); n.has(code) ? n.delete(code) : n.add(code); return n; });
  const toggleGroup = (g, on) => setSet((s) => {
    const n = new Set(s);
    g.items.forEach((p) => (on ? n.add(p.code) : n.delete(p.code)));
    return n;
  });

  async function save(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      await api.saveAccessProfile({ profile_id: profile?.profile_id ?? null, name, description: description || null,
                                    permissions: [...set] });
      onSaved();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title={profile ? `Profile: ${profile.name}` : "New access profile"} onClose={onClose} wide>
      <form className="pay" onSubmit={save}>
        <div className="form-grid">
          <label className="field"><span>Profile name</span>
            <input value={name} onChange={(e) => setName(e.target.value)} required minLength={2} placeholder="Accountant, Supervisor…" /></label>
          <label className="field"><span>Description</span>
            <input value={description} onChange={(e) => setDescription(e.target.value)} /></label>
        </div>
        <p className="muted">{set.size} permission{set.size === 1 ? "" : "s"} selected. Everyone with this profile gets these.</p>
        <div className="perm-grid">
          {groups.map((g) => {
            const on = g.items.filter((p) => set.has(p.code)).length;
            return (
              <fieldset key={g.module} className="perm-group">
                <legend>
                  <label className="check-field">
                    <input type="checkbox" checked={on === g.items.length} ref={(el) => el && (el.indeterminate = on > 0 && on < g.items.length)}
                           onChange={(e) => toggleGroup(g, e.target.checked)} />
                    <strong>{g.module}</strong>
                  </label>
                </legend>
                {g.items.map((p) => (
                  <label key={p.code} className="check-field perm-item" title={p.description || undefined}>
                    <input type="checkbox" checked={set.has(p.code)} onChange={() => toggle(p.code)} />
                    <span>{p.label}{p.description && <small className="muted"> · {p.description}</small>}</span>
                  </label>
                ))}
              </fieldset>
            );
          })}
        </div>
        {error && <p className="alert alert--error">{error}</p>}
        <div className="form-actions">
          <button type="button" className="btn btn--ghost" onClick={onClose}>Cancel</button>
          <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save profile"}</button>
        </div>
      </form>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
// One person: profile + individual changes (allow extra / take away)
const STATE = { DEFAULT: "", ALLOW: "allow", DENY: "deny" };

function UserAccessModal({ person, profiles, groups, onClose, onSaved }) {
  const [profileId, setProfileId] = useState(person.profile_id ?? "");
  const [over, setOver] = useState(() => {
    const m = {};
    person.extra.forEach((c) => (m[c] = STATE.ALLOW));
    person.removed.forEach((c) => (m[c] = STATE.DENY));
    return m;
  });
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const profile = profiles.find((p) => p.profile_id === Number(profileId));
  const fromProfile = new Set(profile?.permissions ?? []);
  const effective = (code) => (over[code] === STATE.ALLOW ? true : over[code] === STATE.DENY ? false : fromProfile.has(code));
  const total = groups.reduce((a, g) => a + g.items.filter((p) => effective(p.code)).length, 0);
  const changes = Object.values(over).filter(Boolean).length;

  async function save() {
    setBusy(true);
    setError("");
    try {
      await api.setUserAccess(person.user_id, {
        profile_id: profileId === "" ? null : Number(profileId),
        extra: Object.keys(over).filter((c) => over[c] === STATE.ALLOW && !fromProfile.has(c)),
        removed: Object.keys(over).filter((c) => over[c] === STATE.DENY && fromProfile.has(c)),
      });
      onSaved();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <Modal title={`Access: ${person.full_name}`} onClose={onClose} wide
           footer={<>
             <button className="btn btn--ghost" onClick={onClose}>Cancel</button>
             <button className="btn btn--primary" onClick={save} disabled={busy}>{busy ? "Saving…" : "Save access"}</button>
           </>}>
      <div className="pay">
        <label className="field">
          <span>Access profile</span>
          <select value={profileId} onChange={(e) => setProfileId(e.target.value)}>
            <option value="">No profile (only the individual permissions below)</option>
            {profiles.map((p) => <option key={p.profile_id} value={p.profile_id}>{p.name}</option>)}
          </select>
        </label>
        <p className="muted">
          {total} permission{total === 1 ? "" : "s"} in total
          {changes ? `, ${changes} individual change${changes === 1 ? "" : "s"} from the profile` : ""}.
          Use "Allow" or "Take away" only for exceptions; changes apply within a minute, without signing in again.
        </p>
        <div className="perm-grid">
          {groups.map((g) => (
            <fieldset key={g.module} className="perm-group">
              <legend><strong>{g.module}</strong></legend>
              {g.items.map((p) => {
                const on = effective(p.code);
                return (
                  <div key={p.code} className={`perm-row ${on ? "is-on" : ""}`}>
                    <span className="perm-row__mark" aria-hidden="true">{on ? "✓" : "–"}</span>
                    <span className="perm-row__label">{p.label}
                      <small className="muted">{fromProfile.has(p.code) ? " · in profile" : ""}</small></span>
                    <select aria-label={`${p.label}: exception`} value={over[p.code] || ""}
                            onChange={(e) => setOver({ ...over, [p.code]: e.target.value })}
                            className={over[p.code] ? "is-changed" : ""}>
                      <option value="">As profile</option>
                      <option value="allow">Allow</option>
                      <option value="deny">Take away</option>
                    </select>
                  </div>
                );
              })}
            </fieldset>
          ))}
        </div>
        {error && <p className="alert alert--error">{error}</p>}
      </div>
    </Modal>
  );
}

// ---------------------------------------------------------------------------
export default function AccessSettings() {
  const [data, setData] = useState(null);
  const [view, setView] = useState("people");
  const [modal, setModal] = useState(null);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  const load = useCallback(() => api.access().then((d) => { setData(d); setError(""); }).catch((e) => setError(e.message)), []);
  useEffect(() => { load(); }, [load]);
  const groups = useMemo(() => (data ? groupByModule(data.permissions) : []), [data]);
  const done = (msg) => { setModal(null); setMessage(msg); load(); };

  async function remove(p) {
    if (!window.confirm(`Delete the profile "${p.name}"?`)) return;
    try {
      await api.deleteAccessProfile(p.profile_id);
      done(`Profile ${p.name} deleted`);
    } catch (e) {
      setError(e.message);
    }
  }

  if (!data) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;
  const total = data.permissions.length;

  return (
    <section className="settings-section">
      <p className="muted">
        Decide who can open each screen and what they can do there. Give people an <strong>access profile</strong> (a set of
        permissions), then add or take away single permissions for exceptions. Only the super admin sees this page.
      </p>
      <div className="chips" role="tablist">
        <button role="tab" aria-selected={view === "people"} className={`chip ${view === "people" ? "is-on" : ""}`} onClick={() => setView("people")}>People</button>
        <button role="tab" aria-selected={view === "profiles"} className={`chip ${view === "profiles" ? "is-on" : ""}`} onClick={() => setView("profiles")}>Profiles</button>
        <button role="tab" aria-selected={view === "security"} className={`chip ${view === "security" ? "is-on" : ""}`} onClick={() => setView("security")}>Security</button>
      </div>
      {message && <p className="alert alert--ok">{message}</p>}
      {error && <p className="alert alert--error">{error}</p>}

      {view === "people" && (
        <div className="table-wrap">
          <table className="table table--click">
            <thead><tr><th>Name</th><th>Username</th><th>Profile</th><th>Exceptions</th><th className="num">Permissions</th><th>Status</th></tr></thead>
            <tbody>
              {data.users.map((u) => {
                const exceptions = u.extra.length + u.removed.length;
                return (
                  <tr key={u.user_id} onClick={u.is_superadmin ? undefined : () => setModal({ type: "user", person: u })}
                      className={u.is_active ? "" : "is-void"} style={u.is_superadmin ? { cursor: "default" } : undefined}>
                    <td><strong>{u.full_name}</strong></td>
                    <td>{u.username}</td>
                    <td>{u.is_superadmin ? <span className="pill pill--bottles">Super admin</span> : u.profile_name || <span className="muted">none</span>}</td>
                    <td>{exceptions ? `${u.extra.length ? `+${u.extra.length}` : ""}${u.extra.length && u.removed.length ? " / " : ""}${u.removed.length ? `−${u.removed.length}` : ""}` : ""}</td>
                    <td className="num">{u.is_superadmin ? "All" : `${u.effective.length} of ${total}`}</td>
                    <td><span className={`pill ${u.is_active ? "pill--clear" : "pill--void"}`}>{u.is_active ? "Active" : "Can't sign in"}</span></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}

      {view === "profiles" && (
        <>
          <div className="report__head">
            <span className="muted">{data.profiles.length} profiles</span>
            <button className="btn btn--primary" onClick={() => setModal({ type: "profile" })}>New profile</button>
          </div>
          <div className="profile-cards">
            {data.profiles.map((p) => (
              <article key={p.profile_id} className="panel profile-card">
                <header>
                  <h3>{p.name}</h3>
                  <span className="muted">{p.users} {p.users === 1 ? "person" : "people"} · {p.permissions.length} of {total} permissions</span>
                </header>
                {p.description && <p className="muted">{p.description}</p>}
                <p className="profile-card__modules">
                  {groups.filter((g) => g.items.some((i) => p.permissions.includes(i.code))).map((g) => g.module).join(", ") || "No screens"}
                </p>
                <div className="form-actions" style={{ justifyContent: "flex-start" }}>
                  <button className="btn btn--ghost btn--sm" onClick={() => setModal({ type: "profile", profile: p })}>Edit</button>
                  <button className="btn btn--ghost btn--sm" onClick={() => setModal({ type: "profile", profile: { ...p, profile_id: null, name: `${p.name} copy` } })}>Copy</button>
                  {p.users === 0 && <button className="btn btn--text btn--sm" onClick={() => remove(p)}>Delete</button>}
                </div>
              </article>
            ))}
          </div>
        </>
      )}

      {view === "security" && <SecurityPolicy />}

      {modal?.type === "profile" && (
        <ProfileModal profile={modal.profile} groups={groups} onClose={() => setModal(null)}
                      onSaved={() => done("Profile saved. People with it get the change within a minute.")} />
      )}
      {modal?.type === "user" && (
        <UserAccessModal person={modal.person} profiles={data.profiles} groups={groups} onClose={() => setModal(null)}
                         onSaved={() => done(`Access for ${modal.person.full_name} saved.`)} />
      )}
    </section>
  );
}


// ---------------------------------------------------------------------------
const POLICIES = [
  ["OFF", "Not required", "People can still turn it on for themselves (menu › Two-step sign-in)."],
  ["ADMINS", "Super admins and managers of users, branches or company", "Recommended: protects the accounts that can change the most."],
  ["STAFF", "Everyone except riders", "Counter staff and managers. Riders sign in on phones without a code."],
  ["ALL", "Everyone, including riders", "Riders need the authenticator app on their phone too."],
];

function SecurityPolicy() {
  const [policy, setPolicy] = useState(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  useEffect(() => { api.security().then((s) => setPolicy(s.mfa_policy)).catch((e) => setError(e.message)); }, []);

  async function choose(p) {
    setBusy(true); setMsg(""); setError("");
    try {
      await api.setMfaPolicy(p);
      setPolicy(p);
      setMsg(p === "OFF" ? "Two-step sign-in is no longer required." : "Saved. People covered by this set it up the next time they sign in.");
    } catch (e) { setError(e.message); } finally { setBusy(false); }
  }

  if (!policy) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;
  return (
    <div className="panel" style={{ gap: 14 }}>
      <div>
        <h3>Two-step sign-in (authenticator app)</h3>
        <p className="muted">After the password, a 6-digit code from Google or Microsoft Authenticator is needed.
          A computer can be trusted for 30 days. Who must use it?</p>
      </div>
      <div className="policy-list" role="radiogroup" aria-label="Who must use two-step sign-in">
        {POLICIES.map(([id, label, note]) => (
          <label key={id} className={`policy-option ${policy === id ? "is-on" : ""}`}>
            <input type="radio" name="mfa-policy" checked={policy === id} disabled={busy} onChange={() => choose(id)} />
            <span><strong>{label}</strong><small>{note}</small></span>
          </label>
        ))}
      </div>
      {msg && <p className="alert alert--ok">{msg}</p>}
      {error && <p className="alert alert--error">{error}</p>}
      <p className="muted">Turn it on for your own account first (menu › Two-step sign-in) so you know how it works.
        If someone loses their phone, reset it under Settings › Users.</p>
    </div>
  );
}
