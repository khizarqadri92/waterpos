import { useEffect, useState } from "react";

// Company theme colours. Each sets the app accent plus the dark sign-in screen.
export const THEMES = [
  { id: "ocean", dark: "#60A5FA",   name: "Ocean blue",  accent: "#1E40AF", deep: "#1E3A8A", wash: "#EEF2FF", line: "#C7D2FE",
    term: { ground: "#0F1E44", card: "#16264D", hover: "#1D3060", line: "#334A80", line2: "#4B5F94", soft: "#C7D2FE", avatar: "#2B3F73", btn: "#2563EB", ring: "#93C5FD" } },
  { id: "aqua", dark: "#22D3EE",    name: "Aqua",        accent: "#0E7490", deep: "#155E75", wash: "#ECFEFF", line: "#A5F3FC",
    term: { ground: "#062F3A", card: "#0A3E4C", hover: "#0E4C5D", line: "#1B6378", line2: "#2B7C93", soft: "#A5F3FC", avatar: "#135A6B", btn: "#0891B2", ring: "#67E8F9" } },
  { id: "teal", dark: "#2DD4BF",    name: "Teal",        accent: "#0F766E", deep: "#115E59", wash: "#F0FDFA", line: "#99F6E4",
    term: { ground: "#042F2E", card: "#0A3D3B", hover: "#0E4B48", line: "#1C5E59", line2: "#2D7A74", soft: "#99F6E4", avatar: "#145650", btn: "#0D9488", ring: "#5EEAD4" } },
  { id: "emerald", dark: "#34D399", name: "Emerald",     accent: "#047857", deep: "#065F46", wash: "#ECFDF5", line: "#A7F3D0",
    term: { ground: "#022C22", card: "#063A2D", hover: "#0A4838", line: "#17604B", line2: "#287A62", soft: "#A7F3D0", avatar: "#0F5040", btn: "#059669", ring: "#6EE7B7" } },
  { id: "indigo", dark: "#818CF8",  name: "Indigo",      accent: "#4338CA", deep: "#3730A3", wash: "#EEF2FF", line: "#C7D2FE",
    term: { ground: "#1E1B4B", card: "#272463", hover: "#302C74", line: "#403C8A", line2: "#5753A3", soft: "#C7D2FE", avatar: "#36328A", btn: "#4F46E5", ring: "#A5B4FC" } },
  { id: "violet", dark: "#A78BFA",  name: "Violet",      accent: "#6D28D9", deep: "#5B21B6", wash: "#F5F3FF", line: "#DDD6FE",
    term: { ground: "#2E1065", card: "#3A177C", hover: "#451E8F", line: "#5B3AA6", line2: "#7151BD", soft: "#DDD6FE", avatar: "#4C1D95", btn: "#7C3AED", ring: "#C4B5FD" } },
  { id: "rose", dark: "#FB7185",    name: "Rose",        accent: "#BE123C", deep: "#9F1239", wash: "#FFF1F2", line: "#FECDD3",
    term: { ground: "#4C0519", card: "#5E0A22", hover: "#6E102B", line: "#8A2A44", line2: "#A3445E", soft: "#FECDD3", avatar: "#7A1230", btn: "#E11D48", ring: "#FDA4AF" } },
  { id: "amber", dark: "#FB923C",   name: "Sunset orange", accent: "#C2410C", deep: "#9A3412", wash: "#FFF7ED", line: "#FED7AA",
    term: { ground: "#431407", card: "#55200D", hover: "#652811", line: "#84391B", line2: "#9D4E2C", soft: "#FED7AA", avatar: "#6E2A10", btn: "#EA580C", ring: "#FDBA74" } },
  { id: "slate", dark: "#94A3B8",   name: "Charcoal",    accent: "#334155", deep: "#1E293B", wash: "#F1F5F9", line: "#CBD5E1",
    term: { ground: "#0F172A", card: "#1A2436", hover: "#232F44", line: "#334155", line2: "#475569", soft: "#CBD5E1", avatar: "#334155", btn: "#475569", ring: "#94A3B8" } },
];

export const themeById = (id) => THEMES.find((t) => t.id === id) || THEMES[0];

export function applyTheme(id) {
  const t = themeById(id);
  const s = document.documentElement.style;
  // light-mode values (--tl-*) and the dark-mode accent (--td-accent); styles.css picks by mode
  s.setProperty("--tl-accent", t.accent);
  s.setProperty("--tl-deep", t.deep);
  s.setProperty("--tl-wash", t.wash);
  s.setProperty("--tl-line", t.line);
  s.setProperty("--td-accent", t.dark);
  Object.entries(t.term).forEach(([k, v]) => s.setProperty(`--term-${k}`, v));
  document.querySelector('meta[name="theme-color"]')?.setAttribute("content", t.term.ground);
  try { localStorage.setItem("waterpos.theme", t.id); } catch { /* blocked */ }
  window.dispatchEvent(new Event("waterpos:colours"));
}

// ---------------------------------------------------------------------------
// Light / dark mode: a choice per person on each computer ("system" follows Windows / phone)
const MODE_KEY = "waterpos.mode";
const darkQuery = typeof window !== "undefined" && window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;

export function getModeChoice() {
  try { return localStorage.getItem(MODE_KEY) || "light"; } catch { return "light"; }
}
export const resolvedMode = (choice = getModeChoice()) => (choice === "system" ? (darkQuery?.matches ? "dark" : "light") : choice);

export function applyMode(choice = getModeChoice()) {
  try { localStorage.setItem(MODE_KEY, choice); } catch { /* blocked */ }
  document.documentElement.dataset.mode = resolvedMode(choice);
  window.dispatchEvent(new Event("waterpos:colours"));
}
darkQuery?.addEventListener?.("change", () => { if (getModeChoice() === "system") applyMode("system"); });

// Re-render when theme colour or light/dark changes (charts read real colours)
export function useColours() {
  const [, setN] = useState(0);
  useEffect(() => {
    const f = () => setN((n) => n + 1);
    window.addEventListener("waterpos:colours", f);
    return () => window.removeEventListener("waterpos:colours", f);
  }, []);
  return resolvedMode();
}

// The value of a CSS colour variable right now (for charts, which need real colours)
export const cssVar = (name, fallback) =>
  getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback;
