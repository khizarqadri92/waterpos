import { useEffect, useRef, useState } from "react";
import { api } from "../api.js";
import Avatar, { squarePhoto } from "./Avatar.jsx";
import Modal from "./Modal.jsx";

// Ask the app to reload "who am I" (name and photo in the menu, sign-in tiles)
export const refreshMe = () => window.dispatchEvent(new Event("waterpos:refresh-me"));

export default function ProfileModal({ onClose }) {
  const [p, setP] = useState(null);
  const [f, setF] = useState({ full_name: "", phone: "", email: "" });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState("");
  const file = useRef(null);

  useEffect(() => {
    api.profile().then((x) => { setP(x); setF({ full_name: x.full_name, phone: x.phone || "", email: x.email || "" }); })
      .catch((e) => setError(e.message));
  }, []);

  async function photo(fileObj) {
    if (!fileObj) return;
    setError(""); setSaved("");
    if (!fileObj.type.startsWith("image/")) { setError("Choose a picture"); return; }
    setBusy(true);
    try {
      setP(await api.setPhoto(await squarePhoto(fileObj)));
      setSaved("Photo updated.");
      refreshMe();
    } catch (e) { setError(e.message); } finally { setBusy(false); if (file.current) file.current.value = ""; }
  }

  async function removePhoto() {
    setBusy(true); setError(""); setSaved("");
    try { setP(await api.setPhoto(null)); setSaved("Photo removed."); refreshMe(); }
    catch (e) { setError(e.message); } finally { setBusy(false); }
  }

  async function save(e) {
    e.preventDefault();
    setBusy(true); setError(""); setSaved("");
    try {
      setP(await api.updateProfile({ full_name: f.full_name.trim(), phone: f.phone.trim() || null, email: f.email.trim() || null }));
      setSaved("Profile saved.");
      refreshMe();
    } catch (err) { setError(err.message); } finally { setBusy(false); }
  }

  const set = (k) => (e) => { setSaved(""); setF({ ...f, [k]: e.target.value }); };

  return (
    <Modal title="My profile" onClose={busy ? null : onClose} wide>
      {!p ? (error ? <p className="alert alert--error">{error}</p> : <p className="muted">Loading…</p>) : (
        <form className="profile" onSubmit={save}>
          <div className="profile__photo">
            <Avatar name={f.full_name || p.full_name} photoKey={p.photo_key} size={112} />
            <input ref={file} type="file" accept="image/*" hidden onChange={(e) => photo(e.target.files[0])} />
            <button type="button" className="btn btn--ghost btn--sm" disabled={busy} onClick={() => file.current.click()}>
              {p.photo_key ? "Change photo" : "Add a photo"}</button>
            {p.photo_key && <button type="button" className="btn btn--text btn--sm" disabled={busy} onClick={removePhoto}>Remove</button>}
          </div>
          <div className="profile__fields form-grid">
            <label className="field field--wide"><span>Full name</span>
              <input value={f.full_name} onChange={set("full_name")} required minLength={2} maxLength={80} /></label>
            <label className="field"><span>Phone</span><input value={f.phone} onChange={set("phone")} inputMode="tel" /></label>
            <label className="field"><span>Email</span><input type="email" value={f.email} onChange={set("email")} /></label>
            <dl className="profile__facts field--wide">
              <div><dt>Username</dt><dd>{p.username}</dd></div>
              <div><dt>Access</dt><dd>{p.profile_name || "—"}</dd></div>
              <div><dt>Branches</dt><dd>{p.branches || "—"}</dd></div>
            </dl>
            {error && <p className="alert alert--error field--wide">{error}</p>}
            {saved && <p className="alert alert--ok field--wide">{saved}</p>}
            <div className="field--wide form-actions">
              <button type="button" className="btn btn--ghost" onClick={onClose}>Close</button>
              <button className="btn btn--primary" disabled={busy}>{busy ? "Saving…" : "Save profile"}</button>
            </div>
          </div>
        </form>
      )}
    </Modal>
  );
}
