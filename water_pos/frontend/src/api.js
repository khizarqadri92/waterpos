// Thin fetch wrapper around the FastAPI backend.
// Every error from the server has the shape {error: {code, message}}.

const TOKEN_KEY = "waterpos.session";

export class ApiError extends Error {
  constructor(status, code, message, details) {
    super(message);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

let onUnauthorized = () => {};
export function setUnauthorizedHandler(fn) {
  onUnauthorized = fn;
}

export function loadSession() {
  try {
    return JSON.parse(localStorage.getItem(TOKEN_KEY)) || null;
  } catch {
    return null;
  }
}
export function saveSession(session) {
  try {
    if (session) localStorage.setItem(TOKEN_KEY, JSON.stringify(session));
    else localStorage.removeItem(TOKEN_KEY);
  } catch {
    /* storage unavailable: session lives in memory only */
  }
}

async function request(method, path, { body, query, headers } = {}) {
  const session = loadSession();
  const url = new URL("/api/v1" + path, window.location.origin);
  Object.entries(query || {}).forEach(([k, v]) => {
    if (v !== undefined && v !== null && v !== "") url.searchParams.set(k, v);
  });

  let res;
  try {
    res = await fetch(url, {
      method,
      headers: {
        "Content-Type": "application/json",
        ...(session?.token ? { Authorization: `Bearer ${session.token}` } : {}),
        ...headers,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch {
    throw new ApiError(0, "NETWORK", navigator.onLine === false
      ? "No internet on this device. Check Wi-Fi or mobile data and try again."
      : `Can't reach the Water POS server at ${window.location.host}. The shop computer may be off, or this address has changed.`);
  }

  if (res.status === 204) return null;
  const data = await res.json().catch(() => null);

  if (!res.ok) {
    const err = data?.error || {};
    if (res.status === 401 && path !== "/auth/login") onUnauthorized();
    let message = err.message || `Request failed (${res.status})`;
    // the screens are newer than the running server (it was not restarted after an update)
    if (err.code === "NO_SUCH_API" || ([404, 405].includes(res.status) && /^(not found|method not allowed)$/i.test(message))) {
      message = "This needs the latest server version. Restart the Water POS server on the shop computer (tools\\restart_server.bat), then try again.";
    }
    if (err.details?.length) message += ": " + err.details.map((d) => `${d.field} ${d.message}`).join(", ");
    throw new ApiError(res.status, err.code || `HTTP${res.status}`, message, err.details);
  }
  return data;
}

export const api = {
  me: () => request("GET", "/auth/me"),
  profile: () => request("GET", "/auth/profile"),
  updateProfile: (body) => request("PUT", "/auth/profile", { body }),
  setPhoto: (dataUrl) => request("PUT", "/auth/profile/photo", { body: { data_url: dataUrl } }),
  myBranches: () => request("GET", "/auth/my-branches"),
  setRiderStock: (mode) => request("PUT", "/company/rider-stock", { body: { mode } }),
  setPrintLayout: (body) => request("PUT", "/company/print-layout", { body }),
  publicCompany: () => request("GET", "/public/company"),
  company: () => request("GET", "/company"),
  updateCompany: (body) => request("PUT", "/company", { body }),
  setCompanyTheme: (theme) => request("PUT", "/company/theme", { body: { theme } }),
  setCompanyLogo: (dataUrl) => request("PUT", "/company/logo", { body: { data_url: dataUrl } }),
  branchDetails: (branchId) => request("GET", `/branches/${branchId}/details`),
  updateBranchDetails: (branchId, body) => request("PUT", `/branches/${branchId}/details`, { body }),
  login: (username, password, device_token) => request("POST", "/auth/login", { body: { username, password, device_token } }),
  loginMfa: (challenge, code, trust_device) => request("POST", "/auth/login/mfa", { body: { challenge, code, trust_device } }),
  mfaStatus: () => request("GET", "/auth/mfa"),
  mfaSetup: () => request("POST", "/auth/mfa/setup"),
  mfaConfirm: (code) => request("POST", "/auth/mfa/confirm", { body: { code } }),
  mfaDisable: (code) => request("POST", "/auth/mfa/disable", { body: { code } }),
  mfaRecoveryCodes: (code) => request("POST", "/auth/mfa/recovery-codes", { body: { code } }),
  mfaForgetDevices: () => request("DELETE", "/auth/mfa/devices"),
  security: () => request("GET", "/admin/security"),
  setMfaPolicy: (policy) => request("PUT", "/admin/security/mfa-policy", { body: { policy } }),
  resetUserMfa: (userId) => request("POST", `/admin/users/${userId}/mfa-reset`),

  posProducts: (branchId, customerId) =>
    request("GET", `/branches/${branchId}/pos-products`, { query: { customer_id: customerId } }),

  searchCustomers: (branchId, q) =>
    request("GET", `/branches/${branchId}/customers/search`, { query: { q, limit: 8 } }),
  getCustomer: (id) => request("GET", `/customers/${id}`),
  createCustomer: (branchId, body) => request("POST", `/branches/${branchId}/customers`, { body }),

  createSale: (branchId, body, idempotencyKey) =>
    request("POST", `/branches/${branchId}/sales`, {
      body,
      headers: { "Idempotency-Key": idempotencyKey },
    }),
  listSales: (branchId, business_date, status) =>
    request("GET", `/branches/${branchId}/sales`, { query: { business_date, status } }),
  saleReceipt: (saleId) => request("GET", `/sales/${saleId}/receipt`),
  voidSale: (saleId, reason) => request("POST", `/sales/${saleId}/void`, { body: { reason } }),

  receivePayment: (branchId, body, key) =>
    request("POST", `/branches/${branchId}/payments`, { body, headers: { "Idempotency-Key": key } }),
  returnBottles: (branchId, body, key) =>
    request("POST", `/branches/${branchId}/bottle-returns`, { body, headers: { "Idempotency-Key": key } }),

  products: (include_inactive) => request("GET", "/products", { query: { include_inactive } }),
  stock: (branchId) => request("GET", `/branches/${branchId}/stock`),
  refill: (branchId, body) => request("POST", `/branches/${branchId}/stock/refills`, { body }),
  receiveStock: (branchId, body) => request("POST", `/branches/${branchId}/stock/receipts`, { body }),
  adjustStock: (branchId, body) => request("POST", `/branches/${branchId}/stock/adjustments`, { body }),

  runReport: (branchId, code, query) => request("GET", `/branches/${branchId}/reports/run/${code}`, { query }),
  report: (branchId, name, query) => request("GET", `/branches/${branchId}/reports/${name}`, { query }),

  // deliveries
  deliveries: (branchId, query) => request("GET", `/branches/${branchId}/deliveries`, { query }),
  delivery: (orderId) => request("GET", `/deliveries/${orderId}`),
  createDelivery: (branchId, body) => request("POST", `/branches/${branchId}/deliveries`, { body }),
  generateDeliveries: (branchId, for_date) =>
    request("POST", `/branches/${branchId}/deliveries/generate`, { query: { for_date } }),
  assignDeliveries: (branchId, order_ids, rider_user_id) =>
    request("POST", `/branches/${branchId}/deliveries/assign`, { body: { order_ids, rider_user_id } }),
  completeDelivery: (orderId, body, key) =>
    request("POST", `/deliveries/${orderId}/complete`, { body, headers: { "Idempotency-Key": key } }),
  failDelivery: (orderId, reason) => request("POST", `/deliveries/${orderId}/fail`, { body: { reason } }),
  cancelDelivery: (orderId, reason) => request("POST", `/deliveries/${orderId}/cancel`, { body: { reason } }),
  rescheduleDelivery: (orderId, requested_date) =>
    request("POST", `/deliveries/${orderId}/reschedule`, { body: { requested_date } }),

  recurring: (customerId) => request("GET", `/customers/${customerId}/recurring`),
  setRecurring: (customerId, body) => request("PUT", `/customers/${customerId}/recurring`, { body }),

  // customers
  customers: (query) => request("GET", "/customers", { query }),
  updateCustomer: (id, body) => request("PUT", `/customers/${id}`, { body }),
  statement: (id, date_from, date_to) => request("GET", `/customers/${id}/full-statement`, { query: { date_from, date_to } }),

  // settings
  changePassword: (old_password, new_password) => request("POST", "/auth/password", { body: { old_password, new_password } }),
  users: () => request("GET", "/admin/users"),
  createUser: (body) => request("POST", "/admin/users", { body }),
  updateUser: (id, body) => request("PUT", `/admin/users/${id}`, { body }),
  resetPassword: (id, new_password) => request("POST", `/admin/users/${id}/password`, { body: { new_password } }),
  branches: () => request("GET", "/admin/branches"),
  createBranch: (body) => request("POST", "/admin/branches", { body }),
  updateBranch: (id, body) => request("PUT", `/admin/branches/${id}`, { body }),
  categories: () => request("GET", "/admin/categories"),
  createCategory: (body) => request("POST", "/admin/categories", { body }),
  saveProduct: (body) => request("PUT", "/admin/products", { body }),
  priceLists: () => request("GET", "/admin/price-lists"),
  createPriceList: (name) => request("POST", "/admin/price-lists", { body: { name } }),
  setPrice: (body) => request("PUT", "/admin/prices", { body }),
  renamePriceList: (listId, name) => request("PUT", `/admin/price-lists/${listId}`, { body: { name } }),
  deletePriceList: (listId, moveTo) => request("DELETE", `/admin/price-lists/${listId}`, { query: { move_to: moveTo ?? undefined } }),
  priceListCustomers: (listId) => request("GET", `/admin/price-lists/${listId}/customers`),
  setCustomersPriceList: (listId, customerIds) =>
    request("POST", "/admin/price-lists/customers", { body: { price_list_id: listId, customer_ids: customerIds } }),
  removePrice: (listId, productId) => request("DELETE", `/admin/price-lists/${listId}/products/${productId}`),
  materials: () => request("GET", "/admin/materials"),
  waterProducts: () => request("GET", "/admin/water-products"),
  saveBottleSize: (body) => request("PUT", "/admin/bottle-sizes", { body }),
  saveSimpleProduct: (body) => request("PUT", "/admin/simple-products", { body }),
  dashboard: (branchId, days) => request("GET", `/branches/${branchId}/dashboard`, { query: { days } }),
  branchComparison: (days) => request("GET", "/dashboard/branches", { query: { days } }),
  myDashboard: (days) => request("GET", "/me/dashboard", { query: { days } }),
  lowStock: (branchId) => request("GET", `/branches/${branchId}/stock/low`),
  setMaterials: (productId, items) => request("PUT", `/admin/products/${productId}/materials`, { body: { items } }),

  // transfers, expenses, closing
  branchNames: () => request("GET", "/branch-names"),
  transfers: (branchId) => request("GET", `/branches/${branchId}/transfers`),
  sendTransfer: (branchId, body) => request("POST", `/branches/${branchId}/transfers`, { body }),
  receiveTransfer: (id, body) => request("POST", `/transfers/${id}/receive`, { body }),
  cancelTransfer: (id, reason) => request("POST", `/transfers/${id}/cancel`, { body: { reason } }),
  expenseCategories: () => request("GET", "/expense-categories"),
  addExpenseCategory: (name) => request("POST", "/expense-categories", { body: { name } }),
  expenses: (branchId, date_from, date_to) => request("GET", `/branches/${branchId}/expenses`, { query: { date_from, date_to } }),
  addExpense: (branchId, body) => request("POST", `/branches/${branchId}/expenses`, { body }),
  voidExpense: (id, reason) => request("POST", `/expenses/${id}/void`, { body: { reason } }),
  daySummary: (branchId, business_date) => request("GET", `/branches/${branchId}/day-summary`, { query: { business_date } }),
  closeDay: (branchId, body) => request("POST", `/branches/${branchId}/day-closing`, { body }),
  profit: (branchId, date_from, date_to) => request("GET", `/branches/${branchId}/profit`, { query: { date_from, date_to } }),

  access: () => request("GET", "/admin/access"),
  saveAccessProfile: (body) => request("PUT", "/admin/access/profiles", { body }),
  deleteAccessProfile: (id) => request("DELETE", `/admin/access/profiles/${id}`),
  setUserAccess: (userId, body) => request("PUT", `/admin/access/users/${userId}`, { body }),

  // khata & monthly bills
  setCustomerKhata: (customerId, mode, credit_limit) =>
    request("PUT", `/customers/${customerId}/khata`, { body: { mode, credit_limit } }),
  setCustomerBilling: (customerId, mode) => request("PUT", `/customers/${customerId}/billing`, { body: { mode } }),
  bills: (branchId, query) => request("GET", `/branches/${branchId}/bills`, { query }),
  billsSummary: (branchId) => request("GET", `/branches/${branchId}/bills/summary`),
  generateBills: (branchId, body) => request("POST", `/branches/${branchId}/bills/generate`, { body }),
  bill: (billId) => request("GET", `/bills/${billId}`),
  payBill: (billId, body, key) => request("POST", `/bills/${billId}/payments`, { body, headers: { "Idempotency-Key": key } }),
  writeOffBill: (billId, reason) => request("POST", `/bills/${billId}/write-off`, { body: { reason } }),
  cancelBill: (billId, reason) => request("POST", `/bills/${billId}/cancel`, { body: { reason } }),
  customerBills: (customerId) => request("GET", `/customers/${customerId}/bills`),

  deliveryCharge: (branchId, customerId) => request("GET", `/branches/${branchId}/delivery-charge`, { query: { customer_id: customerId ?? undefined } }),
  setDeliveryCharges: (body) => request("PUT", "/admin/delivery-charges", { body }),
  placeCounterDelivery: (branchId, body, key) =>
    request("POST", `/branches/${branchId}/delivery-orders/counter`, { body, headers: { "Idempotency-Key": key } }),

  riders: (branchId) => request("GET", `/branches/${branchId}/riders`),
  vehicle: (branchId, riderId) => request("GET", `/branches/${branchId}/riders/${riderId}/vehicle`),
  moveVehicle: (branchId, riderId, body) =>
    request("POST", `/branches/${branchId}/riders/${riderId}/vehicle`, { body }),
  settlementPreview: (branchId, riderId) => request("GET", `/branches/${branchId}/riders/${riderId}/settlement-preview`),
  riderSettlement: (id) => request("GET", `/rider-settlements/${id}`),
  settleOrders: (branchId, riderId, body) => request("POST", `/branches/${branchId}/riders/${riderId}/settle-orders`, { body }),
  pickupEmpties: (orderId, qty, notes) => request("POST", `/deliveries/${orderId}/pickup`, { body: { qty, notes: notes || null } }),
  customerAddresses: (customerId) => request("GET", `/customers/${customerId}/addresses`),
  addAddress: (customerId, body) => request("POST", `/customers/${customerId}/addresses`, { body }),
  updateAddress: (customerId, addressId, body) => request("PUT", `/customers/${customerId}/addresses/${addressId}`, { body }),
  setDefaultAddress: (addressId) => request("POST", `/addresses/${addressId}/default`),
  deleteAddress: (addressId) => request("DELETE", `/addresses/${addressId}`),
  setOrderAddress: (orderId, addressId) => request("PUT", `/deliveries/${orderId}/address`, { body: { address_id: addressId } }),
  riderHistory: (branchId, query = {}) => request("GET", `/branches/${branchId}/riders/history`, { query }),
  collectBottles: (branchId, customerId, body, key) =>
    request("POST", `/branches/${branchId}/customers/${customerId}/collect-bottles`, { body, headers: { "Idempotency-Key": key } }),
  notifications: (branchId) => request("GET", `/branches/${branchId}/notifications`),
  notification: (id) => request("GET", `/notifications/${id}`),
  myNotifications: (branchId) => request("GET", `/branches/${branchId}/my-notifications`),
  markMyNotificationsRead: (branchId) => request("POST", `/branches/${branchId}/my-notifications/read`),
  messageRider: (branchId, riderId, text) => request("POST", `/branches/${branchId}/riders/${riderId}/message`, { body: { text } }),
  vehicleStock: (branchId) => request("GET", `/branches/${branchId}/vehicle-stock`),
  customerRequests: (branchId, all = false) => request("GET", `/branches/${branchId}/customer-requests`, { query: all ? { all: true } : {} }),
  acceptCustomerRequest: (id, reply) => request("POST", `/customer-requests/${id}/accept`, { body: { reply } }),
  rejectCustomerRequest: (id, reply) => request("POST", `/customer-requests/${id}/reject`, { body: { reply } }),
  customerAppStatus: (customerId) => request("GET", `/customers/${customerId}/app-access`),
  giveCustomerApp: (customerId) => request("POST", `/customers/${customerId}/app-access`),
  removeCustomerApp: (customerId) => request("DELETE", `/customers/${customerId}/app-access`),
  paymentClaims: (branchId) => request("GET", `/branches/${branchId}/payment-claims`),
  confirmPaymentClaim: (id, amount) => request("POST", `/payment-claims/${id}/confirm`, { body: { amount: amount ?? null } }),
  rejectPaymentClaim: (id, reply) => request("POST", `/payment-claims/${id}/reject`, { body: { reply } }),
  paymentAccounts: () => request("GET", "/company/payment-accounts"),
  setPaymentAccounts: (body) => request("PUT", "/company/payment-accounts", { body }),
  uploadApp: (kind, body) => request("PUT", `/admin/apps/${kind}`, { body }),
  removeApp: (kind) => request("DELETE", `/admin/apps/${kind}`),
  markNotificationsRead: (branchId, upTo) => request("POST", `/branches/${branchId}/notifications/read`, { body: { up_to: upTo ?? null } }),
  settlePart: (branchId, riderId, body) => request("POST", `/branches/${branchId}/riders/${riderId}/settle-part`, { body }),
  settleRider: (branchId, riderId, body) =>
    request("POST", `/branches/${branchId}/riders/${riderId}/settle`, { body }),
};

export function newIdempotencyKey() {
  if (crypto.randomUUID) return crypto.randomUUID();
  // fallback for older browsers / non-https LAN access
  return "10000000-1000-4000-8000-100000000000".replace(/[018]/g, (c) =>
    (+c ^ (crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (+c / 4)))).toString(16)
  );
}
