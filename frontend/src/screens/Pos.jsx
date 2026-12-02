import { useCallback, useEffect, useRef, useState } from "react";
import { printDoc } from "../print.js";
import { api, newIdempotencyKey } from "../api.js";
import { cartProblems, cartTotals, isWater, newLine, toApiLines } from "../cart.js";
import { can, rs } from "../format.js";
import Icon from "../components/Icon.jsx";
import Cart from "../components/Cart.jsx";
import CustomerBar from "../components/CustomerBar.jsx";
import Modal from "../components/Modal.jsx";
import NewCustomerModal from "../components/NewCustomerModal.jsx";
import PaymentModal from "../components/PaymentModal.jsx";
import DeliveryOrderModal from "../components/DeliveryOrderModal.jsx";
import BottleStrip from "../components/BottleStrip.jsx";
import CloseDayModal from "../components/CloseDayModal.jsx";
import { deliveryFee } from "../deliveryFee.js";
import ProductGrid from "../components/ProductGrid.jsx";
import Receipt from "../components/Receipt.jsx";
import ReceivePaymentModal from "../components/ReceivePaymentModal.jsx";
import ReturnBottlesModal from "../components/ReturnBottlesModal.jsx";
import ScheduleModal from "../components/ScheduleModal.jsx";

function feeText(info) {
  if (!info?.active) return "No delivery charge";
  const f = info.fixed?.active ? Number(info.fixed.price) : 0;
  const b = info.per_bottle?.active ? Number(info.per_bottle.price) : 0;
  const parts = [f > 0 && `${rs(f)}`, b > 0 && `${rs(b)} per bottle`].filter(Boolean);
  return parts.length ? `+ ${parts.join(" + ")}` : "Free delivery";
}

