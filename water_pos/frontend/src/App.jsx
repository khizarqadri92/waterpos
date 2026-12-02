import { useEffect, useState } from "react";
import { api, loadSession, saveSession, setUnauthorizedHandler } from "./api.js";
import Login from "./screens/Login.jsx";
import BranchPicker, { loadBranchPrefs } from "./screens/BranchPicker.jsx";
import Shell from "./Shell.jsx";

export default function App() {
  const [session, setSession] = useState(loadSession);

  const update = (s) => {
    saveSession(s);
    setSession(s);
  };
  const logout = () => update(null);

  useEffect(() => {
    setUnauthorizedHandler(() => update(null)); // expired token -> back to login
  }, []);

  // Access can change while someone is signed in: refresh it now and every minute
  const signedIn = !!session?.token;
  useEffect(() => {
    if (!signedIn) return;
    const refresh = () => api.me().then((me) => {
      const s = loadSession();
      if (!s) return;
      const user = { ...s.user, ...me };
      // keep this person's sign-in tile (name, photo) up to date
      try {
        const key = "waterpos.recentUsers";
        const list = JSON.parse(localStorage.getItem(key)) || [];
        localStorage.setItem(key, JSON.stringify(list.map((r) => (r.username === user.username
          ? { ...r, full_name: user.full_name, photo_key: user.photo_key || null } : r))));
      } catch { /* storage blocked */ }
      const branch = s.branch && me.branches.find((b) => b.branch_id === s.branch.branch_id)
        ? s.branch : me.branches.length === 1 ? me.branches[0] : null;
      update({ ...s, user, branch });
    }).catch(() => {});
    refresh();
    const t = setInterval(refresh, 60000);
    window.addEventListener("waterpos:refresh-me", refresh);     // after editing my profile
    return () => { clearInterval(t); window.removeEventListener("waterpos:refresh-me", refresh); };
  }, [signedIn]);

  if (!session) {
    return (
      <Login
        onLogin={({ access_token, user }) => {
          // one branch: open it. "Open automatically" ticked: open the last used one.
          const prefs = loadBranchPrefs(user.user_id);
          const last = prefs.auto ? user.branches.find((b) => b.branch_id === prefs.last) : null;
          update({ token: access_token, user, branch: user.branches.length === 1 ? user.branches[0] : last || null });
        }}
      />
    );
  }

  if (!session.branch) {
    return (
      <BranchPicker
        user={session.user}
        onPick={(branch) => update({ ...session, branch })}
        onLogout={logout}
      />
    );
  }

  return (
    <Shell
      user={session.user}
      branch={session.branch}
      onSwitchBranch={session.user.branches.length > 1 ? () => update({ ...session, branch: null }) : null}
      onBranchRenamed={(b) => update({
        ...session,
        branch: { ...session.branch, name: b.name },
        user: { ...session.user, branches: session.user.branches.map((x) => (x.branch_id === b.branch_id ? { ...x, name: b.name } : x)) },
      })}
      onLogout={logout}
    />
  );
}
