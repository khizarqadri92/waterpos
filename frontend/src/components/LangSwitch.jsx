import { useEffect, useState } from "react";
import { LANGS, currentLang, onLangChange, setLang } from "../i18n/index.js";

// English / اردو. Saved in this browser only, so each person chooses for themselves.
export default function LangSwitch({ className = "" }) {
  const [lang, set] = useState(currentLang);
  useEffect(() => onLangChange(set), []);
  return (
    <div className={`lang-switch ${className}`} role="radiogroup" aria-label="Language" translate="no">
      {LANGS.map(([id, label]) => (
        <button key={id} type="button" role="radio" aria-checked={lang === id} lang={id}
                className={lang === id ? "is-on" : ""} onClick={() => setLang(id)}>
          {label}
        </button>
      ))}
    </div>
  );
}
