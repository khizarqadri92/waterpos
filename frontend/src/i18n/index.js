// Urdu for the screens.
//
// Each person picks English or اردو on their own computer or phone (saved in this browser).
// In Urdu the page turns right-to-left, uses the Jameel Noori Nastaleeq font, and every English
// text on screen is swapped for its Urdu translation from ur.json as it appears. Names, phone
// numbers and other data stay as they are. Amounts show as "1,250 روپے".
//
// The screens themselves stay written in English: this works on what React puts on the page,
// so a new screen only needs its sentences added to ur.json.
import ur from "./ur.json";
import notoUrl from "@fontsource/noto-nastaliq-urdu/files/noto-nastaliq-urdu-arabic-400-normal.woff2";
import notoBoldUrl from "@fontsource/noto-nastaliq-urdu/files/noto-nastaliq-urdu-arabic-700-normal.woff2";

const KEY = "waterpos.lang";
export const LANGS = [["en", "English"], ["ur", "اردو"]];

export function getLang() {
  try { return localStorage.getItem(KEY) === "ur" ? "ur" : "en"; } catch { return "en"; }
}

let lang = "en";
const listeners = new Set();
export const onLangChange = (fn) => { listeners.add(fn); return () => listeners.delete(fn); };
export const currentLang = () => lang;

// ---------------------------------------------------------------------------------------------
// Dictionary
const exact = new Map(Object.entries(ur.exact));
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const templates = Object.entries(ur.tpl).map(([en, out]) => {
  let re = "^";
  for (const part of en.split(/(\{\d\})/)) {
    const m = /^\{(\d)\}$/.exec(part);
    re += m ? `(?<p${m[1]}>.*?)` : esc(part);
  }
  return { re: new RegExp(re + "$", "s"), out, weight: en.replace(/\{\d\}/g, "").length };
}).sort((a, b) => b.weight - a.weight);   // the most specific sentence wins

const MONTHS = { Jan: "جنوری", Feb: "فروری", Mar: "مارچ", Apr: "اپریل", May: "مئی", Jun: "جون",
  Jul: "جولائی", Aug: "اگست", Sep: "ستمبر", Oct: "اکتوبر", Nov: "نومبر", Dec: "دسمبر" };
const RS = "روپے";
const LONG = { January: "جنوری", February: "فروری", March: "مارچ", April: "اپریل", June: "جون", July: "جولائی",
  August: "اگست", September: "ستمبر", October: "اکتوبر", November: "نومبر", December: "دسمبر",
  Monday: "پیر", Tuesday: "منگل", Wednesday: "بدھ", Thursday: "جمعرات", Friday: "جمعہ", Saturday: "ہفتہ", Sunday: "اتوار" };
const LONG_RE = new RegExp(`\\b(${Object.keys(LONG).join("|")})\\b`, "g");

