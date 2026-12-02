import { useEffect, useRef, useState } from "react";
import { api } from "../api.js";
import { BrandLogo } from "../components/Brand.jsx";
import Avatar from "../components/Avatar.jsx";
import { useCompany } from "../company.js";
import { APP_VERSION } from "../version.js";
import LangSwitch from "../components/LangSwitch.jsx";
import { PoweredBy } from "../components/AboutModal.jsx";
import { CodeInput, RecoveryCodes, SetupSteps, getDeviceToken, saveDeviceToken } from "../components/Mfa.jsx";

// People who signed in on this computer, newest first (only names, never passwords)
const RECENT_KEY = "waterpos.recentUsers";
const MAX_RECENT = 8;
const ROLE = { OWNER: "Super admin", MANAGER: "Manager", CASHIER: "Cashier", RIDER: "Rider" };

function loadRecent() {
  try { return JSON.parse(localStorage.getItem(RECENT_KEY)) || []; } catch { return []; }
}
function saveRecent(list) {
  try { localStorage.setItem(RECENT_KEY, JSON.stringify(list.slice(0, MAX_RECENT))); } catch { /* storage full or blocked */ }
}

function Clock() {
  const [now, setNow] = useState(new Date());
  useEffect(() => { const t = setInterval(() => setNow(new Date()), 15000); return () => clearInterval(t); }, []);
  return (
    <div className="term__clock">
      <strong>{now.toLocaleTimeString("en-PK", { hour: "numeric", minute: "2-digit" })}</strong>
      <span>{now.toLocaleDateString("en-PK", { weekday: "long", day: "numeric", month: "long" })}</span>
    </div>
  );
}

