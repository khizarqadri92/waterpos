import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "@fontsource/ibm-plex-sans/400.css";
import "@fontsource/ibm-plex-sans/500.css";
import "@fontsource/ibm-plex-sans/600.css";
import "@fontsource/ibm-plex-sans/700.css";
import "../styles.css";
import "./customer.css";
import CustomerApp from "./CustomerApp.jsx";
import { applyMode, applyTheme } from "../theme.js";
import { startLanguage } from "../i18n/index.js";
import { registerServiceWorker } from "../pwa.js";

try { applyTheme(localStorage.getItem("waterpos.theme")); } catch { applyTheme("ocean"); }
applyMode();
registerServiceWorker();
startLanguage();

createRoot(document.getElementById("root")).render(
  <StrictMode>
    <CustomerApp />
  </StrictMode>
);
