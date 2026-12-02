import { StrictMode, useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import QRCode from "qrcode";
import "@fontsource/ibm-plex-sans/400.css";
import "@fontsource/ibm-plex-sans/600.css";
import "@fontsource/ibm-plex-sans/700.css";
import "../styles.css";
import "./getapp.css";
import { applyMode, applyTheme } from "../theme.js";
import { startLanguage } from "../i18n/index.js";
import LangSwitch from "../components/LangSwitch.jsx";

applyMode();

const APPS = {
  CUSTOMER: { name: "Customer Portal", who: "For customers: order water, follow your delivery, see and pay your bills.",
              web: "/my/", icon: "/my/icon-192.png", file: "my-water" },
  RIDER: { name: "Rider App", who: "For riders: today's deliveries, bottles and money at the door, history.",
           web: "/", icon: "/rider-icon-192.png", file: "water-pos-rider" },
  STAFF: { name: "Staff Portal", who: "For the shop: owner, manager and cashier. Counter, deliveries, customers, khata.",
           web: "/", icon: "/icon-192.png", file: "water-pos" },
};
const mb = (n) => `${(Number(n) / 1048576).toFixed(1)} MB`;

function Qr({ text }) {
  const [src, setSrc] = useState("");
  useEffect(() => { QRCode.toDataURL(text, { margin: 1, width: 360, color: { dark: "#062F3A", light: "#FFFFFF" } }).then(setSrc).catch(() => {}); }, [text]);
  return src ? <img className="ga-qr" src={src} alt="QR code to download on a phone" /> : null;
}

function Page() {
  const [company, setCompany] = useState(null);
  const [apps, setApps] = useState(null);
  const android = /android/i.test(navigator.userAgent);
  const iphone = /iphone|ipad|ipod/i.test(navigator.userAgent);
  const only = window.location.hash.replace("#", "").toUpperCase();
  useEffect(() => {
    fetch("/api/v1/public/company").then((r) => r.json()).then((c) => { setCompany(c); if (c.theme) applyTheme(c.theme); document.title = `Download the ${c.name || ""} app`; }).catch(() => {});
    fetch("/api/v1/public/apps").then((r) => r.json()).then(setApps).catch(() => setApps([]));
  }, []);
  const kinds = only && APPS[only] ? [only] : ["CUSTOMER", "RIDER", "STAFF"];

  return (
    <main className="ga">
      <header className="ga-head">
        {company?.has_logo ? <img src={`/api/v1/public/company/logo?v=${company.logo_version}`} alt="" /> : <img src="/icon-192.png" alt="" />}
        <div><h1>{company?.name || "Water"} apps</h1><p>Download and install on your Android phone</p></div>
        <LangSwitch className="ga-lang" />
      </header>

      {kinds.map((k) => {
        const a = APPS[k];
        const file = (apps || []).find((x) => x.kind === k);
        const full = `${window.location.origin}/download/${a.file}.apk`;
        return (
          <section key={k} className="ga-card">
            <div className="ga-card__top">
              <img src={a.icon} alt="" />
              <div><h2>{a.name}</h2><p>{a.who}</p></div>
            </div>
            {apps === null ? <p className="muted">Checking…</p> : file ? (
              <div className="ga-card__body">
                <div className="ga-card__dl">
                  <a className="btn btn--primary ga-big" href={file.url} download>Download for Android</a>
                  <small className="muted">{file.version ? `Version ${file.version} · ` : ""}{mb(file.size_bytes)} · updated {new Date(file.uploaded_at).toLocaleDateString("en-PK", { day: "numeric", month: "short", year: "numeric" })}</small>
                  {iphone && <p className="alert alert--warn">This is for Android phones. On an iPhone, <a href={a.web}>open it here</a> and tap Share → Add to Home Screen.</p>}
                </div>
                {!android && !iphone && <div className="ga-card__qr"><Qr text={full} /><small className="muted">Scan with your phone camera</small></div>}
              </div>
            ) : (
              <p className="muted">The Android file is not ready yet. You can use it now in the browser: <a href={a.web}>open {a.name}</a>.</p>
            )}
          </section>
        );
      })}

      <section className="ga-card ga-steps">
        <h2>How to install</h2>
        <ol>
          <li>Tap <b>Download for Android</b>. If Chrome asks, tap <b>Download anyway</b>.</li>
          <li>Open the downloaded file (from the notification, or <b>Files → Downloads</b>).</li>
          <li>The first time, Android asks to allow installs from Chrome: tap <b>Settings</b>, turn on <b>Allow from this source</b>, and go back.</li>
          <li>Tap <b>Install</b>, then <b>Open</b>. If Play Protect asks, tap <b>More details → Install anyway</b>: the app comes straight from your shop, not the Play Store.</li>
        </ol>
        <p className="muted">Updates to the shop's system reach the app by themselves; you only download again when the shop tells you.</p>
      </section>
      {company?.phone && <p className="ga-help">Help: call or WhatsApp {company.phone}</p>}
      <a className="powered-by ga-powered" href="https://www.zurikhtech.com" target="_blank" rel="noreferrer">
        <span>Powered by</span><img src="/zurikh-logo.png" alt="" width="18" height="18" /><strong>Zurikh Technologies</strong>
      </a>
    </main>
  );
}

startLanguage();
createRoot(document.getElementById("root")).render(<StrictMode><Page /></StrictMode>);
