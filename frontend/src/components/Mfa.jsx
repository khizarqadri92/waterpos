// Pieces shared by the sign-in screen and "My two-step sign-in"
import { useEffect, useState } from "react";
import QRCode from "qrcode";

// "Trust this computer" tokens, one per username on this computer
const trustKey = (u) => `waterpos.trust.${(u || "").toLowerCase()}`;
export const getDeviceToken = (username) => { try { return localStorage.getItem(trustKey(username)) || undefined; } catch { return undefined; } };
export const saveDeviceToken = (username, token) => { try { localStorage.setItem(trustKey(username), token); } catch { /* blocked */ } };
export const forgetDeviceToken = (username) => { try { localStorage.removeItem(trustKey(username)); } catch { /* blocked */ } };

export function QrCode({ text, size = 200 }) {
  const [url, setUrl] = useState("");
  useEffect(() => {
    QRCode.toDataURL(text, { width: size, margin: 1, errorCorrectionLevel: "M" }).then(setUrl).catch(() => setUrl(""));
  }, [text, size]);
  return <div className="mfa-qr" style={{ width: size + 16, height: size + 16 }}>{url && <img src={url} width={size} height={size} alt="QR code to scan with your authenticator app" />}</div>;
}

export const groupKey = (secret) => secret.replace(/(.{4})/g, "$1 ").trim();

// Big 6-digit box; recovery mode accepts "abcd-efgh"
export function CodeInput({ value, onChange, recovery = false, autoFocus = true, onComplete, className = "" }) {
  return (
    <input className={`mfa-code ${recovery ? "mfa-code--recovery" : ""} ${className}`} value={value} autoFocus={autoFocus}
           inputMode={recovery ? "text" : "numeric"} autoComplete="one-time-code" spellCheck="false" autoCapitalize="none"
           maxLength={recovery ? 9 : 6} placeholder={recovery ? "abcd-efgh" : "000000"}
           aria-label={recovery ? "Recovery code" : "6-digit code"}
           onChange={(e) => {
             const v = recovery ? e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, "") : e.target.value.replace(/\D/g, "");
             onChange(v);
             if (!recovery && v.length === 6) onComplete?.(v);
           }} />
  );
}

export function SetupSteps({ setup, children }) {
  return (
    <ol className="mfa-steps">
      <li>
        <strong><span className="mfa-num">1</span>Install an authenticator app on your phone</strong>
        <span>Google Authenticator or Microsoft Authenticator (free on Play Store and App Store).</span>
      </li>
      <li>
        <strong><span className="mfa-num">2</span>Scan this code with the app</strong>
        <div className="mfa-scan">
          <QrCode text={setup.otpauth_uri} />
          <div className="mfa-key">
            <span>Can't scan? Add an account by hand with this key:</span>
            <code>{groupKey(setup.secret)}</code>
            <span>Account: {setup.account}{setup.issuer ? ` · ${setup.issuer}` : ""}</span>
          </div>
        </div>
      </li>
      <li>
        <strong><span className="mfa-num">3</span>Type the 6-digit code the app shows</strong>
        {children}
      </li>
    </ol>
  );
}

export function RecoveryCodes({ codes, companyName = "", username = "" }) {
  const text = `${companyName} recovery codes for ${username}\nEach code works once.\n\n${codes.join("\n")}\n`;
  const [copied, setCopied] = useState(false);
  function download() {
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([text], { type: "text/plain" }));
    a.download = `recovery-codes-${username}.txt`;
    a.click();
    URL.revokeObjectURL(a.href);
  }
  return (
    <div className="mfa-recovery">
      <ul className="mfa-recovery__codes">{codes.map((c) => <li key={c}><code>{c}</code></li>)}</ul>
      <div className="mfa-recovery__actions">
        <button type="button" className="btn btn--ghost btn--sm"
                onClick={() => navigator.clipboard?.writeText(text).then(() => setCopied(true))}>{copied ? "Copied" : "Copy"}</button>
        <button type="button" className="btn btn--ghost btn--sm" onClick={download}>Download</button>
      </div>
    </div>
  );
}
