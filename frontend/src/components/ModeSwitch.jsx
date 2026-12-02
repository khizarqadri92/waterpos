import { useState } from "react";
import { applyMode, getModeChoice, resolvedMode } from "../theme.js";
import Icon from "./Icon.jsx";

const CHOICES = [["light", "Light", "sun"], ["dark", "Dark", "moon"], ["system", "Auto", "monitor"]];

// Light / Dark / Auto (follows the computer or phone setting)
export default function ModeSwitch() {
  const [mode, setMode] = useState(getModeChoice);
  const pick = (m) => { applyMode(m); setMode(m); };
  return (
    <div className="mode-switch" role="radiogroup" aria-label="Appearance">
      {CHOICES.map(([id, label, icon]) => (
        <button key={id} type="button" role="radio" aria-checked={mode === id} title={id === "system" ? "Follow this device" : `${label} mode`}
                className={mode === id ? "is-on" : ""} onClick={() => pick(id)}>
          <Icon name={icon} size={15} /><span>{label}</span>
        </button>
      ))}
    </div>
  );
}

// One button for small screens: switches between light and dark
export function ModeToggle({ className = "" }) {
  const [, setN] = useState(0);
  const dark = resolvedMode() === "dark";
  return (
    <button type="button" className={className} aria-label={dark ? "Switch to light mode" : "Switch to dark mode"}
            onClick={() => { applyMode(dark ? "light" : "dark"); setN((n) => n + 1); }}>
      <Icon name={dark ? "sun" : "moon"} size={18} />
    </button>
  );
}
