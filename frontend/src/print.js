// Print with the paper size chosen in Settings > Company > Printing.
//   kind "receipt": sale receipts      kind "bill": monthly bills, statements, settlements
// The printed part (#print-area) is copied into its own box on the page, and the page size is set
// to fit it, so a small receipt printer gets exactly one receipt-long strip with no blank paper.
import { companyNow } from "./company.js";

export const PRINT_SIZES = [
  ["SMALL_80", "Small receipt printer (80 mm)"],
  ["SMALL_58", "Small receipt printer (58 mm)"],
  ["A4", "Full page (A4)"],
];
const WIDTH_MM = { SMALL_80: 80, SMALL_58: 58 };

export function printDoc(kind = "bill") {
  const c = companyNow();
  const size = kind === "receipt" ? c.receipt_print || "SMALL_80" : c.bill_print || "A4";
  const src = document.getElementById("print-area");
  if (!src) { window.print(); return; }

  const root = document.createElement("div");
  root.id = "print-root";
  root.dataset.size = size;
  root.appendChild(src.cloneNode(true));
  document.body.appendChild(root);

  const style = document.createElement("style");
  if (WIDTH_MM[size]) {
    // height of the tallest page (one bill per page when printing several), in mm, plus a little to tear off
    const pages = root.querySelectorAll(".bills-print > .bill");
    const tallest = pages.length ? Math.max(...[...pages].map((p) => p.scrollHeight)) : root.firstElementChild.scrollHeight;
    const mm = Math.ceil((tallest * 25.4) / 96) + 8;
    style.textContent = `@page { size: ${WIDTH_MM[size]}mm ${mm}mm; margin: 0; }`;
  } else {
    style.textContent = "@page { size: A4; margin: 12mm; }";
  }
  document.head.appendChild(style);
  document.documentElement.dataset.print = size;
  document.documentElement.classList.add("printing");

  const done = () => {
    window.removeEventListener("afterprint", done);
    root.remove(); style.remove();
    delete document.documentElement.dataset.print;
    document.documentElement.classList.remove("printing");
  };
  window.addEventListener("afterprint", done);
  window.print();
}
