import { useEffect, useRef, useState } from "react";
import { api } from "../api.js";
import { PRINT_SIZES } from "../print.js";
import PaymentAccounts from "../components/PaymentAccounts.jsx";
import AndroidApps from "../components/AndroidApps.jsx";
import { logoUrl, refreshCompany, useCompany } from "../company.js";
import { THEMES, applyTheme } from "../theme.js";

const FIELDS = [
  ["name", "Company name", { required: true, minLength: 2, wide: true }],
  ["tagline", "Tagline (under the name on the sign-in page)", { wide: true, placeholder: "Clean drinking water at your door" }],
  ["legal_name", "Registered / legal name", {}],
  ["phone", "Phone", { inputMode: "tel" }],
  ["phone2", "Second phone / WhatsApp", { inputMode: "tel" }],
  ["email", "Email", { type: "email" }],
  ["website", "Website", { placeholder: "www.example.pk" }],
  ["address", "Head office address", { wide: true }],
  ["city", "City", {}],
  ["ntn", "NTN", {}],
  ["strn", "STRN (sales tax)", {}],
  ["receipt_footer", "Message at the bottom of receipts", { wide: true, placeholder: "Thank you! Please return empty bottles." }],
];

// Shrink the picture in the browser so the upload stays small (max 400 px)
function toDataUrl(file) {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => {
      const scale = Math.min(1, 400 / Math.max(img.width, img.height));
      const canvas = document.createElement("canvas");
      canvas.width = Math.round(img.width * scale);
      canvas.height = Math.round(img.height * scale);
      canvas.getContext("2d").drawImage(img, 0, 0, canvas.width, canvas.height);
      URL.revokeObjectURL(img.src);
      resolve(file.type === "image/jpeg" ? canvas.toDataURL("image/jpeg", 0.9) : canvas.toDataURL("image/png"));
    };
    img.onerror = () => reject(new Error("This file is not a picture we can read"));
    img.src = URL.createObjectURL(file);
  });
}

