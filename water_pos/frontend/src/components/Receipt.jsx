import { rs, dateTime, balanceLabel } from "../format.js";
import { logoUrl, useCompany } from "../company.js";

const MODE = { DEPOSIT: "on deposit", LOAN: "on loan", SOLD: "sold" };

// Laid out for 80mm thermal paper (72mm printable). Printed with window.print().
export default function Receipt({ sale, cashier }) {
  const company = useCompany();
  const logo = logoUrl(company);
  return (
    <div className="receipt" id="print-area">
      <div className="receipt__center">
        {logo && <img className="receipt__logo" src={logo} alt="" />}
        <strong className="receipt__shop">{sale.company_name || company.name || sale.branch}</strong>
        <div>{sale.branch}{sale.branch_address ? `, ${sale.branch_address}` : ""}</div>
        {sale.branch_phone && <div>Tel {sale.branch_phone}</div>}
        {sale.company_ntn && <div>NTN {sale.company_ntn}{sale.company_strn ? ` · STRN ${sale.company_strn}` : ""}</div>}
        <div>{sale.invoice_no}</div>
        <div>{dateTime(sale.created_at)}</div>
        <div>Cashier: {cashier}</div>
        {sale.customer_name && <div>Customer: {sale.customer_name}</div>}
        {sale.status === "VOID" && <strong>*** VOID ***</strong>}
      </div>

      <table className="receipt__lines">
        <tbody>
          {sale.lines.map((l) => (
            <tr key={l.line_no}>
              <td>
                {l.product}
                <div className="receipt__sub">{l.qty} × {rs(l.unit_price)}</div>
                {(l.empties_returned > 0 || l.bottles_issued > 0) && (
                  <div className="receipt__sub">
                    Empties in {l.empties_returned}
                    {l.bottles_issued > 0 && `, ${l.bottles_issued} bottle(s) ${MODE[l.issue_mode] || ""}`}
                  </div>
                )}
                {Number(l.deposit_amount) > 0 && <div className="receipt__sub">Deposit {rs(l.deposit_amount)}</div>}
                {Number(l.bottle_amount) > 0 && <div className="receipt__sub">Bottles {rs(l.bottle_amount)}</div>}
              </td>
              <td className="num">
                {rs(Number(l.line_amount) + Number(l.deposit_amount) + Number(l.bottle_amount))}
              </td>
            </tr>
          ))}
        </tbody>
      </table>

      <table className="receipt__totals">
        <tbody>
          {Number(sale.discount_total) > 0 && <tr><td>Discount</td><td className="num">−{rs(sale.discount_total)}</td></tr>}
          {Number(sale.deposit_total) > 0 && <tr><td>Deposit</td><td className="num">{rs(sale.deposit_total)}</td></tr>}
          <tr className="receipt__grand"><td>Total</td><td className="num">{rs(sale.grand_total)}</td></tr>
          {sale.payments.map((p, i) => (
            <tr key={i}><td>Paid ({p.method.toLowerCase()})</td><td className="num">{rs(p.amount)}</td></tr>
          ))}
          {Number(sale.balance_due) > 0 && <tr><td>On account</td><td className="num">{rs(sale.balance_due)}</td></tr>}
        </tbody>
      </table>

      {sale.customer_id && (
        <div className="receipt__center receipt__account">
          <div>{balanceLabel(sale.customer_balance).text}</div>
          <div>Our bottles with you: {sale.bottles_held}</div>
          {Number(sale.bottles_owned) > 0 && <div>Your own bottles: {sale.bottles_owned}</div>}
        </div>
      )}
      <div className="receipt__center receipt__thanks">{sale.receipt_footer || "Thank you"}</div>
    </div>
  );
}