// "Rs 1,250" -> "1,250 روپے", "02 Dec 2026" -> "02 دسمبر 2026"; everything else is left alone
function plain(s) {
  return s
    .replace(/(-|−)?(?:\bRs\.?|\bPKR)\s?(-|−)?\s?(\d[\d,]*(?:\.\d+)?)/g,
      (_, a, b, n) => `${a || b ? "-" : ""}${n} ${RS}`)
    .replace(/\b(\d{1,2})-(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)-(\d{4})\b/g, (_, d, m, y) => `${d} ${MONTHS[m]} ${y}`)
    .replace(/\b(\d{1,2})\s(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\b/g, (_, d, m) => `${d} ${MONTHS[m]}`)
    .replace(/\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s(\d{1,2}|\d{4})\b/g, (_, m, d) => `${MONTHS[m]} ${d}`)
    .replace(LONG_RE, (w) => LONG[w])
    .replace(/(\d{4}|[\u0600-\u06FF]),\s/g, "$1، ")
    .replace(/\b(\d{1,2}:\d{2})\s?(am|AM)\b/g, "$1 صبح").replace(/\b(\d{1,2}:\d{2})\s?(pm|PM)\b/g, "$1 شام");
}

function lookup(core, depth) {
  let r = exact.get(core);
  if (r !== undefined) return r;
  // same sentence with a colon, full stop or question mark at the end
  const p = /^(.*?)\s*([:.?!…]+)$/s.exec(core);
  if (p && exact.has(p[1])) return exact.get(p[1]) + p[2].replace(/\./g, "۔").replace(/\?/g, "؟");
  if (depth < 2) {
    for (const t of templates) {
      const m = t.re.exec(core);
      if (!m) continue;
      return t.out.replace(/\{(\d)\}/g, (_, i) => {
        const v = m.groups[`p${i}`] ?? "";
        return v ? translate(v, depth + 1) : "";
      });
    }
  }
  return undefined;
}

// phone numbers and dates with - or / stay in one piece (left to right) inside Urdu text
const isolate = (s) => s.replace(/\b[A-Za-z0-9]+(?:[\-/][A-Za-z0-9]+)+\b/g, (x) => (/\d/.test(x) ? `\u2066${x}\u2069` : x));
const cache = new Map();
// Translate one piece of text (keeps the spaces around it)
export function translate(text, depth = 0) {
  if (lang !== "ur" || !text) return text;
  const m = /^(\s*)([\s\S]*?)(\s*)$/.exec(text);
  const core = m[2].replace(/\s+/g, " ");
  if (!/[A-Za-z]/.test(core)) return text;
  let r = depth === 0 ? cache.get(core) : undefined;
  if (r === undefined) {
    r = lookup(core, depth);
    if (r === undefined) r = plain(core);
    // phone numbers and dates with - or / stay in one piece (left to right) inside Urdu text
    if (depth === 0 && r !== core) r = isolate(r);
    if (depth === 0) { if (cache.size > 4000) cache.clear(); cache.set(core, r); }
  }
  return m[1] + r + m[3];
}
// Only a whole sentence from the dictionary (used when React splits one sentence into pieces)
function translateWhole(text) {
  const core = text.replace(/\s+/g, " ").trim();
  if (!/[A-Za-z]/.test(core)) return undefined;
  const r = lookup(core, 0);
  return r === undefined ? undefined : isolate(r);
}
// For code that builds text itself (messages, WhatsApp text, pop-ups)
export const t = (text) => translate(text);
export function money(n) {
  const v = Number(n || 0).toLocaleString("en-PK", { maximumFractionDigits: 2 });
  return lang === "ur" ? `${v} ${RS}` : `Rs ${v}`;
}

// ---------------------------------------------------------------------------------------------
// Page
const textMemo = new WeakMap();   // text node -> { orig, shown }
const attrMemo = new WeakMap();   // element   -> { attr: { orig, shown } }
const ATTRS = ["placeholder", "title", "aria-label", "alt"];
const SKIP = new Set(["SCRIPT", "STYLE", "TEXTAREA", "CODE", "NOSCRIPT"]);

function skipped(el) {
  for (let e = el; e && e.nodeType === 1; e = e.parentElement) {
    if (SKIP.has(e.tagName) || e.getAttribute("translate") === "no" || e.isContentEditable) return true;
  }
  return false;
}
const origOf = (node) => {
  const m = textMemo.get(node);
  return m && node.nodeValue === m.shown ? m.orig : node.nodeValue;
};
function show(node, orig, value) {
  textMemo.set(node, { orig, shown: value });
  if (node.nodeValue !== value) node.nodeValue = value;
}

function doElement(el) {
  const texts = [];
  let hasChild = false;
  for (const k of el.childNodes) {
    if (k.nodeType === 3) texts.push(k);
    else if (k.nodeType === 1) hasChild = true;
  }
  if (texts.length) {
    const origs = texts.map(origOf);
    // React writes "Pay {amount} now" as three pieces: translate the whole sentence when we know it
    const whole = texts.length > 1 && !hasChild ? translateWhole(origs.join("")) : undefined;
    if (whole !== undefined) texts.forEach((n, i) => show(n, origs[i], i === 0 ? whole : ""));
    else texts.forEach((n, i) => show(n, origs[i], translate(origs[i])));
  }
  doAttrs(el);
}
function doAttrs(el) {
  for (const a of ATTRS) {
    if (!el.hasAttribute(a)) continue;
    const cur = el.getAttribute(a);
    const memo = attrMemo.get(el) || {};
    const orig = memo[a] && memo[a].shown === cur ? memo[a].orig : cur;
    const val = translate(orig);
    memo[a] = { orig, shown: val };
    attrMemo.set(el, memo);
    if (cur !== val) el.setAttribute(a, val);
  }
}
function doTree(root) {
  if (!root || root.nodeType !== 1 || skipped(root)) return;
  doElement(root);
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT, {
    acceptNode: (e) => (SKIP.has(e.tagName) || e.getAttribute("translate") === "no" ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT),
  });
  for (let e = walk.nextNode(); e; e = walk.nextNode()) doElement(e);
}
function undoTree(root) {
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
  for (let n = walk.currentNode; n; n = walk.nextNode()) {
    if (n.nodeType === 3) {
      const m = textMemo.get(n);
      if (m) { if (n.nodeValue === m.shown) n.nodeValue = m.orig; textMemo.delete(n); }
    } else {
      const memo = attrMemo.get(n);
      if (memo) {
        for (const [a, { orig, shown }] of Object.entries(memo)) if (n.getAttribute(a) === shown) n.setAttribute(a, orig);
        attrMemo.delete(n);
      }
    }
  }
}

