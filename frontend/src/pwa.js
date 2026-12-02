// Install as an app (Android "Install app", iPhone "Add to Home Screen") and the service worker.
import { useEffect, useState } from "react";

let deferred = null;
const listeners = new Set();
if (typeof window !== "undefined") {
  window.addEventListener("beforeinstallprompt", (e) => { e.preventDefault(); deferred = e; listeners.forEach((f) => f()); });
  window.addEventListener("appinstalled", () => { deferred = null; listeners.forEach((f) => f()); });
}

export function registerServiceWorker() {
  if (!("serviceWorker" in navigator) || !window.isSecureContext) return;      // needs https (or localhost)
  window.addEventListener("load", () => navigator.serviceWorker.register("/sw.js").catch(() => {}));
}

const standalone = () => window.matchMedia?.("(display-mode: standalone)").matches || window.navigator.standalone === true;

export function useInstall() {
  const [, setN] = useState(0);
  useEffect(() => { const f = () => setN((n) => n + 1); listeners.add(f); return () => listeners.delete(f); }, []);
  const ios = /iphone|ipad|ipod/i.test(navigator.userAgent);
  return {
    can: !!deferred && !standalone(),
    ios,
    installed: standalone(),
    secure: window.isSecureContext,
    prompt: async () => { if (!deferred) return; deferred.prompt(); await deferred.userChoice.catch(() => {}); deferred = null; setN((n) => n + 1); },
  };
}
