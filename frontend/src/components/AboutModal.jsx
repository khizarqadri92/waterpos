import Modal from "./Modal.jsx";
import { useCompany } from "../company.js";
import { APP_VERSION } from "../version.js";

export const ZURIKH_URL = "https://www.zurikhtech.com";

// "Powered by Zurikh Technologies" (a link, never underlined)
export function PoweredBy({ className = "" }) {
  return (
    <a className={`powered-by ${className}`} href={ZURIKH_URL} target="_blank" rel="noreferrer">
      <span>Powered by</span>
      <img src="/zurikh-logo.png" alt="" width="18" height="18" />
      <strong>Zurikh Technologies</strong>
    </a>
  );
}

// About: who made Water POS, the version, and the notice against illegal use
export default function AboutModal({ onClose }) {
  const company = useCompany();
  const year = new Date().getFullYear();
  return (
    <Modal title="About" onClose={onClose} wide>
      <div className="about">
        <div className="about__brand">
          <img src="/zurikh-logo.png" alt="Zurikh Technologies logo" className="about__logo" />
          <div>
            <h2>Zurikh Technologies</h2>
            <p className="muted">Makers of Water POS</p>
            <a className="about__link" href={ZURIKH_URL} target="_blank" rel="noreferrer">www.zurikhtech.com</a>
          </div>
        </div>

        <dl className="about__facts">
          <div><dt>Product</dt><dd>Water POS: counter, bottles, khata, deliveries and riders</dd></div>
          <div><dt>Licensed to</dt><dd>{company.name || "This business"}</dd></div>
          <div><dt>Version</dt><dd>{APP_VERSION}</dd></div>
          <div><dt>Apps</dt><dd>Staff Portal · Rider App · Customer Portal</dd></div>
        </dl>

        <section className="about__legal" aria-labelledby="about-legal">
          <h3 id="about-legal">Copyright and legal notice</h3>
          <p>
            Copyright © {year} Zurikh Technologies. All rights reserved. Water POS, its source code, database design, screens,
            mobile apps and documentation are the intellectual property of Zurikh Technologies. They are licensed, not sold,
            to the business named above, for its own use only.
          </p>
          <p>
            Without written permission from Zurikh Technologies, nobody may copy, resell, rent, sub-license or share this
            software or its access with another business, change or reverse engineer it, remove this notice, or use it in any
            other unauthorised way.
          </p>
          <p className="about__warning">
            Illegal or unauthorised use will be pursued under the laws of Pakistan, including the Copyright Ordinance, 1962 and
            the Prevention of Electronic Crimes Act, 2016. The person or business responsible will be held liable for damages
            and penalties of up to <strong>PKR 100,000,000 (one hundred million rupees)</strong>, in addition to legal costs.
          </p>
          <p className="muted">To report misuse or ask about a licence, contact Zurikh Technologies through {" "}
            <a className="about__link" href={ZURIKH_URL} target="_blank" rel="noreferrer">www.zurikhtech.com</a>.</p>
        </section>
      </div>
    </Modal>
  );
}