const observer = new MutationObserver((muts) => {
  if (lang !== "ur") return;
  const els = new Set();
  for (const m of muts) {
    if (m.type === "childList") {
      for (const n of m.addedNodes) {
        if (n.nodeType === 1) els.add(n);
        else if (n.nodeType === 3 && n.parentElement) els.add(n.parentElement);
      }
      if (m.target.nodeType === 1) els.add(m.target);
    } else if (m.type === "characterData") {
      if (m.target.parentElement) els.add(m.target.parentElement);
    } else if (m.type === "attributes") {
      if (!skipped(m.target)) doAttrs(m.target);
    }
  }
  for (const el of els) {
    if (!el.isConnected || skipped(el)) continue;
    doTree(el);
  }
});

// ---------------------------------------------------------------------------------------------
// Font: Jameel Noori Nastaleeq from the computer, or from /fonts/JameelNooriNastaleeq.ttf on the
// server. Noto Nastaliq Urdu (built in) is used until it is there. Only Urdu letters use these
// fonts; English names and numbers keep the normal font.
const URDU_RANGE = "U+0600-06FF, U+0750-077F, U+08A0-08FF, U+FB50-FDFF, U+FE70-FEFF, U+200C-200F";
let fontsAdded = false;
function addFonts() {
  if (fontsAdded || typeof FontFace === "undefined") return;
  fontsAdded = true;
  const faces = [
    new FontFace("Urdu Nastaleeq",
      'local("Jameel Noori Nastaleeq"), local("Jameel Noori Nastaleeq Regular"), local("JameelNooriNastaleeq"), url("/fonts/JameelNooriNastaleeq.ttf") format("truetype")',
      { unicodeRange: URDU_RANGE, display: "swap", sizeAdjust: "125%", ascentOverride: "95%", descentOverride: "55%", lineGapOverride: "0%" }),
    new FontFace("Urdu Nastaleeq Fallback", `url(${notoUrl}) format("woff2")`,
      { unicodeRange: URDU_RANGE, display: "swap", weight: "400", sizeAdjust: "92%", ascentOverride: "105%", descentOverride: "60%", lineGapOverride: "0%" }),
    new FontFace("Urdu Nastaleeq Fallback", `url(${notoBoldUrl}) format("woff2")`,
      { unicodeRange: URDU_RANGE, display: "swap", weight: "700", sizeAdjust: "92%", ascentOverride: "105%", descentOverride: "60%", lineGapOverride: "0%" }),
  ];
  for (const f of faces) {
    document.fonts.add(f);
    f.load().catch(() => document.fonts.delete(f));   // not on this computer / not on the server
  }
}

// Pop-ups made by the browser (confirm / alert / prompt) also get their Urdu text
let dialogsWrapped = false;
function wrapDialogs() {
  if (dialogsWrapped) return;
  dialogsWrapped = true;
  for (const name of ["confirm", "alert", "prompt"]) {
    const orig = window[name].bind(window);
    window[name] = (msg, ...rest) => orig(typeof msg === "string" ? translate(msg) : msg, ...rest);
  }
}

function applyToPage() {
  const html = document.documentElement;
  html.lang = lang === "ur" ? "ur" : "en";
  html.dir = lang === "ur" ? "rtl" : "ltr";
  if (lang === "ur") {
    addFonts();
    doTree(document.body);
    observer.observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ATTRS });
  } else {
    observer.disconnect();
    undoTree(document.body);
  }
}

export function setLang(next) {
  next = next === "ur" ? "ur" : "en";
  try { localStorage.setItem(KEY, next); } catch { /* private window: works until the page closes */ }
  if (next === lang) return;
  lang = next;
  cache.clear();
  applyToPage();
  listeners.forEach((fn) => fn(lang));
}

// Call once, before the screens are drawn
export function startLanguage() {
  lang = getLang();
  wrapDialogs();
  const html = document.documentElement;
  html.lang = lang === "ur" ? "ur" : "en";
  html.dir = lang === "ur" ? "rtl" : "ltr";
  if (lang === "ur") {
    addFonts();
    observer.observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ATTRS });
  }
  // another tab changed the language
  window.addEventListener("storage", (e) => { if (e.key === KEY) setLang(e.newValue); });
}