export default function Login({ onLogin }) {
  const company = useCompany();
  const [recent, setRecent] = useState(loadRecent);
  const [picked, setPicked] = useState(null);            // a recent user, or "other"
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [stage, setStage] = useState(null);             // second step: VERIFY | SETUP | CODES
  const passRef = useRef(null);
  const userRef = useRef(null);

  const other = picked === "other" || recent.length === 0;
  const chosen = other ? null : picked;

  useEffect(() => {
    if (chosen) passRef.current?.focus();
    else if (other) userRef.current?.focus();
  }, [chosen, other]);

  function pick(p) {
    setPicked(p);
    setPassword("");
    setError("");
    if (p === "other") setUsername("");
  }

  function forget(u) {
    const list = recent.filter((r) => r.username !== u.username);
    setRecent(list);
    saveRecent(list);
    setPicked(null);
  }

  async function submit(e, demoUser = null, demoPass = null) {
    e?.preventDefault?.();
    const name = demoUser || (chosen ? chosen.username : username.trim());
    const pw = demoPass || password;
    if (!name || !pw) return;
    setBusy(true);
    setError("");
    try {
      const res = await api.login(name, pw, getDeviceToken(name));
      if (res.mfa_required) setStage({ ...res, type: res.mfa_required, username: name });
      else finish(res);
    } catch (err) {
      setError(err.message);
      setPassword("");
      passRef.current?.focus();
    } finally {
      setBusy(false);
    }
  }

  // signed in (after the password, or after the code)
  function finish(session) {
    const u = session.user;
    saveRecent([{ username: u.username, full_name: u.full_name, photo_key: u.photo_key || null,
                  label: u.role === "OWNER" ? "Super admin" : u.profile_name || ROLE[u.role] },
                ...loadRecent().filter((r) => r.username !== u.username)]);
    if (session.device_token) saveDeviceToken(u.username, session.device_token);
    if (session.recovery_codes) setStage({ type: "CODES", session });
    else onLogin(session);
  }

  function restart(message = "") {
    setStage(null);
    setPassword("");
    setError(message);
  }

  const ready = (chosen || username.trim()) && password && !busy;

  return (
    <main className="term">
      <header className="term__top">
        <div className="term__brand">
          <BrandLogo size={44} className="term__logo" />
          <strong>{company.name || "Water POS"}</strong>
        </div>
        <div className="term__top-end">
          <LangSwitch className="lang-switch--dark" />
          <Clock />
        </div>
      </header>

      {stage && (
        <section className="term__main">
          {stage.type === "VERIFY" && <VerifyStep stage={stage} onDone={finish} onRestart={restart} />}
          {stage.type === "SETUP" && <SetupStep stage={stage} onDone={finish} onRestart={restart} />}
          {stage.type === "CODES" && <CodesStep session={stage.session} companyName={company.name} onContinue={() => onLogin(stage.session)} />}
        </section>
      )}

      {!stage && company.demo && (
        <section className="term__demo" aria-label="Demo sign-ins">
          <h2>Try the demo: tap a role</h2>
          <div className="term__demo-list">
            {company.demo.accounts.map((a) => (
              <button key={a.username} type="button" className="term__demo-item" disabled={busy}
                      onClick={() => submit(null, a.username, a.password)}>
                <strong>{a.role}</strong><span>{a.note}</span>
                <small>{a.username} / {a.password}</small>
              </button>
            ))}
          </div>
          {company.demo.contact && <p className="term__demo-cta">Like it? {company.demo.contact}</p>}
        </section>
      )}

      {!stage && <section className="term__main">
        <h1>{recent.length ? "Who is signing in?" : "Sign in to start your shift"}</h1>
        {!recent.length && <p className="term__sub">After you sign in once, your name appears here so you can just tap it next time.</p>}

        {recent.length > 0 && (
          <div className="term__tiles" role="radiogroup" aria-label="Choose your name">
            {recent.map((r) => {
              const on = chosen?.username === r.username;
              return (
                <button key={r.username} type="button" role="radio" aria-checked={on}
                        className={`term__tile ${on ? "is-on" : ""}`} onClick={() => pick(r)}>
                  <Avatar name={r.full_name} photoKey={r.photo_key} size={60} className="term__avatar" />
                  <span className="term__name">{r.full_name}</span>
                  <span className="term__role">{r.label}</span>
                </button>
              );
            })}
            <button type="button" role="radio" aria-checked={other} className={`term__tile term__tile--other ${other ? "is-on" : ""}`}
                    onClick={() => pick("other")}>
              <span className="term__avatar term__avatar--plus" aria-hidden="true">
                <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round"><path d="M12 5v14M5 12h14" /></svg>
              </span>
              <span className="term__name">Someone else</span>
              <span className="term__role">Type a username</span>
            </button>
          </div>
        )}

        {(chosen || other) && (
          <form className={`term__form ${recent.length ? "" : "term__card"}`} onSubmit={submit}>
            {other && (
              <label className="term__field">
                <span>Username</span>
                <input ref={userRef} value={username} onChange={(e) => setUsername(e.target.value)}
                       autoComplete="username" autoCapitalize="none" spellCheck="false" required />
              </label>
            )}
            <label className="term__field">
              <span>{chosen ? `Password for ${chosen.full_name}` : "Password"}</span>
              <span className="term__row">
                <input ref={passRef} type="password" value={password} onChange={(e) => setPassword(e.target.value)}
                       autoComplete="current-password" required />
                <button className="term__go" disabled={!ready}>{busy ? "Signing in…" : "Sign in"}</button>
              </span>
            </label>
            {error && <p className="term__error" role="alert">{error}</p>}
            {chosen && (
              <button type="button" className="term__link" onClick={() => forget(chosen)}>
                Not {chosen.full_name.split(" ")[0]}? Remove from this computer
              </button>
            )}
          </form>
        )}

        {!chosen && !other && <p className="term__hint">Tap your name to continue.</p>}
      </section>}

      <footer className="term__foot">
        <a className="term__getapp" href="/app/">Get the Android app</a>
        <span>{stage ? "Codes change every 30 seconds. Use the newest one." : recent.length ? "Only people who signed in on this computer before are shown." : "Forgot your password? Ask your manager to reset it."}</span>
        <span>{company.phone ? `Help: ${company.phone} · ` : ""}{APP_VERSION}</span>
        <PoweredBy className="powered-by--dark" />
      </footer>
    </main>
  );
}


