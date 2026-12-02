-- =====================================================================
-- 05_views.sql : read-only surface for the app (schema "api")
-- Views run with the owner's rights, so the app can read them without
-- table access. Always filter by branch_id in the backend according to
-- the logged-in user's branches (api.login returns them).
-- =====================================================================

-- Current stock per location / product / state
CREATE VIEW api.v_stock_levels AS
SELECT l.branch_id, b.name AS branch_name,
       l.location_id, l.name AS location_name, l.location_type,
       p.product_id, p.sku, p.name AS product_name, p.kind,
       sb.stock_state, sb.qty, sb.updated_at
  FROM core.stock_balance sb
  JOIN core.stock_location l USING (location_id)
  JOIN core.branch b         ON b.branch_id = l.branch_id
  JOIN core.product p        ON p.product_id = sb.product_id;

-- One row per branch & product, states pivoted (dashboard tile)
CREATE VIEW api.v_branch_stock_summary AS
SELECT l.branch_id, p.product_id, p.name AS product_name, p.kind,
       COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'FILLED'), 0)  AS filled,
       COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'EMPTY'), 0)   AS empty,
       COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'DAMAGED'), 0) AS damaged,
       COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'GOOD'), 0)    AS good,
       COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'FILLED' AND l.location_type = 'VEHICLE'), 0)
                                                                         AS filled_on_vehicles
  FROM core.stock_balance sb
  JOIN core.stock_location l USING (location_id)
  JOIN core.product p USING (product_id)
 GROUP BY l.branch_id, p.product_id, p.name, p.kind;

-- Customers with money and bottle position
CREATE VIEW api.v_customer_overview AS
SELECT c.customer_id, c.code, c.branch_id, c.full_name, c.phone, c.alt_phone,
       c.customer_type, c.credit_limit, c.route_id, r.name AS route_name, c.is_active,
       a.balance                               AS account_balance,   -- + owes, - advance
       GREATEST(c.credit_limit - a.balance, 0) AS credit_available,
       COALESCE(bb.bottles_held, 0)            AS bottles_held,
       COALESCE(bb.deposit_held, 0)            AS deposit_held,
       ad.address_line, ad.area,
       ls.last_sale_at
  FROM core.customer c
  JOIN core.customer_account a USING (customer_id)
  LEFT JOIN core.route r ON r.route_id = c.route_id
  LEFT JOIN LATERAL (SELECT sum(qty_held) AS bottles_held, sum(deposit_held) AS deposit_held
                       FROM core.customer_bottle_balance WHERE customer_id = c.customer_id) bb ON TRUE
  LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
  LEFT JOIN LATERAL (SELECT max(created_at) AS last_sale_at FROM core.sale
                      WHERE customer_id = c.customer_id AND status = 'COMPLETED') ls ON TRUE;

-- The owner's favourite report: who has our bottles
CREATE VIEW api.v_bottles_outstanding AS
SELECT c.branch_id, c.customer_id, c.code, c.full_name, c.phone, r.name AS route_name,
       p.product_id AS container_product_id, p.name AS container_name,
       bb.qty_held, bb.deposit_held,
       bb.qty_held * p.base_price - bb.deposit_held AS uncovered_value,  -- at risk if lost
       bb.updated_at AS last_movement_at
  FROM core.customer_bottle_balance bb
  JOIN core.customer c USING (customer_id)
  JOIN core.product p  ON p.product_id = bb.container_product_id
  LEFT JOIN core.route r ON r.route_id = c.route_id
 WHERE bb.qty_held > 0;

-- Customer statement (money) with running balance
CREATE VIEW api.v_customer_statement AS
SELECT l.customer_id, l.entry_id, l.created_at, l.branch_id, l.entry_type,
       l.ref_no, l.note, l.debit, l.credit,
       sum(l.debit - l.credit) OVER (PARTITION BY l.customer_id ORDER BY l.entry_id) AS running_balance
  FROM core.customer_ledger l;