export default function Pos({ user, branch, active, onSaleSaved }) {
  const branchId = branch.branch_id;
  const [products, setProducts] = useState([]);
  const [loadingProducts, setLoadingProducts] = useState(true);
  const [customer, setCustomer] = useState(null);
  const [lines, setLines] = useState([]);
  const [discount, setDiscount] = useState("");
  const [paying, setPaying] = useState(false);
  const [payBusy, setPayBusy] = useState(false);
  const [payError, setPayError] = useState("");
  const [receipt, setReceipt] = useState(null);
  const [newCustomer, setNewCustomer] = useState(false);
  const [notice, setNotice] = useState("");
  const [accountAction, setAccountAction] = useState(null); // "payment" | "return"
  const [fulfil, setFulfil] = useState("PICKUP");          // PICKUP | DELIVERY
  const [feeInfo, setFeeInfo] = useState(null);             // home delivery charge for this customer
  const [waive, setWaive] = useState(false);
  const [placed, setPlaced] = useState(null);
  const [closingDay, setClosingDay] = useState(false);               // delivery order just placed

  // One key per checkout. Kept across retries so a lost response can't create a
  // second invoice; dropped as soon as the cart changes or the sale completes.
  const saleKey = useRef(null);
  useEffect(() => {
    saleKey.current = null;
  }, [lines, customer, discount]);

  const loadProducts = useCallback(async (customerId) => {
    setLoadingProducts(true);
    try {
      const list = await api.posProducts(branchId, customerId);
      setProducts(list);
      // refresh price / stock on lines already in the cart
      const byId = new Map(list.map((p) => [p.product_id, p]));
      setLines((ls) => ls.map((l) => (byId.has(l.key) ? { ...l, product: byId.get(l.key) } : l)));
    } catch (err) {
      setNotice(err.message);
    } finally {
      setLoadingProducts(false);
    }
  }, [branchId]);

  useEffect(() => {
    loadProducts(null);
  }, [loadProducts]);

  // bottles on riders' vehicles; stock is checked again every 30 s, so deliveries and unloading show up here
  const [vehicles, setVehicles] = useState(null);
  const custRef = useRef(null);
  useEffect(() => {
    const tick = () => {
      api.vehicleStock(branchId).then(setVehicles).catch(() => {});
      if (document.visibilityState === "visible") {
        api.posProducts(branchId, custRef.current).then((list) => {
          setProducts(list);
          const byId = new Map(list.map((p) => [p.product_id, p]));
          setLines((ls) => ls.map((l) => (byId.has(l.key) ? { ...l, product: byId.get(l.key) } : l)));
        }).catch(() => {});
      }
    };
    api.vehicleStock(branchId).then(setVehicles).catch(() => {});
    const t = setInterval(tick, 30000);
    return () => clearInterval(t);
  }, [branchId]);

  // delivery charge depends on the customer (price lists can make it free)
  const customerId = customer?.customer_id ?? null;
  custRef.current = customerId;
  useEffect(() => {
    api.deliveryCharge(branchId, customerId).then(setFeeInfo).catch(() => setFeeInfo(null));
  }, [branchId, customerId]);

  async function selectCustomer(id) {
    try {
      const c = await api.getCustomer(id);
      setCustomer(c);
      setLines((ls) => ls.map((l) => (isWater(l.product) && l.mode === "SOLD" ? { ...l, mode: "DEPOSIT" } : l)));
      loadProducts(id);
    } catch (err) {
      setNotice(err.message);
    }
  }

  function clearCustomer() {
    setCustomer(null);
    setLines((ls) =>
      ls.map((l) => ({ ...l, mode: "SOLD", empties: Math.min(l.empties, isWater(l.product) ? l.qty : 0) }))
    );
    loadProducts(null);
  }

  function addProduct(p) {
    setLines((ls) => {
      const existing = ls.find((l) => l.key === p.product_id);
      if (!existing) return [...ls, newLine(p, !!customer)];
      return ls.map((l) =>
        l.key === p.product_id
          ? { ...l, qty: l.qty + 1, empties: isWater(p) && l.empties === l.qty ? l.empties + 1 : l.empties }
          : l
      );
    });
  }

  const changeLine = (key, patch) => setLines((ls) => ls.map((l) => (l.key === key ? { ...l, ...patch } : l)));
  const removeLine = (key) => setLines((ls) => ls.filter((l) => l.key !== key));
  const resetSale = () => { setLines([]); setDiscount(""); };

  const delivery = fulfil === "DELIVERY";
  const fee = {
    ...deliveryFee(feeInfo, lines.map((l) => ({ kind: l.product.kind, qty: l.qty, mode: l.mode, empties: l.empties })), waive),
    canWaive: can(user, "sales.discount"),
  };
  if (!delivery) fee.amount = 0;
  // home delivery: refills are priced as an exchange here; how the empties come back is chosen when placing the order
  const shownLines = delivery
    ? lines.map((l) => (l.product.kind === "WATER_RETURNABLE" ? { ...l, empties: l.qty } : l))
    : lines;
  const totals = cartTotals(shownLines, delivery ? 0 : discount);
  const grand = totals.total + fee.amount;
  // phones: the "View sale" bar hides while the sale itself is on screen
  const [cartInView, setCartInView] = useState(false);
  useEffect(() => {
    const el = document.getElementById("pos-cart");
    if (!el || !("IntersectionObserver" in window)) return undefined;
    const io = new IntersectionObserver(([e]) => setCartInView(e.isIntersecting), { threshold: 0.15 });
    io.observe(el);
    return () => io.disconnect();
  }, []);
  const problems = delivery ? [] : cartProblems(lines, customer);
  const canCharge = lines.length > 0 && problems.length === 0;

  // Charge = pay now; Put on khata = the customer pays later (khata customers only)
  const khataAllowed = !!customer && !delivery && customer.billing_mode !== "PAY_NOW" && can(user, "sales.credit");
  function openPayment(start = "PAY") {
    if (!canCharge) return;
    if (start === "KHATA" && !khataAllowed) return;
    setPayError("");
    setPaying(start);
  }

  // F9 = charge
  useEffect(() => {
    const onKey = (e) => {
      if (e.key === "F9" && active && !paying && !receipt) { e.preventDefault(); openPayment("PAY"); }
      if (e.key === "F8" && active && !paying && !receipt && khataAllowed) { e.preventDefault(); openPayment("KHATA"); }
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  });

  async function completeSale(payments) {
    setPayBusy(true);
    setPayError("");
    saleKey.current ||= newIdempotencyKey();
    try {
      const sale = await api.createSale(
        branchId,
        {
          customer_id: customer?.customer_id ?? null,
          lines: toApiLines(lines),
          payments,
          discount: Number(discount) || 0,
          channel: "COUNTER",
        },
        saleKey.current
      );
      setPaying(false);
      setReceipt(sale);
      resetSale();
      saleKey.current = null;
      onSaleSaved?.();
      loadProducts(customer?.customer_id ?? null);
      if (customer) setCustomer(await api.getCustomer(customer.customer_id));
    } catch (err) {
      setPayError(
        err.code === "NETWORK"
          ? "Can't reach the server. Press Complete sale again; the sale won't be recorded twice."
          : err.message
      );
    } finally {
      setPayBusy(false);
    }
  }

  async function refreshCustomer() {
    if (customer) setCustomer(await api.getCustomer(customer.customer_id));
  }

  return (
    <div className="counter-screen">
      <CustomerBar
        branchId={branchId}
        visible={active}
        customer={customer}
        onSelect={selectCustomer}
        onClear={clearCustomer}
        onNew={can(user, "customers.create") ? () => setNewCustomer(true) : null}
        onReceivePayment={can(user, "payments.receive") ? () => setAccountAction("payment") : null}
        onReturnBottles={can(user, "bottles.return") ? () => setAccountAction("return") : null}
        onSchedule={can(user, "deliveries.recurring") ? () => setAccountAction("schedule") : null}
        onCloseDay={can(user, "day.close") ? () => setClosingDay(true) : null}
      />

      {notice && (
        <p className="alert alert--error pos__notice" role="alert">
          {notice} <button className="link-btn" onClick={() => setNotice("")}>Dismiss</button>
        </p>
      )}

      {lines.length > 0 && !cartInView && (
        <button type="button" className="pos-cartbar" onClick={() => document.getElementById("pos-cart")?.scrollIntoView({ behavior: "smooth", block: "start" })}>
          <span><b>{lines.reduce((a, l) => a + l.qty, 0)} item{lines.reduce((a, l) => a + l.qty, 0) === 1 ? "" : "s"}</b>{customer ? ` · ${customer.full_name}` : " · walk-in"}</span>
          <span className="pos-cartbar__go">{rs(grand)} · View sale</span>
        </button>
      )}
      <div className="pos__body">
        <div className="catalog-col">
        <BottleStrip products={products} vehicles={vehicles} />
        <ProductGrid products={products} onAdd={addProduct} loading={loadingProducts}
                     inCart={Object.fromEntries(lines.map((l) => [l.key, l.qty]))} />
        </div>
        <div className="cart-col" id="pos-cart">
        <div className="fulfil" role="radiogroup" aria-label="How does the customer get it">
          <button type="button" role="radio" aria-checked={!delivery} className={!delivery ? "is-on" : ""} onClick={() => setFulfil("PICKUP")}>
            <Icon name="counter" size={18} /><span><strong>Self pick-up</strong><small>Regular price</small></span>
          </button>
          <button type="button" role="radio" aria-checked={delivery} className={delivery ? "is-on" : ""}
                  disabled={!can(user, "deliveries.manage")} onClick={() => setFulfil("DELIVERY")}>
            <Icon name="truck" size={18} /><span><strong>Home delivery</strong>
              <small>{feeText(feeInfo)}</small></span>
          </button>
        </div>
        <Cart
          lines={shownLines}
          hasCustomer={!!customer}
          discount={discount}
          delivery={delivery ? fee : null}
          onWaive={setWaive}
          onDiscount={can(user, "sales.discount") && !delivery ? setDiscount : null}
          onChange={changeLine}
          onRemove={removeLine}
          onClear={resetSale}
          onCharge={() => openPayment("PAY")}
          onKhata={khataAllowed ? () => openPayment("KHATA") : null}
          problems={problems}
          canCharge={canCharge}
        />
        </div>
      </div>

      {paying && delivery && (
        <DeliveryOrderModal
          branchId={branchId}
          customer={customer}
          lines={lines}
          fee={fee}
          total={grand}
          canPayNow={can(user, "payments.receive")}
          canKhata={can(user, "sales.credit")}
          onClose={() => setPaying(false)}
          onDone={(res, money) => {
            setPaying(false);
            setPlaced({ ...res, ...money, customer: customer.full_name });
            resetSale(); setWaive(false); setFulfil("PICKUP");
            clearCustomer();                     // ready for the next customer
            onSaleSaved?.();
          }}
        />
      )}

      {placed && (
        <Modal title="Delivery order placed" onClose={() => setPlaced(null)}
               footer={<button className="btn btn--primary" onClick={() => setPlaced(null)}>New sale</button>}>
          <div className="pay">
            <p className="placed__no">{placed.order_no}</p>
            <p>For <strong>{placed.customer}</strong>, total {rs(placed.total)}.</p>
            <p>{placed.payment_plan === "KHATA" ? "It goes on the customer's khata when delivered. The rider collects nothing." : placed.paid > 0
              ? (placed.paid >= placed.total ? `Paid ${rs(placed.paid)} at the counter. The rider collects nothing.`
                                             : `Paid ${rs(placed.paid)} now. The rider collects ${rs(placed.total - placed.paid)}.`)
              : "The rider collects the money on delivery."}</p>
            <p className="muted">It is on the Deliveries screen, ready to give to a rider.</p>
          </div>
        </Modal>
      )}

      {paying && !delivery && (
        <PaymentModal
          total={totals.total}
          customer={customer}
          canKhata={can(user, "sales.credit")}
          canOpenKhata={can(user, "customers.credit")}
          onOpenKhata={async (mode, limit) => { await api.setCustomerKhata(customer.customer_id, mode, limit); await refreshCustomer(); }}
          busy={payBusy}
          error={payError}
          onSubmit={completeSale}
          onClose={() => setPaying(false)}
          start={paying === "KHATA" ? "KHATA" : "PAY"}
        />
      )}

      {receipt && (
        <Modal
          title="Sale complete"
          onClose={() => setReceipt(null)}
          footer={
            <>
              <button className="btn btn--ghost" onClick={() => printDoc("receipt")}>Print receipt</button>
              <button className="btn btn--primary" onClick={() => setReceipt(null)}>New sale</button>
            </>
          }
        >
          <Receipt sale={receipt} cashier={user.full_name} />
        </Modal>
      )}

      {accountAction === "payment" && customer && (
        <ReceivePaymentModal
          branchId={branchId}
          customer={customer}
          onClose={() => setAccountAction(null)}
          onDone={() => { refreshCustomer(); onSaleSaved?.(); }}
        />
      )}

      {accountAction === "return" && customer && (
        <ReturnBottlesModal
          branchId={branchId}
          customer={customer}
          onClose={() => setAccountAction(null)}
          onDone={() => { refreshCustomer(); loadProducts(customer.customer_id); onSaleSaved?.(); }}
        />
      )}

      {accountAction === "schedule" && customer && (
        <ScheduleModal customer={customer} onClose={() => setAccountAction(null)} />
      )}

      {newCustomer && (
        <NewCustomerModal
          canCredit={can(user, "customers.credit")}
          canPrices={can(user, "prices.manage")}
          branchId={branchId}
          onClose={() => setNewCustomer(false)}
          onCreated={(id) => { setNewCustomer(false); selectCustomer(id); }}
        />
      )}
      {closingDay && <CloseDayModal user={user} branch={branch} onClose={() => setClosingDay(false)} />}
    </div>
  );
}