// ---------------------------------------------------------------------------
// Second step: code from the authenticator app (or a recovery code)
function VerifyStep({ stage, onDone, onRestart }) {
  const [code, setCode] = useState("");
  const [recovery, setRecovery] = useState(false);
  const [trust, setTrust] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function send(value = code) {
    if (busy || (recovery ? value.replace("-", "").length !== 8 : value.length !== 6)) return;
    setBusy(true);
    setError("");
    try {
      onDone(await api.loginMfa(stage.challenge, value, trust));
    } catch (err) {
      if (/sign in again|expired/i.test(err.message)) onRestart(err.message);
      else { setError(err.message); setCode(""); }
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="term__form term__card" onSubmit={(e) => { e.preventDefault(); send(); }}>
      <div className="term__heading">
        <h1>Enter your code</h1>
        <p>{recovery ? `Type one of the recovery codes you saved, ${stage.full_name}.`
                     : `Open your authenticator app and type the 6-digit code, ${stage.full_name}.`}</p>
      </div>
      <CodeInput value={code} onChange={setCode} recovery={recovery} onComplete={(v) => send(v)} className="term__code" />
      <label className="term__check">
        <input type="checkbox" checked={trust} onChange={(e) => setTrust(e.target.checked)} />
        Trust this computer for 30 days (no code needed here)
      </label>
      {error && <p className="term__error" role="alert">{error}</p>}
      <button className="term__go term__go--wide" disabled={busy}>{busy ? "Checking…" : "Verify and sign in"}</button>
      <div className="term__links">
        <button type="button" className="term__link" onClick={() => { setRecovery(!recovery); setCode(""); setError(""); }}>
          {recovery ? "Use the code from the app instead" : "Lost your phone? Use a recovery code"}
        </button>
        <button type="button" className="term__link" onClick={() => onRestart()}>Back</button>
      </div>
    </form>
  );
}

// First sign-in after the company turned two-step sign-in on for this person
function SetupStep({ stage, onDone, onRestart }) {
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function send(value = code) {
    if (busy || value.length !== 6) return;
    setBusy(true);
    setError("");
    try {
      onDone(await api.loginMfa(stage.challenge, value, false));
    } catch (err) {
      if (/sign in again|expired/i.test(err.message)) onRestart(err.message);
      else { setError(err.message.replace("That code is not right.", "That code is not right. Check the time on your phone and use the newest code.")); setCode(""); }
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="term__form term__card term__card--wide" onSubmit={(e) => { e.preventDefault(); send(); }}>
      <div className="term__heading">
        <h1>Set up two-step sign-in</h1>
        <p>Your company asks for a code from your phone when you sign in. It takes about a minute.</p>
      </div>
      <SetupSteps setup={stage}>
        <span className="term__row">
          <CodeInput value={code} onChange={setCode} onComplete={(v) => send(v)} autoFocus={false} className="term__code" />
          <button className="term__go" disabled={busy || code.length !== 6}>{busy ? "Checking…" : "Turn on"}</button>
        </span>
      </SetupSteps>
      {error && <p className="term__error" role="alert">{error}</p>}
      <button type="button" className="term__link" onClick={() => onRestart()}>Back</button>
    </form>
  );
}

function CodesStep({ session, companyName, onContinue }) {
  const [saved, setSaved] = useState(false);
  return (
    <div className="term__form term__card term__card--wide">
      <div className="term__heading">
        <h1>Save your recovery codes</h1>
        <p>If you lose your phone, each of these codes lets you sign in once. Keep them somewhere safe, not on the phone.</p>
      </div>
      <RecoveryCodes codes={session.recovery_codes} companyName={companyName} username={session.user.username} />
      <label className="term__check">
        <input type="checkbox" checked={saved} onChange={(e) => setSaved(e.target.checked)} />
        I have saved these codes
      </label>
      <button type="button" className="term__go term__go--wide" disabled={!saved} onClick={onContinue}>Continue</button>
    </div>
  );
}
