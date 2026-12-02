import { useEffect, useState } from "react";
import { api } from "../api.js";

const KINDS = [
  ["CUSTOMER", "My Water (customers)", "pk.waterpos.customer"],
  ["STAFF", "Water POS (owner, staff, riders)", "pk.waterpos.app"],
];
const readFile = (file) => new Promise((ok, bad) => { const r = new FileReader(); r.onload = () => ok(String(r.result)); r.onerror = bad; r.readAsDataURL(file); });

// Settings > Company: the .apk files people download from the shop's own page (no Play Store)
export default function AndroidApps() {
  const [list, setList] = useState([]);
  const [form, setForm] = useState({});
  const [busy, setBusy] = useState(null);
  const [msg, setMsg] = useState("");
  const [error, setError] = useState("");
  const load = () => fetch("/api/v1/public/apps").then((r) => r.json()).then(setList).catch(() => {});
  useEffect(() => { load(); }, []);
  const f = (k) => form[k] || {};
  const set = (k, key) => (e) => setForm({ ...form, [k]: { ...f(k), [key]: key === "file" || key === "links" ? e.target.files[0] : e.target.value } });

  async function save(k, defPkg) {
    setBusy(k); setError(""); setMsg("");
    try {
      const v = f(k);
      let fp = v.fingerprints;
      if (v.links) {                                 // assetlinks.json from PWABuilder: read the fingerprint from it
        try { fp = JSON.parse(await v.links.text())?.[0]?.target?.sha256_cert_fingerprints?.join(","); } catch { /* typed one is used */ }
      }
      await api.uploadApp(k, {
        data_base64: v.file ? await readFile(v.file) : null,
        version: v.version || null, package_name: v.package_name || list.find((x) => x.kind === k)?.package_name || defPkg,
        fingerprints: fp || null,
      });
      setForm({ ...form, [k]: {} }); await load();
      setMsg("Saved. People can download it now from the download page.");
    } catch (e) { setError(e.message); } finally { setBusy(null); }
  }
  async function remove(k) {
    if (!window.confirm("Remove this app from the download page?")) return;
    await api.removeApp(k).catch((e) => setError(e.message)); load();
  }
  const page = `${window.location.origin}/app/`;

  return (
    <div className="panel form-grid">
      <div className="field--wide">
        <h3>Android apps to download</h3>
        <p className="muted">Put the .apk files here and people install them from your own page, no Play Store:
          <a href="/app/" target="_blank" rel="noreferrer"> {page}</a>. Make the files once with PWABuilder (see the guide), then upload them.</p>
      </div>
      {msg && <p className="alert alert--ok field--wide">{msg}</p>}
      {error && <p className="alert alert--error field--wide">{error}</p>}
      {KINDS.map(([k, label, defPkg]) => {
        const cur = list.find((x) => x.kind === k);
        return (
          <fieldset key={k} className="apkrow field--wide">
            <legend><b>{label}</b> · {cur ? <>version {cur.version || "?"}, {(cur.size_bytes / 1048576).toFixed(1)} MB, {cur.has_fingerprint ? "opens full screen" : <span className="text-warn">fingerprint missing</span>}</> : "not uploaded"}</legend>
            <label className="field"><span>.apk file</span><input type="file" accept=".apk,application/vnd.android.package-archive" onChange={set(k, "file")} /></label>
            <label className="field"><span>Version</span><input value={f(k).version || ""} onChange={set(k, "version")} placeholder={cur?.version || "1.0.0"} /></label>
            <label className="field"><span>Package name</span><input value={f(k).package_name || ""} onChange={set(k, "package_name")} placeholder={cur?.package_name || defPkg} /></label>
            <label className="field"><span>assetlinks.json (from PWABuilder)</span><input type="file" accept=".json" onChange={set(k, "links")} /></label>
            <label className="field field--wide"><span>or paste the SHA-256 fingerprint</span><input value={f(k).fingerprints || ""} onChange={set(k, "fingerprints")} placeholder="AB:CD:EF:…" /></label>
            <div className="field--wide form-actions">
              {cur && <a className="btn btn--ghost" href={cur.url}>Download</a>}
              {cur && <button type="button" className="btn btn--ghost" onClick={() => remove(k)}>Remove</button>}
              <button type="button" className="btn btn--primary" disabled={busy === k || (!f(k).file && !cur)} onClick={() => save(k, defPkg)}>
                {busy === k ? "Uploading…" : cur ? "Save" : "Upload"}</button>
            </div>
          </fieldset>
        );
      })}
    </div>
  );
}
