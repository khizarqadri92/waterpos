import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { api } from "../api.js";
import Icon from "./Icon.jsx";
import NotificationDetail from "./NotificationDetail.jsx";

const KIND_ICON = { DELIVERED: "truck", NOT_DELIVERED: "alert", EMPTIES_PICKED: "bottle", BOTTLES_COLLECTED: "bottle", CUSTOMER_REQUEST: "user", PAYMENT_CLAIM: "receipt" };
const opens = (i, setDetail, onOpenDeliveries, onOpenBilling) => (
  i.kind === "CUSTOMER_REQUEST" ? onOpenDeliveries?.() : i.kind === "PAYMENT_CLAIM" ? onOpenBilling?.() : setDetail(i.id));
const ago = (iso) => {
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return new Date(iso).toLocaleDateString("en-PK", { day: "numeric", month: "short" });
};
const desktopOn = () => { try { return localStorage.getItem("waterpos.desktopAlerts") === "on"; } catch { return false; } };

// Bell for owners and managers: what riders did (delivered, could not deliver, empties picked up, bottles collected)
export default function Notifications({ branchId, onOpenDeliveries, onOpenBilling }) {
  const [data, setData] = useState(null);
  const [open, setOpen] = useState(false);
  const [toasts, setToasts] = useState([]);
  const [desktop, setDesktop] = useState(desktopOn());
  const [detail, setDetail] = useState(null);
  const newest = useRef(null);

  const load = useCallback(() => api.notifications(branchId).then((d) => {
    const top = d.items[0]?.id || 0;
    if (newest.current !== null && top > newest.current) {
      const fresh = d.items.filter((i) => i.id > newest.current).reverse();
      setToasts((t) => [...t, ...fresh].slice(-3));
      fresh.forEach((i) => setTimeout(() => setToasts((t) => t.filter((x) => x.id !== i.id)), 8000));
      if (desktopOn() && "Notification" in window && Notification.permission === "granted" && document.visibilityState !== "visible") {
        fresh.forEach((i) => { try { new Notification(i.title, { body: i.body, tag: `wp-${i.id}`, icon: "/icon-192.png" }); } catch { /* ignore */ } });
      }
    }
    newest.current = top;
    setData(d);
  }).catch(() => {}), [branchId]);

  useEffect(() => {
    newest.current = null;
    load();
    const t = setInterval(load, 20000);
    const vis = () => document.visibilityState === "visible" && load();
    document.addEventListener("visibilitychange", vis);
    return () => { clearInterval(t); document.removeEventListener("visibilitychange", vis); };
  }, [load]);

  async function toggle() {
    const next = !open;
    setOpen(next);
    if (next && data?.unread) {
      await api.markNotificationsRead(branchId, data.items[0]?.id).catch(() => {});
      setData((d) => d && { ...d, unread: 0 });
    }
  }

  async function turnOnDesktop() {
    if (!("Notification" in window)) return;
    const p = Notification.permission === "granted" ? "granted" : await Notification.requestPermission();
    const on = p === "granted";
    try { localStorage.setItem("waterpos.desktopAlerts", on ? "on" : "off"); } catch { /* blocked */ }
    setDesktop(on);
  }

  if (!data) return null;
  const unread = data.unread || 0;
  return (
    <>
      <button type="button" className="notif-bell" onClick={toggle} aria-label={`Notifications${unread ? `, ${unread} new` : ""}`} aria-expanded={open}>
        <Icon name="bell" size={20} />
        {unread > 0 && <span className="notif-bell__n">{unread > 99 ? "99+" : unread}</span>}
      </button>

      {open && createPortal(
        <div className="notif-panel" role="dialog" aria-label="Notifications">
          <div className="notif-panel__head">
            <strong>Rider updates</strong>
            <button type="button" className="icon-btn" onClick={() => setOpen(false)} aria-label="Close"><Icon name="x" size={16} /></button>
          </div>
          {!desktop && "Notification" in window && (
            <button type="button" className="notif-desktop" onClick={turnOnDesktop}>Show alerts on this computer even when Water POS is in the background</button>
          )}
          <ul className="notif-list">
            {data.items.map((i) => (
              <li key={i.id} className={`notif notif--${i.kind.toLowerCase()} ${i.unread ? "is-unread" : ""}`}>
                <button type="button" onClick={() => { setOpen(false); opens(i, setDetail, onOpenDeliveries, onOpenBilling); }}>
                  <span className="notif__icon"><Icon name={KIND_ICON[i.kind] || "bell"} size={16} /></span>
                  <span className="notif__text"><strong>{i.title}</strong><span>{i.body}</span><small>{ago(i.at)}</small></span>
                </button>
              </li>
            ))}
            {!data.items.length && <li className="notif-empty">Nothing yet. Deliveries and bottles collected by riders show here.</li>}
          </ul>
        </div>, document.body)}

      {detail && <NotificationDetail id={detail} onClose={() => setDetail(null)} onOpenDeliveries={onOpenDeliveries} />}

      {createPortal(
        <div className="notif-toasts" aria-live="polite">
          {toasts.map((i) => (
            <button key={i.id} type="button" className={`notif-toast notif--${i.kind.toLowerCase()}`}
                    onClick={() => { setToasts((t) => t.filter((x) => x.id !== i.id)); opens(i, setDetail, onOpenDeliveries, onOpenBilling); }}>
              <span className="notif__icon"><Icon name={KIND_ICON[i.kind] || "bell"} size={16} /></span>
              <span className="notif__text"><strong>{i.title}</strong><span>{i.body}</span></span>
            </button>
          ))}
        </div>, document.body)}
    </>
  );
}
