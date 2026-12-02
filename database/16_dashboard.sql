-- @check: SELECT to_regprocedure('api.dashboard(integer,integer,integer)') IS NOT NULL
-- =====================================================================
-- 16_dashboard.sql   (migration - applied by update.bat)
--   api.dashboard          : everything the dashboard shows for one branch
--   api.branch_comparison  : branches side by side (owner / manager)
--   api.rider_dashboard    : a rider's own day and recent days
-- Money-sensitive parts (expenses, profit, money owed, top customers)
-- are returned only to owners and managers.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.dashboard(p_user_id INT, p_branch_id INT, p_days INT DEFAULT 30)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_mgr   BOOLEAN;
    v_days  INT := LEAST(GREATEST(COALESCE(p_days, 30), 1), 366);
    v_today DATE := current_date;
    v_from  DATE := current_date - (LEAST(GREATEST(COALESCE(p_days, 30), 1), 366) - 1);
    v_out   JSONB;
BEGIN
    v_user := core.authorize(p_user_id, p_branch_id);
    IF v_user.role = 'RIDER' THEN
        RAISE EXCEPTION 'Riders use their own screen' USING ERRCODE = 'WP403';
    END IF;
    v_mgr := v_user.role IN ('OWNER', 'MANAGER');

    WITH
    sales AS (
        SELECT * FROM core.sale
         WHERE branch_id = p_branch_id AND status = 'COMPLETED' AND business_date BETWEEN v_from AND v_today
    ),
    pays AS (
        SELECT * FROM core.payment
         WHERE branch_id = p_branch_id AND status = 'COMPLETED' AND business_date BETWEEN v_from AND v_today
    ),
    exps AS (
        SELECT e.*, c.name AS category FROM core.expense e JOIN core.expense_category c USING (category_id)
         WHERE e.branch_id = p_branch_id AND e.status = 'COMPLETED' AND e.business_date BETWEEN v_from AND v_today
    ),
    lines AS (
        SELECT sl.*, p.name AS product_name, p.kind, s.business_date
          FROM core.sale_line sl JOIN sales s USING (sale_id) JOIN core.product p USING (product_id)
    ),
    days AS (SELECT d::DATE AS day FROM generate_series(v_from, v_today, INTERVAL '1 day') d)
    SELECT jsonb_build_object(
        'branch_id', p_branch_id,
        'days', v_days,
        'date_from', v_from,
        'date_to', v_today,
        'full_access', v_mgr,

        'kpi', jsonb_build_object(
            'sales_today',      (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM sales WHERE business_date = v_today),
            'sales_yesterday',  (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM core.sale
                                  WHERE branch_id = p_branch_id AND status = 'COMPLETED' AND business_date = v_today - 1),
            'invoices_today',   (SELECT count(*) FROM sales WHERE business_date = v_today),
            'collected_today',  (SELECT COALESCE(sum(amount), 0) FROM pays WHERE business_date = v_today),
            'deposits_today',   (SELECT COALESCE(sum(deposit_total), 0) FROM sales WHERE business_date = v_today),
            'credit_today',     (SELECT COALESCE(sum(GREATEST(balance_due, 0)), 0) FROM sales WHERE business_date = v_today),
            'expenses_today',   CASE WHEN v_mgr THEN (SELECT COALESCE(sum(amount), 0) FROM exps WHERE business_date = v_today) END,
            'profit_today',     CASE WHEN v_mgr THEN
                                  (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM sales WHERE business_date = v_today)
                                - (SELECT COALESCE(sum(amount), 0) FROM exps WHERE business_date = v_today) END,
            'sales_period',     (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM sales),
            'expenses_period',  CASE WHEN v_mgr THEN (SELECT COALESCE(sum(amount), 0) FROM exps) END,
            'refills_today',    (SELECT COALESCE(sum(qty), 0) FROM lines WHERE business_date = v_today
                                    AND kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')),
            'deliveries_done',    (SELECT count(*) FROM core.delivery_order WHERE branch_id = p_branch_id
                                    AND requested_date = v_today AND status = 'DELIVERED'),
            'deliveries_open',    (SELECT count(*) FROM core.delivery_order WHERE branch_id = p_branch_id
                                    AND requested_date = v_today AND status IN ('PENDING', 'ASSIGNED')),
            'deliveries_failed',  (SELECT count(*) FROM core.delivery_order WHERE branch_id = p_branch_id
                                    AND requested_date = v_today AND status = 'FAILED'),
            'bottles_with_customers', (SELECT COALESCE(sum(bb.qty_held), 0) FROM core.customer_bottle_balance bb
                                        JOIN core.customer c USING (customer_id) WHERE c.branch_id = p_branch_id),
            'money_owed',       CASE WHEN v_mgr THEN (SELECT COALESCE(sum(a.balance), 0) FROM core.customer_account a
                                    JOIN core.customer c USING (customer_id)
                                   WHERE c.branch_id = p_branch_id AND a.balance > 0) END,
            'customers_owing',  CASE WHEN v_mgr THEN (SELECT count(*) FROM core.customer_account a
                                    JOIN core.customer c USING (customer_id)
                                   WHERE c.branch_id = p_branch_id AND a.balance > 0) END,
            'new_customers_period', (SELECT count(*) FROM core.customer WHERE branch_id = p_branch_id
                                      AND created_at::DATE BETWEEN v_from AND v_today),
            'filled_in_shop',   (SELECT COALESCE(sum(sb.qty), 0) FROM core.stock_balance sb
                                   JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
                                  WHERE l.branch_id = p_branch_id AND l.location_type = 'STORE'
                                    AND p.kind = 'CONTAINER' AND sb.stock_state = 'FILLED'),
            'empty_in_shop',    (SELECT COALESCE(sum(sb.qty), 0) FROM core.stock_balance sb
                                   JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
                                  WHERE l.branch_id = p_branch_id AND l.location_type = 'STORE'
                                    AND p.kind = 'CONTAINER' AND sb.stock_state = 'EMPTY'),
            'low_stock_items',  (SELECT count(*) FROM api.v_low_stock WHERE branch_id = p_branch_id)
        ),

        -- one row per day of the period
        'daily', (SELECT jsonb_agg(jsonb_build_object(
                     'day', d.day,
                     'sales', COALESCE((SELECT sum(subtotal - discount_total) FROM sales s WHERE s.business_date = d.day), 0),
                     'invoices', (SELECT count(*) FROM sales s WHERE s.business_date = d.day),
                     'collected', COALESCE((SELECT sum(amount) FROM pays y WHERE y.business_date = d.day), 0),
                     'expenses', CASE WHEN v_mgr THEN COALESCE((SELECT sum(amount) FROM exps e WHERE e.business_date = d.day), 0) END,
                     'full_out', COALESCE((SELECT sum(qty) FROM lines l WHERE l.business_date = d.day
                                            AND l.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0),
                     'empties_in', COALESCE((SELECT sum(empties_returned) FROM lines l WHERE l.business_date = d.day), 0)
                                 + COALESCE((SELECT sum(qty) FROM core.bottle_return r
                                              WHERE r.branch_id = p_branch_id AND r.business_date = d.day), 0)
                   ) ORDER BY d.day) FROM days d),

        -- sales by hour today
        'hourly', (SELECT jsonb_agg(jsonb_build_object('hour', h, 'sales', COALESCE(x.amt, 0), 'invoices', COALESCE(x.n, 0)) ORDER BY h)
                     FROM generate_series(0, 23) h
                     LEFT JOIN (SELECT EXTRACT(HOUR FROM created_at AT TIME ZONE 'Asia/Karachi')::INT AS hr,
                                       sum(subtotal - discount_total) AS amt, count(*) AS n
                                  FROM sales WHERE business_date = v_today GROUP BY 1) x ON x.hr = h),

        'products', COALESCE((SELECT jsonb_agg(t ORDER BY t.revenue DESC) FROM (
                        SELECT product_name AS name, sum(qty) AS qty, sum(line_amount + bottle_amount) AS revenue
                          FROM lines GROUP BY product_name ORDER BY 3 DESC LIMIT 8) t), '[]'),

        'payment_methods', COALESCE((SELECT jsonb_agg(t ORDER BY t.amount DESC) FROM (
                        SELECT method::TEXT AS method, sum(amount) AS amount, count(*) AS payments
                          FROM pays GROUP BY method) t), '[]'),

        'channels', COALESCE((SELECT jsonb_agg(t) FROM (
                        SELECT channel::TEXT AS channel, count(*) AS invoices, sum(subtotal - discount_total) AS sales
                          FROM sales GROUP BY channel) t), '[]'),

        'expense_categories', CASE WHEN v_mgr THEN COALESCE((SELECT jsonb_agg(t ORDER BY t.amount DESC) FROM (
                        SELECT category, sum(amount) AS amount FROM exps GROUP BY category) t), '[]') END,

        'top_customers', CASE WHEN v_mgr THEN COALESCE((SELECT jsonb_agg(t ORDER BY t.sales DESC) FROM (
                        SELECT c.full_name AS name, count(*) AS invoices, sum(s.subtotal - s.discount_total) AS sales
                          FROM sales s JOIN core.customer c USING (customer_id)
                         GROUP BY c.customer_id, c.full_name ORDER BY 3 DESC LIMIT 8) t), '[]') END,

        'riders', COALESCE((SELECT jsonb_agg(t ORDER BY t.delivered DESC) FROM (
                        SELECT u.full_name AS name,
                               count(*) FILTER (WHERE o.status = 'DELIVERED') AS delivered,
                               count(*) FILTER (WHERE o.status = 'FAILED') AS failed
                          FROM core.delivery_order o JOIN core.app_user u ON u.user_id = o.rider_user_id
                         WHERE o.branch_id = p_branch_id AND o.requested_date BETWEEN v_from AND v_today
                         GROUP BY u.full_name) t), '[]'),

        'stock', COALESCE((SELECT jsonb_agg(t ORDER BY t.kind, t.name) FROM (
                        SELECT p.name, p.kind::TEXT AS kind, p.min_stock,
                               COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state IN ('FILLED', 'GOOD')), 0) AS qty,
                               COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'EMPTY'), 0) AS empty
                          FROM core.product p
                          JOIN core.stock_location l ON l.branch_id = p_branch_id AND l.location_type = 'STORE'
                          LEFT JOIN core.stock_balance sb ON sb.location_id = l.location_id AND sb.product_id = p.product_id
                         WHERE p.is_active AND p.kind IN ('CONTAINER', 'RETAIL')
                         GROUP BY p.product_id, p.name, p.kind, p.min_stock) t), '[]')
    ) INTO v_out;

    RETURN v_out;
