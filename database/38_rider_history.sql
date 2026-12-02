-- @check: SELECT to_regprocedure('api.rider_history(integer,integer,integer,date,date)') IS NOT NULL
-- =====================================================================
-- 38_rider_history.sql   (migration - applied by update.bat)
--   Rider history, day by day: deliveries, full bottles out, empties back,
--   money collected; each delivery; and the customers who still hold the
--   shop's bottles (empties pending at the customer's side).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.rider_history(p_user_id INT, p_branch_id INT, p_rider_user_id INT DEFAULT NULL,
                                  p_from DATE DEFAULT NULL, p_to DATE DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_rider INT := COALESCE(p_rider_user_id, p_user_id);
    v_from  DATE := COALESCE(p_from, current_date - 29);
    v_to    DATE := COALESCE(p_to, current_date);
BEGIN
    IF v_rider = p_user_id THEN
        PERFORM core.authorize(p_user_id, p_branch_id);                -- a rider sees his own history
    ELSE
        PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.view', 'riders.settle']);
    END IF;
    IF v_to - v_from > 370 THEN RAISE EXCEPTION 'Choose at most one year' USING ERRCODE = 'WP422'; END IF;

    RETURN (
    WITH d AS (
        SELECT o.order_id, o.order_no, o.status, o.payment_plan, o.failure_reason, o.paid_in_advance,
               COALESCE(s.business_date, o.requested_date) AS day,
               c.customer_id, c.full_name AS customer, c.phone, concat_ws(', ', ad.address_line, ad.area) AS address,
               COALESCE(s.grand_total, 0) AS bill,
               COALESCE((SELECT sum(l.qty) FROM core.sale_line l JOIN core.product p USING (product_id)
                          WHERE l.sale_id = s.sale_id AND p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0) AS full_out,
               COALESCE((SELECT sum(l.empties_returned) FROM core.sale_line l WHERE l.sale_id = s.sale_id), 0)
                 + COALESCE(o.empties_picked, 0) AS empties_back,
               COALESCE((SELECT sum(y.amount) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED' AND y.method = 'CASH'), 0) AS cash,
               COALESCE((SELECT sum(y.amount) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED' AND y.method <> 'CASH'), 0) AS digital
          FROM core.delivery_order o
          JOIN core.customer c ON c.customer_id = o.customer_id
          LEFT JOIN core.customer_address ad ON ad.address_id = o.address_id
          LEFT JOIN core.sale s ON s.sale_id = o.sale_id
         WHERE o.rider_user_id = v_rider AND o.branch_id = p_branch_id
           AND o.status IN ('DELIVERED', 'FAILED')
           AND COALESCE(s.business_date, o.requested_date) BETWEEN v_from AND v_to
    ),
    d2 AS (
        SELECT *, GREATEST(bill - LEAST(paid_in_advance, bill) - cash - digital, 0) AS khata FROM d
    )
    SELECT jsonb_build_object(
        'from', v_from, 'to', v_to,
        'rider_name', (SELECT full_name FROM core.app_user WHERE user_id = v_rider),
        'days', COALESCE((SELECT jsonb_agg(x ORDER BY x.day DESC) FROM (
                    SELECT day,
                           count(*) FILTER (WHERE status = 'DELIVERED') AS deliveries,
                           count(*) FILTER (WHERE status = 'FAILED') AS not_delivered,
                           sum(full_out) AS full_out, sum(empties_back) AS empties_back,
                           GREATEST(sum(full_out) - sum(empties_back), 0) AS empties_short,
                           sum(cash) AS cash, sum(digital) AS digital, sum(khata) AS khata
                      FROM d2 GROUP BY day) x), '[]'),
        'deliveries', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                          'day', day, 'order_no', order_no, 'status', status, 'reason', failure_reason, 'plan', payment_plan,
                          'customer', customer, 'phone', phone, 'address', address, 'full_out', full_out,
                          'empties_back', empties_back, 'bill', bill, 'cash', cash, 'digital', digital, 'khata', khata)
                          ORDER BY day DESC, order_no DESC) FROM d2), '[]'),
        'totals', (SELECT jsonb_build_object('deliveries', count(*) FILTER (WHERE status = 'DELIVERED'),
                                             'full_out', COALESCE(sum(full_out), 0), 'empties_back', COALESCE(sum(empties_back), 0),
                                             'cash', COALESCE(sum(cash), 0), 'digital', COALESCE(sum(digital), 0),
                                             'khata', COALESCE(sum(khata), 0)) FROM d2),
        -- customers this rider serves who still have the shop's bottles: empties to bring back
        'pending', COALESCE((SELECT jsonb_agg(jsonb_build_object('customer_id', c.customer_id, 'customer', c.full_name,
                          'phone', c.phone, 'address', concat_ws(', ', ad.address_line, ad.area),
                          'bottles_held', b.held, 'last_delivered', last.day) ORDER BY b.held DESC, c.full_name)
                      FROM (SELECT o.customer_id, max(o.delivered_at)::date AS day
                              FROM core.delivery_order o
                             WHERE o.rider_user_id = v_rider AND o.branch_id = p_branch_id AND o.status = 'DELIVERED'
                               AND o.delivered_at >= now() - interval '120 days'
                             GROUP BY o.customer_id) last
                      JOIN core.customer c ON c.customer_id = last.customer_id
                      JOIN LATERAL (SELECT COALESCE(sum(qty_held), 0) AS held FROM core.customer_bottle_balance
                                     WHERE customer_id = c.customer_id) b ON b.held > 0
                      LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default), '[]'))
    FROM (SELECT 1) one);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 38 applied.'
