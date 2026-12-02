-- @check: SELECT to_regprocedure('api.run_report(integer,integer,text,date,date,jsonb)') IS NOT NULL
-- =====================================================================
-- 18_reports.sql   (migration - applied by update.bat)
--   api.run_report: one entry point for all reports. Each report returns a
--   JSON array of rows for one branch and date range; the screen knows the
--   columns, totals and formats. Optional filters come in p_params.
--   Money reports need reports.money, the rest reports.view (stock reports
--   also stock.view, delivery reports also deliveries.view).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.run_report(
    p_user_id INT, p_branch_id INT, p_code TEXT,
    p_from DATE DEFAULT current_date, p_to DATE DEFAULT current_date, p_params JSONB DEFAULT '{}'
) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    b      INT := p_branch_id;
    d1     DATE := COALESCE(p_from, current_date);
    d2     DATE := COALESCE(p_to, p_from, current_date);
    prm    JSONB := COALESCE(p_params, '{}');
    v      JSONB;
    v_need TEXT[];
BEGIN
    v_need := CASE
        WHEN p_code IN ('day_closings', 'profit_loss', 'receivables', 'deposits_held') THEN ARRAY['reports.money']
        WHEN p_code IN ('stock_on_hand', 'stock_summary', 'stock_movements', 'refills', 'transfers', 'low_stock')
             THEN ARRAY['reports.view', 'stock.view']
        WHEN p_code IN ('deliveries_by_day', 'deliveries_by_rider', 'rider_settlements')
             THEN ARRAY['reports.view', 'deliveries.view']
        ELSE ARRAY['reports.view'] END;
    PERFORM core.authorize_perm(p_user_id, b, v_need);
    IF d2 < d1 THEN RAISE EXCEPTION '"To" date is before "from" date' USING ERRCODE = 'WP422'; END IF;
    IF d2 - d1 > 400 THEN RAISE EXCEPTION 'Choose at most about a year at a time' USING ERRCODE = 'WP422'; END IF;

    -- ================================================================ lookups for filters
    IF p_code = 'lookups' THEN
        RETURN jsonb_build_object(
            'users', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', u.user_id, 'name', u.full_name) ORDER BY u.full_name), '[]')
                        FROM core.app_user u
                       WHERE u.user_id IN (SELECT cashier_id FROM core.sale WHERE branch_id = b)
                          OR u.user_id IN (SELECT user_id FROM core.user_branch WHERE branch_id = b)),
            'products', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', product_id, 'name', name, 'kind', kind) ORDER BY name), '[]')
                           FROM core.product),
            'expense_categories', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', category_id, 'name', name) ORDER BY sort_order, name), '[]')
                                     FROM core.expense_category));
    END IF;

    -- ================================================================ SALES
    IF p_code = 'daily_sales' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.day) INTO v FROM (
            SELECT d::DATE AS day,
                   count(s.*) FILTER (WHERE s.status = 'COMPLETED') AS invoices,
                   COALESCE(sum(s.subtotal) FILTER (WHERE s.status = 'COMPLETED'), 0) AS gross,
                   COALESCE(sum(s.discount_total) FILTER (WHERE s.status = 'COMPLETED'), 0) AS discounts,
                   COALESCE(sum(s.subtotal - s.discount_total) FILTER (WHERE s.status = 'COMPLETED'), 0) AS net,
                   COALESCE(sum(s.deposit_total) FILTER (WHERE s.status = 'COMPLETED'), 0) AS deposits,
                   COALESCE(sum(s.grand_total) FILTER (WHERE s.status = 'COMPLETED'), 0) AS total,
                   COALESCE(sum(LEAST(s.paid_amount, s.grand_total)) FILTER (WHERE s.status = 'COMPLETED'), 0) AS paid,
                   COALESCE(sum(GREATEST(s.balance_due, 0)) FILTER (WHERE s.status = 'COMPLETED'), 0) AS credit,
                   count(s.*) FILTER (WHERE s.status = 'VOID') AS voided
              FROM generate_series(d1, d2, INTERVAL '1 day') d
              LEFT JOIN core.sale s ON s.branch_id = b AND s.business_date = d::DATE
                                   AND (prm->>'channel' IS NULL OR s.channel::TEXT = prm->>'channel')
             GROUP BY d) t;

    ELSIF p_code = 'sales_by_product' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.amount DESC) INTO v FROM (
            SELECT p.name AS product, p.kind::TEXT AS kind, sum(l.qty) AS qty,
                   sum(l.empties_returned) AS empties_in, sum(l.bottles_issued) AS bottles_out,
                   sum(l.line_amount + l.bottle_amount) AS amount, sum(l.deposit_amount) AS deposits,
                   round(sum(l.line_amount + l.bottle_amount) / NULLIF(sum(l.qty), 0), 2) AS avg_price,
                   count(DISTINCT s.sale_id) AS invoices
              FROM core.sale s JOIN core.sale_line l USING (sale_id) JOIN core.product p USING (product_id)
             WHERE s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date BETWEEN d1 AND d2
               AND (prm->>'channel' IS NULL OR s.channel::TEXT = prm->>'channel')
             GROUP BY p.product_id, p.name, p.kind) t;

    ELSIF p_code = 'sales_by_customer' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.net DESC) INTO v FROM (
            SELECT COALESCE(c.full_name, 'Walk-in customers') AS customer, c.phone, c.code,
                   count(*) AS invoices, sum(s.subtotal - s.discount_total) AS net, sum(s.deposit_total) AS deposits,
                   sum(LEAST(s.paid_amount, s.grand_total)) AS paid, sum(GREATEST(s.balance_due, 0)) AS credit,
                   max(s.created_at) AS last_sale
              FROM core.sale s LEFT JOIN core.customer c USING (customer_id)
             WHERE s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date BETWEEN d1 AND d2
             GROUP BY c.customer_id, c.full_name, c.phone, c.code) t;

    ELSIF p_code = 'sales_register' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC) INTO v FROM (
            SELECT s.created_at, s.invoice_no, COALESCE(c.full_name, 'Walk-in') AS customer, s.channel::TEXT AS channel,
                   u.full_name AS cashier,
                   (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                      FROM core.sale_line l JOIN core.product p USING (product_id) WHERE l.sale_id = s.sale_id) AS items,
                   s.subtotal - s.discount_total AS net, s.deposit_total AS deposits, s.grand_total AS total,
                   s.paid_amount AS paid, GREATEST(s.balance_due, 0) AS due, s.status::TEXT AS status
              FROM core.sale s JOIN core.app_user u ON u.user_id = s.cashier_id LEFT JOIN core.customer c USING (customer_id)
             WHERE s.branch_id = b AND s.business_date BETWEEN d1 AND d2
               AND (prm->>'channel' IS NULL OR s.channel::TEXT = prm->>'channel')
               AND (prm->>'user_id' IS NULL OR s.cashier_id = (prm->>'user_id')::INT)
               AND (prm->>'status' IS NULL OR s.status::TEXT = prm->>'status')
             ORDER BY s.created_at DESC LIMIT 5000) t;

    ELSIF p_code = 'sales_by_user' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.net DESC) INTO v FROM (
            SELECT u.full_name AS person,
                   count(*) FILTER (WHERE s.status = 'COMPLETED') AS invoices,
                   COALESCE(sum(s.subtotal - s.discount_total) FILTER (WHERE s.status = 'COMPLETED'), 0) AS net,
                   COALESCE(sum(s.discount_total) FILTER (WHERE s.status = 'COMPLETED'), 0) AS discounts,
                   COALESCE(sum(LEAST(s.paid_amount, s.grand_total)) FILTER (WHERE s.status = 'COMPLETED'), 0) AS paid,
                   count(*) FILTER (WHERE s.status = 'VOID') AS voided
              FROM core.sale s JOIN core.app_user u ON u.user_id = s.cashier_id
             WHERE s.branch_id = b AND s.business_date BETWEEN d1 AND d2
             GROUP BY u.user_id, u.full_name) t;

    ELSIF p_code = 'sales_by_hour' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.hour) INTO v FROM (
            SELECT h AS hour, lpad(h::TEXT, 2, '0') || ':00 - ' || lpad(h::TEXT, 2, '0') || ':59' AS time,
                   count(s.*) AS invoices, COALESCE(sum(s.subtotal - s.discount_total), 0) AS net,
                   round(COALESCE(sum(s.subtotal - s.discount_total), 0) / NULLIF(count(s.*), 0), 2) AS avg_sale
              FROM generate_series(0, 23) h
              LEFT JOIN core.sale s ON s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date BETWEEN d1 AND d2
                                   AND EXTRACT(HOUR FROM s.created_at AT TIME ZONE 'Asia/Karachi')::INT = h
             GROUP BY h) t;

    ELSIF p_code = 'voided_sales' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.voided_at DESC) INTO v FROM (
            SELECT s.created_at, s.invoice_no, COALESCE(c.full_name, 'Walk-in') AS customer, s.grand_total AS total,
                   s.void_reason AS reason, vu.full_name AS voided_by, s.voided_at
              FROM core.sale s LEFT JOIN core.customer c USING (customer_id) LEFT JOIN core.app_user vu ON vu.user_id = s.voided_by
             WHERE s.branch_id = b AND s.status = 'VOID' AND s.business_date BETWEEN d1 AND d2) t;

    -- ================================================================ MONEY
    ELSIF p_code = 'collections' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.received_at DESC) INTO v FROM (
            SELECT y.received_at, COALESCE(s.invoice_no, 'Account payment') AS reference,
                   COALESCE(c.full_name, 'Walk-in') AS customer, y.method::TEXT AS method, y.reference AS transaction_id,
                   u.full_name AS received_by, y.amount
              FROM core.payment y JOIN core.app_user u ON u.user_id = y.received_by
              LEFT JOIN core.sale s ON s.sale_id = y.sale_id LEFT JOIN core.customer c ON c.customer_id = y.customer_id
             WHERE y.branch_id = b AND y.status = 'COMPLETED' AND y.business_date BETWEEN d1 AND d2
               AND (prm->>'method' IS NULL OR y.method::TEXT = prm->>'method')
               AND (prm->>'user_id' IS NULL OR y.received_by = (prm->>'user_id')::INT)
             LIMIT 5000) t;

    ELSIF p_code = 'collections_by_method' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.amount DESC) INTO v FROM (
            SELECT y.method::TEXT AS method, u.full_name AS received_by, count(*) AS payments, sum(y.amount) AS amount
              FROM core.payment y JOIN core.app_user u ON u.user_id = y.received_by
             WHERE y.branch_id = b AND y.status = 'COMPLETED' AND y.business_date BETWEEN d1 AND d2
             GROUP BY y.method, u.full_name) t;

    ELSIF p_code = 'day_closings' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.day DESC) INTO v FROM (
            SELECT d.business_date AS day, d.cash_expected AS expected, d.cash_counted AS counted, d.difference,
                   d.cash_left, u.full_name AS closed_by, d.closed_at, d.notes
              FROM core.day_closing d JOIN core.app_user u ON u.user_id = d.closed_by
             WHERE d.branch_id = b AND d.business_date BETWEEN d1 AND d2) t;

    ELSIF p_code = 'expenses' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.day DESC, t.expense_no DESC) INTO v FROM (
            SELECT e.business_date AS day, e.expense_no, c.name AS category, e.description, e.paid_from::TEXT AS paid_from,
                   u.full_name AS recorded_by, e.amount
              FROM core.expense e JOIN core.expense_category c USING (category_id) JOIN core.app_user u ON u.user_id = e.created_by
             WHERE e.branch_id = b AND e.status = 'COMPLETED' AND e.business_date BETWEEN d1 AND d2
               AND (prm->>'category_id' IS NULL OR e.category_id = (prm->>'category_id')::INT)
               AND (prm->>'paid_from' IS NULL OR e.paid_from::TEXT = prm->>'paid_from')) t;

    ELSIF p_code = 'expenses_by_category' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.amount DESC) INTO v FROM (
            SELECT c.name AS category, count(*) AS entries, sum(e.amount) AS amount,
                   round(100.0 * sum(e.amount) / NULLIF(sum(sum(e.amount)) OVER (), 0), 1) AS share
              FROM core.expense e JOIN core.expense_category c USING (category_id)
             WHERE e.branch_id = b AND e.status = 'COMPLETED' AND e.business_date BETWEEN d1 AND d2
             GROUP BY c.name) t;

    ELSIF p_code = 'profit_loss' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.day) INTO v FROM (
            SELECT d::DATE AS day,
                   COALESCE((SELECT sum(subtotal - discount_total) FROM core.sale s
                              WHERE s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date = d::DATE), 0) AS sales,
                   COALESCE((SELECT sum(amount) FROM core.expense e
                              WHERE e.branch_id = b AND e.status = 'COMPLETED' AND e.business_date = d::DATE), 0) AS expenses,
                   COALESCE((SELECT sum(subtotal - discount_total) FROM core.sale s
                              WHERE s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date = d::DATE), 0)
                 - COALESCE((SELECT sum(amount) FROM core.expense e
                              WHERE e.branch_id = b AND e.status = 'COMPLETED' AND e.business_date = d::DATE), 0) AS result
              FROM generate_series(d1, d2, INTERVAL '1 day') d) t;

    ELSIF p_code = 'receivables' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.balance DESC) INTO v FROM (
            SELECT c.full_name AS customer, c.phone, a2.area, a.balance, c.credit_limit,
                   (SELECT max(created_at) FROM core.sale s WHERE s.customer_id = c.customer_id AND s.status = 'COMPLETED') AS last_sale,
                   lp.last_payment,
                   CASE WHEN lp.last_payment IS NULL THEN NULL ELSE (current_date - lp.last_payment::DATE) END AS days_since_payment
              FROM core.customer c
              JOIN core.customer_account a USING (customer_id)
              LEFT JOIN core.customer_address a2 ON a2.customer_id = c.customer_id AND a2.is_default
              LEFT JOIN LATERAL (SELECT max(received_at) AS last_payment FROM core.payment y
                                  WHERE y.customer_id = c.customer_id AND y.status = 'COMPLETED') lp ON TRUE
             WHERE c.branch_id = b AND a.balance > 0) t;

    ELSIF p_code = 'deposits_held' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.deposit DESC) INTO v FROM (
            SELECT c.full_name AS customer, c.phone, p.name AS bottle, bb.qty_held AS bottles, bb.deposit_held AS deposit
              FROM core.customer_bottle_balance bb JOIN core.customer c USING (customer_id)
              JOIN core.product p ON p.product_id = bb.container_product_id
             WHERE c.branch_id = b AND bb.deposit_held > 0) t;

    -- ================================================================ BOTTLES
    ELSIF p_code = 'bottles_outstanding' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.held DESC) INTO v FROM (
            SELECT c.full_name AS customer, c.phone, a2.area, p.name AS bottle, bb.qty_held AS held, bb.deposit_held AS deposit,
                   GREATEST(bb.qty_held * p.base_price - bb.deposit_held, 0) AS not_covered, bb.updated_at AS last_movement
              FROM core.customer_bottle_balance bb JOIN core.customer c USING (customer_id)
              JOIN core.product p ON p.product_id = bb.container_product_id
              LEFT JOIN core.customer_address a2 ON a2.customer_id = c.customer_id AND a2.is_default
             WHERE c.branch_id = b AND bb.qty_held > 0) t;

    ELSIF p_code = 'bottle_movement' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.day) INTO v FROM (
            SELECT d::DATE AS day,
                   COALESCE((SELECT sum(l.qty) FROM core.sale_line l JOIN core.sale s USING (sale_id) JOIN core.product p USING (product_id)
                              WHERE s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date = d::DATE
                                AND p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0) AS full_out,
                   COALESCE((SELECT sum(l.empties_returned) FROM core.sale_line l JOIN core.sale s USING (sale_id)
                              WHERE s.branch_id = b AND s.status = 'COMPLETED' AND s.business_date = d::DATE), 0) AS empties_with_sales,
                   COALESCE((SELECT sum(qty) FROM core.bottle_return r WHERE r.branch_id = b AND r.business_date = d::DATE), 0) AS returned,
                   COALESCE((SELECT sum(qty_change) FILTER (WHERE qty_change > 0) FROM core.customer_bottle_movement m
                              WHERE m.branch_id = b AND (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE = d::DATE), 0) AS given_on_deposit_or_loan,
                   COALESCE((SELECT sum(owned_change) FROM core.customer_bottle_movement m
                              WHERE m.branch_id = b AND (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE = d::DATE), 0) AS sold_to_customers,
                   COALESCE((SELECT sum(qty_change) FROM core.customer_bottle_movement m
                              WHERE m.branch_id = b AND (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE = d::DATE), 0) AS net_with_customers
              FROM generate_series(d1, d2, INTERVAL '1 day') d) t;

    ELSIF p_code = 'bottle_returns' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC) INTO v FROM (
            SELECT r.created_at, r.return_no, c.full_name AS customer, p.name AS bottle, r.qty, r.damaged_qty AS damaged,
                   r.deposit_refunded AS refunded, r.refund_method::TEXT AS refund_method, u.full_name AS taken_by
              FROM core.bottle_return r JOIN core.customer c USING (customer_id)
              JOIN core.product p ON p.product_id = r.container_product_id LEFT JOIN core.app_user u ON u.user_id = r.created_by
             WHERE r.branch_id = b AND r.business_date BETWEEN d1 AND d2) t;

    -- ================================================================ STOCK
    ELSIF p_code = 'stock_on_hand' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.location_sort, t.location, t.product, t.state) INTO v FROM (
            SELECT CASE WHEN l.location_type = 'STORE' THEN 'Shop' ELSE l.name END AS location,
                   CASE WHEN l.location_type = 'STORE' THEN 0 ELSE 1 END AS location_sort,
                   p.name AS product, sb.stock_state::TEXT AS state, sb.qty,
                   CASE WHEN l.location_type = 'STORE' AND sb.stock_state IN ('FILLED', 'GOOD') THEN p.min_stock END AS min_stock,
                   (l.location_type = 'STORE' AND sb.stock_state IN ('FILLED', 'GOOD') AND p.min_stock > 0 AND sb.qty <= p.min_stock) AS low
              FROM core.stock_balance sb JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
             WHERE l.branch_id = b AND (sb.qty <> 0 OR (l.location_type = 'STORE' AND p.is_active))
               AND (prm->>'product_id' IS NULL OR p.product_id = (prm->>'product_id')::INT)) t;

    ELSIF p_code = 'stock_summary' THEN
        -- opening / in / out / closing per item for the whole branch; moves between the shop
        -- and rider vehicles cancel out and are left out of in/out
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.product, t.state) INTO v FROM (
            SELECT p.name AS product, m.stock_state::TEXT AS state,
                   COALESCE(sum(m.qty_change) FILTER (WHERE (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE < d1), 0) AS opening,
                   COALESCE(sum(m.qty_change) FILTER (WHERE (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN d1 AND d2
                                                       AND m.qty_change > 0 AND m.movement_type NOT IN ('LOAD', 'UNLOAD')), 0) AS stock_in,
                   COALESCE(-sum(m.qty_change) FILTER (WHERE (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN d1 AND d2
                                                        AND m.qty_change < 0 AND m.movement_type NOT IN ('LOAD', 'UNLOAD')), 0) AS stock_out,
                   COALESCE(sum(m.qty_change) FILTER (WHERE (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE <= d2), 0) AS closing
              FROM core.stock_movement m JOIN core.product p USING (product_id)
             WHERE m.branch_id = b AND (prm->>'product_id' IS NULL OR p.product_id = (prm->>'product_id')::INT)
             GROUP BY p.name, m.stock_state) t;

    ELSIF p_code = 'stock_movements' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC, t.movement_id DESC) INTO v FROM (
            SELECT m.movement_id, m.created_at, p.name AS product, m.stock_state::TEXT AS state, m.movement_type::TEXT AS movement,
                   m.qty_change AS change, m.ref_no, CASE WHEN l.location_type = 'STORE' THEN 'Shop' ELSE l.name END AS location,
                   u.full_name AS by_user, m.note
              FROM core.stock_movement m JOIN core.product p USING (product_id) JOIN core.stock_location l USING (location_id)
              LEFT JOIN core.app_user u ON u.user_id = m.created_by
             WHERE m.branch_id = b AND (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN d1 AND d2
               AND (prm->>'product_id' IS NULL OR m.product_id = (prm->>'product_id')::INT)
               AND (prm->>'movement_type' IS NULL OR m.movement_type::TEXT = prm->>'movement_type')
             ORDER BY m.created_at DESC LIMIT 5000) t;

    ELSIF p_code = 'refills' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC) INTO v FROM (
            SELECT r.created_at, r.batch_no, p.name AS bottle, r.qty, u.full_name AS by_user, r.notes
              FROM core.refill_batch r JOIN core.product p ON p.product_id = r.container_product_id
              LEFT JOIN core.app_user u ON u.user_id = r.created_by
             WHERE r.branch_id = b AND (r.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN d1 AND d2) t;

    ELSIF p_code = 'transfers' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC) INTO v FROM (
            SELECT x.created_at, x.transfer_no, CASE WHEN x.to_branch_id = b THEN 'In' ELSE 'Out' END AS direction,
                   x.from_branch, x.to_branch,
                   (SELECT string_agg((l->>'qty') || ' ' || (l->>'product') ||
                                      CASE WHEN l->>'received_qty' IS NOT NULL AND l->>'received_qty' <> l->>'qty'
                                           THEN ' (' || (l->>'received_qty') || ' arrived)' ELSE '' END, ', ')
                      FROM jsonb_array_elements(x.lines) l) AS items,
                   x.status::TEXT AS status, x.received_at
              FROM api.v_transfers x
             WHERE (x.from_branch_id = b OR x.to_branch_id = b)
               AND (x.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN d1 AND d2) t;

    ELSIF p_code = 'low_stock' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.qty) INTO v FROM (
            SELECT product_name AS product, CASE WHEN kind = 'CONTAINER' THEN 'Filled' ELSE 'In stock' END AS state,
                   qty, min_stock, min_stock - qty AS short_by
              FROM api.v_low_stock WHERE branch_id = b) t;

    -- ================================================================ DELIVERIES
    ELSIF p_code = 'deliveries_by_day' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.day) INTO v FROM (
            SELECT d::DATE AS day, count(o.*) AS orders,
                   count(o.*) FILTER (WHERE o.status = 'DELIVERED') AS delivered,
                   count(o.*) FILTER (WHERE o.status = 'FAILED') AS not_delivered,
                   count(o.*) FILTER (WHERE o.status = 'CANCELLED') AS cancelled,
                   count(o.*) FILTER (WHERE o.status IN ('PENDING', 'ASSIGNED')) AS open,
                   round(100.0 * count(o.*) FILTER (WHERE o.status = 'DELIVERED')
                         / NULLIF(count(o.*) FILTER (WHERE o.status <> 'CANCELLED'), 0), 1) AS success_rate,
                   COALESCE((SELECT sum(s.grand_total) FROM core.sale s WHERE s.branch_id = b AND s.status = 'COMPLETED'
                               AND s.channel = 'DELIVERY' AND s.business_date = d::DATE), 0) AS delivered_value
              FROM generate_series(d1, d2, INTERVAL '1 day') d
              LEFT JOIN core.delivery_order o ON o.branch_id = b AND o.requested_date = d::DATE
             GROUP BY d) t;

    ELSIF p_code = 'deliveries_by_rider' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.delivered DESC) INTO v FROM (
            SELECT u.full_name AS rider, count(*) AS assigned,
                   count(*) FILTER (WHERE o.status = 'DELIVERED') AS delivered,
                   count(*) FILTER (WHERE o.status = 'FAILED') AS not_delivered,
                   COALESCE(sum(s.grand_total) FILTER (WHERE o.status = 'DELIVERED'), 0) AS delivered_value,
                   COALESCE((SELECT sum(amount) FROM core.payment y WHERE y.received_by = u.user_id AND y.branch_id = b
                               AND y.status = 'COMPLETED' AND y.business_date BETWEEN d1 AND d2), 0) AS collected
              FROM core.delivery_order o JOIN core.app_user u ON u.user_id = o.rider_user_id
              LEFT JOIN core.sale s ON s.sale_id = o.sale_id
             WHERE o.branch_id = b AND o.requested_date BETWEEN d1 AND d2
             GROUP BY u.user_id, u.full_name) t;

    ELSIF p_code = 'rider_settlements' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.created_at DESC) INTO v FROM (
            SELECT s.created_at, s.settlement_no, r.full_name AS rider, s.cash_expected AS expected, s.cash_counted AS counted,
                   s.difference, s.digital_total AS digital, u.full_name AS settled_by, s.notes
              FROM core.rider_settlement s JOIN core.app_user r ON r.user_id = s.rider_user_id
              JOIN core.app_user u ON u.user_id = s.created_by
             WHERE s.branch_id = b AND s.business_date BETWEEN d1 AND d2) t;

    -- ================================================================ CUSTOMERS
    ELSIF p_code = 'new_customers' THEN
        SELECT jsonb_agg(to_jsonb(t) ORDER BY t.joined DESC) INTO v FROM (
            SELECT c.created_at AS joined, c.code, c.full_name AS customer, c.phone, a2.area, c.customer_type::TEXT AS type,
                   (SELECT count(*) FROM core.sale s WHERE s.customer_id = c.customer_id AND s.status = 'COMPLETED') AS sales,
                   COALESCE((SELECT sum(subtotal - discount_total) FROM core.sale s
                              WHERE s.customer_id = c.customer_id AND s.status = 'COMPLETED'), 0) AS bought
              FROM core.customer c LEFT JOIN core.customer_address a2 ON a2.customer_id = c.customer_id AND a2.is_default
             WHERE c.branch_id = b AND (c.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN d1 AND d2) t;

    ELSE
        RAISE EXCEPTION 'Unknown report %', p_code USING ERRCODE = 'WP404';
    END IF;

    RETURN COALESCE(v, '[]'::JSONB);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 18 applied.'
