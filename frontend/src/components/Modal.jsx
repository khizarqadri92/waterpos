import { useEffect, useRef } from "react";
import { createPortal } from "react-dom";

export default function Modal({ title, onClose, children, wide = false, xl = false, footer }) {
  const ref = useRef(null);

  useEffect(() => {
    // windows close only with their × (or their own buttons): a click outside or Esc does not close them,
    // so a half-filled form is never lost by accident
    // keep focus if a child already took it (autoFocus); otherwise focus the first
    // field in the body, or the main footer button (so Enter = "New sale")
    const box = ref.current;
    if (box && !box.contains(document.activeElement)) {
      const target =
        box.querySelector(".modal__body input, .modal__body select, .modal__body textarea") ||
        box.querySelector(".modal__foot .btn--primary") ||
        box.querySelector(".modal__body button");
      target?.focus();
    }
  }, []);

  // Rendered at the end of <body>, so it always sits on top of the page:
  // a modal opened from the menu is never covered by sticky panels such as the reports list.
  return createPortal(
    <div className="modal-backdrop">
      <div className={`modal ${wide ? "modal--wide" : ""} ${xl ? "modal--xl" : ""}`} role="dialog" aria-modal="true" aria-label={title} ref={ref}>
        <header className="modal__head">
          <h2>{title}</h2>
          {onClose && (
            <button className="icon-btn" onClick={onClose} aria-label="Close">
              ×
            </button>
          )}
        </header>
        <div className="modal__body">{children}</div>
        {footer && <footer className="modal__foot">{footer}</footer>}
      </div>
    </div>,
    document.body,
  );
}
