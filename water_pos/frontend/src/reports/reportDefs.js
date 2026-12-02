// Every report the Reports screen offers. The database (api.run_report) returns rows;
// this file says how to show them: columns, formats, totals, filters and who may see them.
//
// column: { key, label, type, total?, summary?, wrap? }
//   type: text | date | datetime | money | int | pct | signedMoney | signedInt | enum:<name> | bool
//   total: add a totals row; summary: also show as a headline figure
// date: "range" (from - to), "none" (as of now) or "single" (one day)

export const ENUMS = {
  method: { CASH: "Cash", JAZZCASH: "JazzCash", EASYPAISA: "Easypaisa", CARD: "Card", BANK: "Bank transfer" },
  channel: { COUNTER: "Counter", DELIVERY: "Delivery" },
  status: { COMPLETED: "Completed", VOID: "Voided" },
  kind: { WATER_RETURNABLE: "Refill", WATER_NEW_BOTTLE: "New bottle + water", CONTAINER: "Bottle", RETAIL: "Product", MATERIAL: "Material" },
  state: { FILLED: "Filled", EMPTY: "Empty", DAMAGED: "Damaged", GOOD: "In stock" },
  movement: {
    SALE: "Sold", EMPTY_RETURN: "Empties back", REFILL_CONSUME: "Used for refill", REFILL_PRODUCE: "Refilled",
    MATERIAL_CONSUME: "Used in refill", PURCHASE: "Received", DAMAGE: "Damaged", ADJUSTMENT: "Correction",
    OPENING: "Opening stock", VOID_REVERSAL: "Void / cancel", TRANSFER_IN: "Transfer in", TRANSFER_OUT: "Transfer out",
    LOAD: "Loaded on vehicle", UNLOAD: "Unloaded",
  },
  refund: { NONE: "Kept", CASH: "Cash", ACCOUNT: "To account" },
  paid_from: { CASH_DRAWER: "Cash drawer", BANK: "Bank / JazzCash", OWNER: "Owner" },
  transfer: { DISPATCHED: "On the way", RECEIVED: "Received", CANCELLED: "Cancelled" },
  ctype: { HOME: "Home", CORPORATE: "Office", WALK_IN: "Shop regular" },
};

const VIEW = ["reports.view"];
const MONEY = ["reports.money"];
const STOCK = ["reports.view", "stock.view"];
const DELIV = ["reports.view", "deliveries.view"];

const F = {
  channel: { key: "channel", label: "Channel", options: "channel" },
  user: { key: "user_id", label: "Person", options: "users" },
  status: { key: "status", label: "Status", options: "status" },
  method: { key: "method", label: "Method", options: "method" },
  category: { key: "category_id", label: "Expense type", options: "expense_categories" },
  paidFrom: { key: "paid_from", label: "Paid from", options: "paid_from" },
  product: { key: "product_id", label: "Item", options: "products" },
  movement: { key: "movement_type", label: "Movement", options: "movement" },
};

