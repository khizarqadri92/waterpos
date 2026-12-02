import { useEffect, useState } from "react";
import { api } from "../api.js";
import { useCompany } from "../company.js";
import Modal from "./Modal.jsx";
import { CodeInput, RecoveryCodes, SetupSteps, forgetDeviceToken } from "./Mfa.jsx";

const when = (d) => new Date(d).toLocaleDateString("en-PK", { day: "numeric", month: "long", year: "numeric" });

// "My two-step sign-in": set up, see status, new recovery codes, turn off
export default function MfaModal({ user, onClose }) {
  const company = useCompany();
  const [status, setStatus] = useState(null);
  const [mode, setMode] = useState(null);        // setup | codes | disable | newcodes
  const [setup, setSetup] = useState(null);
  const [codes, setCodes] = useState(null);
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  const load = () => api.mfaStatus().then(setStatus).catch((e) => setError(e.message));
  useEffect(() => { load(); }, []);

  async function run(fn) {
    setBusy(true);
    setError("");
    try { await fn(); } catch (e) { setError(e.message); setCode(""); } finally { setBusy(false); }
  }

  const begin = () => run(async () => { setSetup(await api.mfaSetup()); setMode("setup"); setCode(""); });
  const confirm = (v = code) => v.length === 6 && run(async () => {
    const r = await api.mfaConfirm(v);
    setCodes(r.recovery_codes); setMode("codes"); await load();
  });
  const disable = () => run(async () => {
    await api.mfaDisable(code);
    forgetDeviceToken(user.username);
    setMode(null); setCode(""); setMessage("Two-step sign-in is off."); await load();
  });
  const newCodes = () => run(async () => {
    const r = await api.mfaRecoveryCodes(code);
    setCodes(r.recovery_codes); setMode("codes"); setCode(""); await load();
  });
  const forget = () => run(async () => {
    const r = await api.mfaForgetDevices();
    forgetDeviceToken(user.username);
    setMessage(`${r.forgotten} trusted computer${r.forgotten === 1 ? "" : "s"} forgotten. A code will be asked everywhere again.`);
    await load();
  });

  return (
    <Modal title="Two-step sign-in" onClose={busy ? null : onClose} wide>
      <div className="pay">
        {!status && !error && <p className="muted">Loading…</p>}
        {message && <p className="alert alert--ok">{message}</p>}

        {status && !mode && (
          status.enabled ? (
            <>
              <p className="mfa-state mfa-state--on">On since {when(status.confirmed_at)}</p>
              <p className="muted">When you sign in, the app on your phone gives you a 6-digit code.
                {status.required && " Your company requires it for your account."}</p>
              <dl className="figures">
                <div><dt>Recovery codes left</dt><dd className={status.recovery_left <= 2 ? "tone-owes" : ""}>{status.recovery_left} of 8</dd></div>
                <div><dt>Trusted computers</dt><dd>{status.trusted_devices}</dd></div>
              </dl>
              <div className="form-actions" style={{ justifyContent: "flex-start", flexWrap: "wrap" }}>
                <button className="btn btn--ghost" onClick={() => { setMode("newcodes"); setCode(""); setMessage(""); }}>New recovery codes</button>
                {status.trusted_devices > 0 && <button className="btn btn--ghost" disabled={busy} onClick={forget}>Forget trusted computers</button>}
                {!status.required && <button className="btn btn--text" onClick={() => { setMode("disable"); setCode(""); setMessage(""); }}>Turn off</button>}
              </div>
            </>
          ) : (
            <>
              <p className="mfa-state">Off</p>
              <p>Protect your account: after your password, you also type a code from your phone.
                Someone who learns your password still cannot sign in.</p>
              {status.required && <p className="alert alert--warn">Your company requires this. You will be asked to set it up when you next sign in.</p>}
              <div><button className="btn btn--primary" disabled={busy} onClick={begin}>Set up two-step sign-in</button></div>
            </>
          )
        )}

        {mode === "setup" && setup && (
          <form onSubmit={(e) => { e.preventDefault(); confirm(); }} className="pay">
            <SetupSteps setup={setup}>
              <span className="order-line">
                <CodeInput value={code} onChange={setCode} onComplete={confirm} autoFocus={false} />
                <button className="btn btn--primary" disabled={busy || code.length !== 6}>{busy ? "Checking…" : "Turn on"}</button>
              </span>
            </SetupSteps>
            <div><button type="button" className="btn btn--text" onClick={() => setMode(null)}>Cancel</button></div>
          </form>
        )}

        {mode === "codes" && codes && (
          <>
            <p className="alert alert--ok">Two-step sign-in is on. Save these recovery codes: each lets you sign in once if you lose your phone.</p>
            <RecoveryCodes codes={codes} companyName={company.name} username={user.username} />
            <div><button className="btn btn--primary" onClick={() => { setMode(null); setCodes(null); }}>I have saved them</button></div>
          </>
        )}

        {(mode === "disable" || mode === "newcodes") && (
          <form className="pay" onSubmit={(e) => { e.preventDefault(); (mode === "disable" ? disable : newCodes)(); }}>
            <p>{mode === "disable" ? "To turn two-step sign-in off, type a code from your app (or a recovery code)."
                                   : "Type a code from your app. Your old recovery codes will stop working."}</p>
            <CodeInput value={code} onChange={setCode} recovery={mode === "disable" && code.length > 0 && /[a-z]/.test(code)} />
            <div className="form-actions" style={{ justifyContent: "flex-start" }}>
              <button type="button" className="btn btn--ghost" onClick={() => setMode(null)}>Back</button>
              <button className={`btn ${mode === "disable" ? "btn--danger" : "btn--primary"}`} disabled={busy || code.length < 6}>
                {mode === "disable" ? "Turn off" : "Make new codes"}</button>
            </div>
          </form>
        )}

        {error && <p className="alert alert--error">{error}</p>}
      </div>
    </Modal>
  );
}