END$$;

-- Branches side by side over the period (owner: all; manager: own branches)
CREATE FUNCTION api.branch_comparison(p_user_id INT, p_days INT DEFAULT 30)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user core.app_user;
    v_from DATE := current_date - (LEAST(GREATEST(COALESCE(p_days, 30), 1), 366) - 1);
BEGIN
    v_user := core.authorize(p_user_id, NULL, ARRAY['OWNER', 'MANAGER']::core.user_role[]);
    RETURN COALESCE((SELECT jsonb_agg(t ORDER BY t.sales DESC) FROM (
        SELECT b.branch_id, b.name,
               COALESCE((SELECT sum(subtotal - discount_total) FROM core.sale s
                          WHERE s.branch_id = b.branch_id AND s.status = 'COMPLETED' AND s.business_date >= v_from), 0) AS sales,
               COALESCE((SELECT sum(amount) FROM core.expense e
                          WHERE e.branch_id = b.branch_id AND e.status = 'COMPLETED' AND e.business_date >= v_from), 0) AS expenses,
               (SELECT count(*) FROM core.sale s
                 WHERE s.branch_id = b.branch_id AND s.status = 'COMPLETED' AND s.business_date >= v_from) AS invoices,
               COALESCE((SELECT sum(bb.qty_held) FROM core.customer_bottle_balance bb
                          JOIN core.customer c USING (customer_id) WHERE c.branch_id = b.branch_id), 0) AS bottles_out
          FROM core.branch b
         WHERE b.is_active
           AND (v_user.role = 'OWNER' OR EXISTS (SELECT 1 FROM core.user_branch ub
                                                  WHERE ub.user_id = p_user_id AND ub.branch_id = b.branch_id))
    ) t), '[]');
END$$;

-- A rider's own numbers
CREATE FUNCTION api.rider_dashboard(p_user_id INT, p_days INT DEFAULT 7)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_from DATE := current_date - (LEAST(GREATEST(COALESCE(p_days, 7), 1), 90) - 1);
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['RIDER']::core.user_role[]);
    RETURN jsonb_build_object(
        'daily', (SELECT jsonb_agg(jsonb_build_object(
                     'day', d::DATE,
                     'delivered', (SELECT count(*) FROM core.delivery_order o
                                    WHERE o.rider_user_id = p_user_id AND o.status = 'DELIVERED' AND o.requested_date = d::DATE),
                     'failed', (SELECT count(*) FROM core.delivery_order o
                                 WHERE o.rider_user_id = p_user_id AND o.status = 'FAILED' AND o.requested_date = d::DATE),
                     'collected', COALESCE((SELECT sum(amount) FROM core.payment y
                                             WHERE y.received_by = p_user_id AND y.status = 'COMPLETED'
                                               AND y.business_date = d::DATE), 0)
                   ) ORDER BY d) FROM generate_series(v_from, current_date, INTERVAL '1 day') d)
    );
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 16 applied.'