export const GROUPS = [
  {
    name: "Sales",
    reports: [
      { code: "daily_sales", title: "Daily sales", date: "range", perms: VIEW, filters: [F.channel],
        description: "Sales day by day: discounts, deposits, money taken and credit given.",
        columns: [
          { key: "day", label: "Date", type: "date" }, { key: "invoices", label: "Sales", type: "int", total: true },
          { key: "gross", label: "Gross", type: "money", total: true }, { key: "discounts", label: "Discounts", type: "money", total: true },
          { key: "net", label: "Net sales", type: "money", total: true, summary: true },
          { key: "deposits", label: "Deposits", type: "money", total: true }, { key: "total", label: "Billed", type: "money", total: true },
          { key: "paid", label: "Paid", type: "money", total: true, summary: true },
          { key: "credit", label: "On credit", type: "money", total: true, summary: true },
          { key: "voided", label: "Voided", type: "int", total: true },
        ] },
      { code: "sales_by_product", title: "Sales by product", date: "range", perms: VIEW, filters: [F.channel],
        description: "Quantity and value sold of every product, with bottles in and out.",
        columns: [
          { key: "product", label: "Product" }, { key: "kind", label: "Type", type: "enum:kind" },
          { key: "qty", label: "Qty", type: "int", total: true, summary: true }, { key: "empties_in", label: "Empties in", type: "int", total: true },
          { key: "bottles_out", label: "Bottles out", type: "int", total: true },
          { key: "amount", label: "Sales", type: "money", total: true, summary: true }, { key: "deposits", label: "Deposits", type: "money", total: true },
          { key: "avg_price", label: "Avg price", type: "money" }, { key: "invoices", label: "Invoices", type: "int" },
        ] },
      { code: "sales_by_customer", title: "Sales by customer", date: "range", perms: VIEW,
        description: "Who bought how much, what they paid and what went on credit.",
        columns: [
          { key: "customer", label: "Customer" }, { key: "phone", label: "Phone" }, { key: "invoices", label: "Sales", type: "int", total: true },
          { key: "net", label: "Net sales", type: "money", total: true, summary: true }, { key: "deposits", label: "Deposits", type: "money", total: true },
          { key: "paid", label: "Paid", type: "money", total: true }, { key: "credit", label: "On credit", type: "money", total: true },
          { key: "last_sale", label: "Last sale", type: "datetime" },
        ] },
      { code: "sales_register", title: "Sales register", date: "range", perms: VIEW, filters: [F.channel, F.user, F.status],
        description: "Every invoice with its items, payment and status.",
        columns: [
          { key: "created_at", label: "Time", type: "datetime" }, { key: "invoice_no", label: "Invoice" }, { key: "customer", label: "Customer" },
          { key: "channel", label: "Channel", type: "enum:channel" }, { key: "cashier", label: "By" }, { key: "items", label: "Items", wrap: true },
          { key: "net", label: "Net", type: "money", total: true }, { key: "deposits", label: "Deposit", type: "money", total: true },
          { key: "total", label: "Total", type: "money", total: true, summary: true }, { key: "paid", label: "Paid", type: "money", total: true },
          { key: "due", label: "Due", type: "money", total: true }, { key: "status", label: "Status", type: "enum:status" },
        ] },
      { code: "sales_by_user", title: "Sales by staff", date: "range", perms: VIEW,
        description: "Sales, discounts and voids per cashier and rider.",
        columns: [
          { key: "person", label: "Person" }, { key: "invoices", label: "Sales", type: "int", total: true },
          { key: "net", label: "Net sales", type: "money", total: true, summary: true }, { key: "discounts", label: "Discounts", type: "money", total: true },
          { key: "paid", label: "Money taken", type: "money", total: true }, { key: "voided", label: "Voided", type: "int", total: true },
        ] },
      { code: "sales_by_hour", title: "Busy hours", date: "range", perms: VIEW,
        description: "Sales per hour of the day, to plan staff and refilling.",
        columns: [
          { key: "time", label: "Hour" }, { key: "invoices", label: "Sales", type: "int", total: true },
          { key: "net", label: "Net sales", type: "money", total: true, summary: true }, { key: "avg_sale", label: "Average sale", type: "money" },
        ] },
      { code: "voided_sales", title: "Voided sales", date: "range", perms: VIEW,
        description: "Cancelled invoices, who cancelled them and why.",
        columns: [
          { key: "created_at", label: "Sold at", type: "datetime" }, { key: "invoice_no", label: "Invoice" }, { key: "customer", label: "Customer" },
          { key: "total", label: "Total", type: "money", total: true, summary: true }, { key: "reason", label: "Reason", wrap: true },
          { key: "voided_by", label: "Voided by" }, { key: "voided_at", label: "Voided at", type: "datetime" },
        ] },
    ],
  },
  {
    name: "Money",
    reports: [
      { code: "cash_drawer", title: "Cash drawer & closing", date: "single", perms: ["reports.view", "day.close"], special: true,
        description: "Cash that should be in the drawer for one day, and closing the day." },
      { code: "collections", title: "Money received", date: "range", perms: VIEW, filters: [F.method, F.user],
        description: "Every payment received: at the counter, on delivery and against accounts.",
        columns: [
          { key: "received_at", label: "Time", type: "datetime" }, { key: "reference", label: "For" }, { key: "customer", label: "Customer" },
          { key: "method", label: "Method", type: "enum:method" }, { key: "transaction_id", label: "Transaction ID" },
          { key: "received_by", label: "Received by" }, { key: "amount", label: "Amount", type: "money", total: true, summary: true },
        ] },
      { code: "collections_by_method", title: "Money by method and person", date: "range", perms: VIEW,
        description: "Cash, JazzCash, Easypaisa, card and bank per person: for checking against the drawer and accounts.",
        columns: [
          { key: "method", label: "Method", type: "enum:method" }, { key: "received_by", label: "Received by" },
          { key: "payments", label: "Payments", type: "int", total: true }, { key: "amount", label: "Amount", type: "money", total: true, summary: true },
        ] },
      { code: "day_closings", title: "Day closings", date: "range", perms: MONEY,
        description: "Each closed day: cash expected, counted and the difference.",
        columns: [
          { key: "day", label: "Date", type: "date" }, { key: "expected", label: "Expected", type: "money", total: true },
          { key: "counted", label: "Counted", type: "money", total: true }, { key: "difference", label: "Difference", type: "signedMoney", total: true, summary: true },
          { key: "cash_left", label: "Left in drawer", type: "money" }, { key: "closed_by", label: "Closed by" },
          { key: "closed_at", label: "Closed at", type: "datetime" }, { key: "notes", label: "Note", wrap: true },
        ] },
      { code: "expenses", title: "Expenses", date: "range", perms: VIEW, filters: [F.category, F.paidFrom],
        description: "Every expense with its type and how it was paid.",
        columns: [
          { key: "day", label: "Date", type: "date" }, { key: "expense_no", label: "Number" }, { key: "category", label: "Type" },
          { key: "description", label: "Note", wrap: true }, { key: "paid_from", label: "Paid from", type: "enum:paid_from" },
          { key: "recorded_by", label: "By" }, { key: "amount", label: "Amount", type: "money", total: true, summary: true },
        ] },
      { code: "expenses_by_category", title: "Expenses by type", date: "range", perms: VIEW,
        description: "Where the money goes.",
        columns: [
          { key: "category", label: "Type" }, { key: "entries", label: "Entries", type: "int", total: true },
          { key: "amount", label: "Amount", type: "money", total: true, summary: true }, { key: "share", label: "Share", type: "pct" },
        ] },
      { code: "profit_loss", title: "Sales minus expenses", date: "range", perms: MONEY,
        description: "Daily result. Deposits are not income; stock counts as a cost when it is paid for.",
        columns: [
          { key: "day", label: "Date", type: "date" }, { key: "sales", label: "Net sales", type: "money", total: true, summary: true },
          { key: "expenses", label: "Expenses", type: "money", total: true, summary: true },
          { key: "result", label: "Result", type: "signedMoney", total: true, summary: true },
        ] },
      { code: "receivables", title: "Customers who owe", date: "none", perms: MONEY,
        description: "Open account balances, with the last sale and payment.",
        columns: [
          { key: "customer", label: "Customer" }, { key: "phone", label: "Phone" }, { key: "area", label: "Area" },
          { key: "balance", label: "Owes", type: "money", total: true, summary: true }, { key: "credit_limit", label: "Credit limit", type: "money" },
          { key: "last_sale", label: "Last sale", type: "datetime" }, { key: "last_payment", label: "Last payment", type: "datetime" },
          { key: "days_since_payment", label: "Days since paying", type: "int" },
        ] },
      { code: "deposits_held", title: "Deposits we hold", date: "none", perms: MONEY,
        description: "Refundable bottle deposits per customer.",
        columns: [
          { key: "customer", label: "Customer" }, { key: "phone", label: "Phone" }, { key: "bottle", label: "Bottle" },
          { key: "bottles", label: "Bottles", type: "int", total: true }, { key: "deposit", label: "Deposit", type: "money", total: true, summary: true },
        ] },
    ],
  },
  {
    name: "Bottles",
    reports: [
      { code: "bottles_outstanding", title: "Who has our bottles", date: "none", perms: VIEW,
        description: "Our bottles with customers, the deposit held and the value not covered.",
        columns: [
          { key: "customer", label: "Customer" }, { key: "phone", label: "Phone" }, { key: "area", label: "Area" }, { key: "bottle", label: "Bottle" },
          { key: "held", label: "Bottles", type: "int", total: true, summary: true }, { key: "deposit", label: "Deposit", type: "money", total: true },
          { key: "not_covered", label: "Not covered", type: "money", total: true, summary: true },
          { key: "last_movement", label: "Last change", type: "datetime" },
        ] },
      { code: "bottle_movement", title: "Bottle movement", date: "range", perms: VIEW,
        description: "Full bottles out, empties back, bottles given and sold, day by day.",
        columns: [
          { key: "day", label: "Date", type: "date" }, { key: "full_out", label: "Full out", type: "int", total: true, summary: true },
          { key: "empties_with_sales", label: "Empties with sales", type: "int", total: true },
          { key: "returned", label: "Returned", type: "int", total: true },
          { key: "given_on_deposit_or_loan", label: "Given (deposit / loan)", type: "int", total: true },
          { key: "sold_to_customers", label: "Sold to customers", type: "int", total: true },
          { key: "net_with_customers", label: "Change with customers", type: "signedInt", total: true, summary: true },
        ] },
      { code: "bottle_returns", title: "Bottle returns", date: "range", perms: VIEW,
        description: "Bottles brought back and deposits refunded.",
        columns: [
          { key: "created_at", label: "Time", type: "datetime" }, { key: "return_no", label: "Number" }, { key: "customer", label: "Customer" },
          { key: "bottle", label: "Bottle" }, { key: "qty", label: "Bottles", type: "int", total: true, summary: true },
          { key: "damaged", label: "Damaged", type: "int", total: true }, { key: "refunded", label: "Refunded", type: "money", total: true, summary: true },
          { key: "refund_method", label: "Refund", type: "enum:refund" }, { key: "taken_by", label: "By" },
        ] },
    ],
  },
  {
    name: "Stock",
    reports: [
      { code: "stock_on_hand", title: "Stock on hand", date: "none", perms: STOCK, filters: [F.product],
        description: "What is in the shop and on each rider's vehicle right now.",
        columns: [
          { key: "location", label: "Where" }, { key: "product", label: "Item" }, { key: "state", label: "State", type: "enum:state" },
          { key: "qty", label: "Quantity", type: "int" }, { key: "min_stock", label: "Minimum", type: "int" }, { key: "low", label: "", type: "bool" },
        ] },
      { code: "stock_summary", title: "Stock summary", date: "range", perms: STOCK, filters: [F.product],
        description: "Opening, in, out and closing for every item (moves to rider vehicles are left out).",
        columns: [
          { key: "product", label: "Item" }, { key: "state", label: "State", type: "enum:state" },
          { key: "opening", label: "Opening", type: "int" }, { key: "stock_in", label: "In", type: "int", total: true },
          { key: "stock_out", label: "Out", type: "int", total: true }, { key: "closing", label: "Closing", type: "int" },
        ] },
      { code: "stock_movements", title: "Stock movements", date: "range", perms: STOCK, filters: [F.product, F.movement],
        description: "Every stock change: sales, refills, receipts, corrections, transfers.",
        columns: [
          { key: "created_at", label: "Time", type: "datetime" }, { key: "product", label: "Item" }, { key: "state", label: "State", type: "enum:state" },
          { key: "movement", label: "What happened", type: "enum:movement" }, { key: "change", label: "Change", type: "signedInt" },
          { key: "ref_no", label: "Reference" }, { key: "location", label: "Where" }, { key: "by_user", label: "By" }, { key: "note", label: "Note", wrap: true },
        ] },
      { code: "refills", title: "Refill production", date: "range", perms: STOCK,
        description: "Refill batches: how many bottles were filled and by whom.",
        columns: [
          { key: "created_at", label: "Time", type: "datetime" }, { key: "batch_no", label: "Batch" }, { key: "bottle", label: "Bottle" },
          { key: "qty", label: "Filled", type: "int", total: true, summary: true }, { key: "by_user", label: "By" }, { key: "notes", label: "Note", wrap: true },
        ] },
      { code: "transfers", title: "Transfers between branches", date: "range", perms: STOCK,
        description: "Stock sent and received, with anything that went missing.",
        columns: [
          { key: "created_at", label: "Sent", type: "datetime" }, { key: "transfer_no", label: "Number" }, { key: "direction", label: "In / out" },
          { key: "from_branch", label: "From" }, { key: "to_branch", label: "To" }, { key: "items", label: "Items", wrap: true },
          { key: "status", label: "Status", type: "enum:transfer" }, { key: "received_at", label: "Received", type: "datetime" },
        ] },
      { code: "low_stock", title: "Low stock", date: "none", perms: STOCK,
        description: "Items at or below their minimum level.",
        columns: [
          { key: "product", label: "Item" }, { key: "state", label: "State" }, { key: "qty", label: "In stock", type: "int" },
          { key: "min_stock", label: "Minimum", type: "int" }, { key: "short_by", label: "Short by", type: "int", total: true, summary: true },
        ] },
    ],
  },
  {
    name: "Deliveries",
    reports: [
      { code: "deliveries_by_day", title: "Deliveries by day", date: "range", perms: DELIV,
        description: "Orders, delivered, not delivered and success rate.",
        columns: [
          { key: "day", label: "Date", type: "date" }, { key: "orders", label: "Orders", type: "int", total: true },
          { key: "delivered", label: "Delivered", type: "int", total: true, summary: true },
          { key: "not_delivered", label: "Not delivered", type: "int", total: true }, { key: "cancelled", label: "Cancelled", type: "int", total: true },
          { key: "open", label: "Still open", type: "int", total: true }, { key: "success_rate", label: "Success", type: "pct" },
          { key: "delivered_value", label: "Value delivered", type: "money", total: true, summary: true },
        ] },
      { code: "deliveries_by_rider", title: "Rider performance", date: "range", perms: DELIV,
        description: "Orders per rider, delivered value and money collected.",
        columns: [
          { key: "rider", label: "Rider" }, { key: "assigned", label: "Assigned", type: "int", total: true },
          { key: "delivered", label: "Delivered", type: "int", total: true, summary: true }, { key: "not_delivered", label: "Not delivered", type: "int", total: true },
          { key: "delivered_value", label: "Value delivered", type: "money", total: true },
          { key: "collected", label: "Money collected", type: "money", total: true, summary: true },
        ] },
      { code: "rider_settlements", title: "Rider settlements", date: "range", perms: DELIV,
        description: "Cash handed in by riders and any shortages.",
        columns: [
          { key: "created_at", label: "Time", type: "datetime" }, { key: "settlement_no", label: "Number" }, { key: "rider", label: "Rider" },
          { key: "expected", label: "Expected", type: "money", total: true }, { key: "counted", label: "Counted", type: "money", total: true, summary: true },
          { key: "difference", label: "Difference", type: "signedMoney", total: true, summary: true },
          { key: "digital", label: "Digital", type: "money", total: true }, { key: "settled_by", label: "Settled by" }, { key: "notes", label: "Note", wrap: true },
        ] },
    ],
  },
  {
    name: "Customers",
    reports: [
      { code: "new_customers", title: "New customers", date: "range", perms: VIEW,
        description: "Customers added in the period and what they have bought since.",
        columns: [
          { key: "joined", label: "Added", type: "datetime" }, { key: "code", label: "Code" }, { key: "customer", label: "Customer" },
          { key: "phone", label: "Phone" }, { key: "area", label: "Area" }, { key: "type", label: "Type", type: "enum:ctype" },
          { key: "sales", label: "Sales", type: "int", total: true }, { key: "bought", label: "Bought", type: "money", total: true, summary: true },
        ] },
    ],
  },
];

export const ALL_REPORTS = GROUPS.flatMap((g) => g.reports.map((r) => ({ ...r, group: g.name })));