function Logo() {
  const company = useCompany();
  const input = useRef(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const url = logoUrl(company);

  async function upload(file) {
    if (!file) return;
    setError("");
    if (!["image/png", "image/jpeg", "image/webp"].includes(file.type)) { setError("Choose a PNG, JPG or WebP picture"); return; }
    setBusy(true);
    try {
      await api.setCompanyLogo(await toDataUrl(file));
      await refreshCompany();
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
      if (input.current) input.current.value = "";
    }
  }

  async function remove() {
    if (!window.confirm("Remove the logo?")) return;
    setBusy(true);
    try { await api.setCompanyLogo(null); await refreshCompany(); } catch (e) { setError(e.message); } finally { setBusy(false); }
  }

  return (
    <div className="panel logo-panel">
      <div className="logo-preview">{url ? <img src={url} alt="Company logo" /> : <span className="muted">No logo</span>}</div>
      <div className="logo-panel__text">
        <h3>Logo</h3>
        <p className="muted">Shown on the sign-in page, in the menu, on receipts, bills and statements. A square picture
          with a plain or see-through background works best. PNG, JPG or WebP.</p>
        <div className="form-actions" style={{ justifyContent: "flex-start" }}>
          <input ref={input} type="file" accept="image/png,image/jpeg,image/webp" hidden onChange={(e) => upload(e.target.files[0])} />
          <button type="button" className="btn btn--primary btn--sm" disabled={busy} onClick={() => input.current.click()}>
            {busy ? "Saving…" : url ? "Change logo" : "Upload logo"}</button>
          {url && <button type="button" className="btn btn--text btn--sm" disabled={busy} onClick={remove}>Remove</button>}
        </div>
        {error && <p className="alert alert--error">{error}</p>}
      </div>
    </div>
  );
}

function PrintSettings() {
  const company = useCompany();
  const [f, setF] = useState(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  const val = f || { receipt_print: company.receipt_print || "SMALL_80", bill_print: company.bill_print || "A4" };

  async function save(e) {
    e.preventDefault();
    setBusy(true); setMsg(""); setError("");
    try {
      await api.setPrintLayout(val);
      await refreshCompany();
      setF(null);
      setMsg("Saved. Every computer prints this way from now on.");
    } catch (err) { setError(err.message); } finally { setBusy(false); }
  }
  const pick = (k) => (e) => { setMsg(""); setF({ ...val, [k]: e.target.value }); };

  return (
    <form className="panel form-grid" onSubmit={save}>
      <div className="field--wide">
        <h3>Printing</h3>
        <p className="muted">Choose the paper for each kind of print: a small receipt printer, or full A4 pages on a normal printer.</p>
      </div>
      <label className="field"><span>Sale receipts</span>
        <select value={val.receipt_print} onChange={pick("receipt_print")}>
          {PRINT_SIZES.map(([id, label]) => <option key={id} value={id}>{label}</option>)}
        </select></label>
      <label className="field"><span>Monthly bills, statements and settlements</span>
        <select value={val.bill_print} onChange={pick("bill_print")}>
          {PRINT_SIZES.map(([id, label]) => <option key={id} value={id}>{label}</option>)}
        </select></label>
      <p className="muted field--wide">In the print window, pick the matching printer. For the small sizes, set the printer's paper to 80 mm or 58 mm
        roll and turn off "Headers and footers".</p>
      {msg && <p className="alert alert--ok field--wide">{msg}</p>}
      {error && <p className="alert alert--error field--wide">{error}</p>}
      <div className="field--wide"><button className="btn btn--primary" disabled={busy || !f}>{busy ? "Saving…" : "Save printing"}</button></div>
    </form>
  );
}

function ThemePicker() {
  const company = useCompany();
  const [busy, setBusy] = useState(null);
  const [error, setError] = useState("");
  const current = company.theme || "ocean";

  async function choose(id) {
    if (id === current) return;
    setBusy(id);
    setError("");
    applyTheme(id);                      // show it at once
    try {
      await api.setCompanyTheme(id);
      await refreshCompany();
    } catch (e) {
      applyTheme(current);
      setError(e.message);
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className="panel theme-panel">
      <div>
        <h3>Theme colour</h3>
        <p className="muted">Used for buttons, highlights and the sign-in screen, for everyone in the company.</p>
      </div>
      <div className="theme-swatches" role="radiogroup" aria-label="Theme colour">
        {THEMES.map((t) => (
          <button key={t.id} type="button" role="radio" aria-checked={current === t.id} disabled={!!busy}
                  className={`theme-swatch ${current === t.id ? "is-on" : ""}`} onClick={() => choose(t.id)}>
            <span className="theme-swatch__chip" style={{ background: t.term.ground }}>
              <span style={{ background: t.accent }} />
              <span style={{ background: t.term.btn }} />
            </span>
            <span className="theme-swatch__name">{t.name}</span>
          </button>
        ))}
      </div>
      {error && <p className="alert alert--error">{error}</p>}
    </div>
  );
}

export default function CompanySettings() {
  const [f, setF] = useState(null);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  useEffect(() => { api.company().then((c) => setF(Object.fromEntries(FIELDS.map(([k]) => [k, c[k] ?? ""])))).catch((e) => setError(e.message)); }, []);

  async function save(e) {
    e.preventDefault();
    setBusy(true); setError(""); setSaved(false);
    try {
      await api.updateCompany(Object.fromEntries(Object.entries(f).map(([k, v]) => [k, v.trim() === "" ? null : v.trim()])));
      await refreshCompany();
      setSaved(true);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  if (!f) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;
  return (
    <section className="settings-section">
      <ThemePicker />
      <PrintSettings />
      <PaymentAccounts />
      <AndroidApps />
      <Logo />
      <form className="panel form-grid" onSubmit={save}>
        <h3 className="field--wide">Company details</h3>
        {FIELDS.map(([k, label, o]) => (
          <label key={k} className={`field ${o.wide ? "field--wide" : ""}`}><span>{label}</span>
            <input value={f[k]} required={o.required} minLength={o.minLength} type={o.type || "text"} inputMode={o.inputMode}
                   placeholder={o.placeholder} onChange={(e) => { setSaved(false); setF({ ...f, [k]: e.target.value }); }} />
          </label>
        ))}
        {error && <p className="alert alert--error field--wide">{error}</p>}
        {saved && <p className="alert alert--ok field--wide">Saved. The new name shows everywhere straight away.</p>}
        <div className="field--wide form-actions"><button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save company details"}</button></div>
      </form>
    </section>
  );
}

// A manager's own branch: name, address, phone, receipt message
export function BranchDetails({ branch, onRenamed }) {
  const [f, setF] = useState(null);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    api.branchDetails(branch.branch_id)
      .then((b) => setF({ name: b.name, address: b.address || "", phone: b.phone || "", email: b.email || "", receipt_footer: b.receipt_footer || "" }))
      .catch((e) => setError(e.message));
  }, [branch.branch_id]);

  async function save(e) {
    e.preventDefault();
    setBusy(true); setError(""); setSaved(false);
    try {
      const b = await api.updateBranchDetails(branch.branch_id, Object.fromEntries(Object.entries(f).map(([k, v]) => [k, v.trim() || null])));
      setSaved(true);
      onRenamed?.(b);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  if (!f) return error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>;
  const set = (k) => (e) => { setSaved(false); setF({ ...f, [k]: e.target.value }); };
  return (
    <section className="settings-section">
      <form className="panel form-grid" onSubmit={save}>
        <h3 className="field--wide">{branch.code ? `${branch.code} · ` : ""}Branch details</h3>
        <label className="field"><span>Branch name</span><input value={f.name} onChange={set("name")} required minLength={2} /></label>
        <label className="field"><span>Phone</span><input value={f.phone} onChange={set("phone")} inputMode="tel" /></label>
        <label className="field field--wide"><span>Address</span><input value={f.address} onChange={set("address")} /></label>
        <label className="field"><span>Email</span><input type="email" value={f.email} onChange={set("email")} /></label>
        <label className="field field--wide"><span>Message on this branch's receipts (leave empty to use the company message)</span>
          <input value={f.receipt_footer} onChange={set("receipt_footer")} /></label>
        <p className="muted field--wide">Address and phone appear on receipts, bills and statements of this branch.</p>
        {error && <p className="alert alert--error field--wide">{error}</p>}
        {saved && <p className="alert alert--ok field--wide">Branch details saved.</p>}
        <div className="field--wide form-actions"><button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save branch details"}</button></div>
      </form>
    </section>
  );
}