-- Sale headers
CREATE VIEW api.v_sales AS
SELECT s.sale_id, s.invoice_no, s.branch_id, b.name AS branch_name, s.channel, s.status,
       s.business_date, s.created_at, s.customer_id, c.full_name AS customer_name, c.phone,
       s.cashier_id, u.full_name AS cashier_name,
       s.subtotal, s.discount_total, s.deposit_total, s.grand_total, s.paid_amount, s.balance_due,
       s.void_reason, s.voided_at
  FROM core.sale s
  JOIN core.branch b   USING (branch_id)
  JOIN core.app_user u ON u.user_id = s.cashier_id
  LEFT JOIN core.customer c ON c.customer_id = s.customer_id;

CREATE VIEW api.v_sale_lines AS
SELECT l.sale_id, l.line_no, l.product_id, p.sku, p.name AS product_name, p.kind,
       l.qty, l.unit_price, l.line_discount, l.line_amount,
       l.empties_returned, l.bottles_issued, l.issue_mode,
       l.deposit_per_bottle, l.deposit_amount, l.bottle_price, l.bottle_amount
  FROM core.sale_line l
  JOIN core.product p USING (product_id);

-- Daily sales per branch and channel (completed sales only)
CREATE VIEW api.v_daily_sales AS
SELECT s.branch_id, s.business_date, s.channel,
       count(*)                                     AS invoices,
       sum(s.subtotal - s.discount_total)           AS net_revenue,
       sum(s.discount_total)                        AS discounts,
       sum(s.deposit_total)                         AS deposits_collected,
       sum(s.paid_amount)                           AS paid_at_sale,
       sum(GREATEST(s.balance_due, 0))              AS sold_on_credit
  FROM core.sale s
 WHERE s.status = 'COMPLETED'
 GROUP BY s.branch_id, s.business_date, s.channel;

-- Cash-up: money received per day, branch, method, user
CREATE VIEW api.v_daily_collections AS
SELECT y.branch_id, y.business_date, y.method, y.received_by, u.full_name AS received_by_name,
       count(*) AS payments, sum(y.amount) AS amount
  FROM core.payment y
  JOIN core.app_user u ON u.user_id = y.received_by
 WHERE y.status = 'COMPLETED'
 GROUP BY y.branch_id, y.business_date, y.method, y.received_by, u.full_name;

-- Product movement per day (units sold, empties back, refills)
CREATE VIEW api.v_daily_stock_activity AS
SELECT m.branch_id, (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE AS activity_date,
       m.product_id, p.name AS product_name, m.movement_type, m.stock_state,
       sum(m.qty_change) AS qty
  FROM core.stock_movement m
  JOIN core.product p USING (product_id)
 GROUP BY 1, 2, 3, 4, 5, 6;

-- POS catalogue (prices are branch-default; use api.get_pos_products for customer pricing)
CREATE VIEW api.v_products AS
SELECT p.product_id, p.sku, p.name, p.kind, p.unit, p.barcode,
       p.category_id, pc.name AS category_name, pc.sort_order,
       p.container_product_id, p.base_price, p.default_deposit, p.is_active
  FROM core.product p
  LEFT JOIN core.product_category pc USING (category_id);

-- ---------------------------------------------------------------------
-- Materialised monthly summary (heavy) + refresh function
-- ---------------------------------------------------------------------
CREATE MATERIALIZED VIEW api.mv_monthly_branch_summary AS
SELECT s.branch_id, date_trunc('month', s.business_date)::DATE AS month,
       count(*)                                  AS invoices,
       count(DISTINCT s.customer_id)             AS unique_customers,
       sum(s.subtotal - s.discount_total)        AS net_revenue,
       sum(s.deposit_total)                      AS deposits,
       COALESCE(sum(l.water_units), 0)           AS water_units_sold
  FROM core.sale s
  LEFT JOIN LATERAL (SELECT sum(sl.qty) AS water_units
                       FROM core.sale_line sl JOIN core.product p USING (product_id)
                      WHERE sl.sale_id = s.sale_id AND p.kind = 'WATER_RETURNABLE') l ON TRUE
 WHERE s.status = 'COMPLETED'
 GROUP BY 1, 2
WITH DATA;

CREATE UNIQUE INDEX uq_mv_monthly ON api.mv_monthly_branch_summary (branch_id, month);
