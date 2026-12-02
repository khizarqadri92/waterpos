import { useState } from "react";
import { api } from "../api.js";
import Modal from "./Modal.jsx";

export default function ChangePasswordModal({ onClose }) {
  const [oldPw, setOldPw] = useState("");
  const [newPw, setNewPw] = useState("");
  const [again, setAgain] = useState("");
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);

  async function submit(e) {
    e.preventDefault();
    if (newPw !== again) { setError("The new passwords don't match"); return; }
    setBusy(true);
    setError("");
    try {
      await api.changePassword(oldPw, newPw);
      setDone(true);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  if (done) {
    return (
      <Modal title="Password changed" onClose={onClose} footer={<button className="btn btn--primary" onClick={onClose}>Done</button>}>
        <p>Use the new password next time you sign in.</p>
      </Modal>
    );
  }
  return (
    <Modal title="Change my password" onClose={onClose}>
      <form className="pay" onSubmit={submit}>
        <label className="field"><span>Current password</span>
          <input type="password" value={oldPw} onChange={(e) => setOldPw(e.target.value)} required autoComplete="current-password" /></label>
        <label className="field"><span>New password (at least 8 characters)</span>
          <input type="password" value={newPw} onChange={(e) => setNewPw(e.target.value)} required minLength={8} autoComplete="new-password" /></label>
        <label className="field"><span>New password again</span>
          <input type="password" value={again} onChange={(e) => setAgain(e.target.value)} required minLength={8} autoComplete="new-password" /></label>
        {error && <p className="alert alert--error">{error}</p>}
        <button className="btn btn--primary btn--charge" disabled={busy}>{busy ? "Saving…" : "Change password"}</button>
      </form>
    </Modal>
  );
}
