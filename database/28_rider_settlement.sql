-- @check: SELECT to_regprocedure('api.rider_settlement_preview(integer,integer,integer)') IS NOT NULL
-- =====================================================================
-- 28_rider_settlement.sql   (migration - applied by update.bat)
--   Rider settlement with a breakdown per delivery: how much was paid at
--   the counter, collected by the rider (cash / digital) and put on khata.
--   Only the cash the rider collected is counted; the breakdown is kept with
--   the settlement so it can be printed again.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.delivery_order ADD COLUMN settlement_id BIGINT REFERENCES core.rider_settlement;
CREATE INDEX ix_delivery_order_unsettled ON core.delivery_order (rider_user_id)
    WHERE status = 'DELIVERED' AND settlement_id IS NULL;
ALTER TABLE core.rider_settlement ADD COLUMN breakdown JSONB;

-- Everything a rider has not settled yet
CREATE FUNCTION core.rider_breakdown(p_branch_id INT, p_rider_user_id INT) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    WITH dels AS (
        SELECT o.order_id, o.order_no, o.delivered_at, o.payment_plan, o.paid_in_advance AS paid_at_counter,
               c.full_name AS customer, s.sale_id, s.invoice_no, s.grand_total AS bill,
               COALESCE((SELECT sum(l.qty) FROM core.sale_line l JOIN core.product p USING (product_id)
                          WHERE l.sale_id = s.sale_id AND p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0) AS bottles,
               COALESCE((SELECT sum(l.empties_returned) FROM core.sale_line l WHERE l.sale_id = s.sale_id), 0) AS empties,
               COALESCE((SELECT sum(l.line_amount) FROM core.sale_line l JOIN core.product p USING (product_id)
                          WHERE l.sale_id = s.sale_id AND p.kind = 'SERVICE'), 0) AS delivery_charge,
               COALESCE((SELECT sum(y.amount) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                            AND y.method = 'CASH'), 0) AS rider_cash,
               COALESCE((SELECT sum(y.amount) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                            AND y.method <> 'CASH'), 0) AS rider_digital,
               (SELECT string_agg(DISTINCT y.method::TEXT, ', ') FROM core.payment y
                 WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED' AND y.method <> 'CASH') AS digital_methods
          FROM core.delivery_order o
          JOIN core.customer c ON c.customer_id = o.customer_id
          JOIN core.sale s ON s.sale_id = o.sale_id
         WHERE o.rider_user_id = p_rider_user_id AND o.branch_id = p_branch_id
           AND o.status = 'DELIVERED' AND o.settlement_id IS NULL
    ),
    d AS (
        SELECT *, GREATEST(bill - paid_at_counter - rider_cash - rider_digital, 0) AS on_khata FROM dels
    ),
    other AS (   -- money the rider took that is not for one of these deliveries (e.g. old khata)
        SELECT y.payment_id, y.received_at, COALESCE(c.full_name, 'Walk-in') AS customer, y.method::TEXT AS method,
               y.amount, y.reference
          FROM core.payment y LEFT JOIN core.customer c ON c.customer_id = y.customer_id
         WHERE y.received_by = p_rider_user_id AND y.branch_id = p_branch_id
           AND y.settlement_id IS NULL AND y.status = 'COMPLETED'
           AND (y.sale_id IS NULL OR y.sale_id NOT IN (SELECT sale_id FROM d))
    )
    SELECT jsonb_build_object(
        'deliveries', COALESCE((SELECT jsonb_agg(to_jsonb(d) - 'sale_id' - 'order_id' ORDER BY delivered_at) FROM d), '[]'),
        'other_collections', COALESCE((SELECT jsonb_agg(to_jsonb(other) - 'payment_id' ORDER BY received_at) FROM other), '[]'),
        'not_delivered', COALESCE((SELECT jsonb_agg(jsonb_build_object('order_no', o.order_no, 'customer', c.full_name,
                                       'reason', o.failure_reason) ORDER BY o.order_no)
                                     FROM core.delivery_order o JOIN core.customer c USING (customer_id)
                                    WHERE o.rider_user_id = p_rider_user_id AND o.branch_id = p_branch_id
                                      AND o.status = 'FAILED' AND o.requested_date >= current_date - 1), '[]'),
        'still_assigned', (SELECT count(*) FROM core.delivery_order
                            WHERE rider_user_id = p_rider_user_id AND branch_id = p_branch_id AND status = 'ASSIGNED'),
        'totals', jsonb_build_object(
            'orders', (SELECT count(*) FROM d),
            'bottles', (SELECT COALESCE(sum(bottles), 0) FROM d),
            'empties', (SELECT COALESCE(sum(empties), 0) FROM d),
            'bills', (SELECT COALESCE(sum(bill), 0) FROM d),
            'delivery_charges', (SELECT COALESCE(sum(delivery_charge), 0) FROM d),
            'paid_at_counter', (SELECT COALESCE(sum(LEAST(paid_at_counter, bill)), 0) FROM d),
            'rider_cash', (SELECT COALESCE(sum(rider_cash), 0) FROM d),
            'rider_digital', (SELECT COALESCE(sum(rider_digital), 0) FROM d),
            'on_khata', (SELECT COALESCE(sum(on_khata), 0) FROM d),
            'other_cash', (SELECT COALESCE(sum(amount) FILTER (WHERE method = 'CASH'), 0) FROM other),
            'other_digital', (SELECT COALESCE(sum(amount) FILTER (WHERE method <> 'CASH'), 0) FROM other),
            -- what the rider must hand in: every unsettled cash payment he received
            'cash_to_hand_in', (SELECT COALESCE(sum(amount), 0) FROM core.payment
                                 WHERE received_by = p_rider_user_id AND branch_id = p_branch_id AND method = 'CASH'
                                   AND settlement_id IS NULL AND status = 'COMPLETED'),
            'digital_to_check', (SELECT COALESCE(sum(amount), 0) FROM core.payment
                                  WHERE received_by = p_rider_user_id AND branch_id = p_branch_id AND method <> 'CASH'
                                    AND settlement_id IS NULL AND status = 'COMPLETED')),
        'vehicle', (SELECT COALESCE(jsonb_agg(jsonb_build_object('product', p.name, 'state', sb.stock_state, 'qty', sb.qty)
                                    ORDER BY p.name, sb.stock_state), '[]')
                      FROM core.stock_balance sb JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
                     WHERE l.rider_user_id = p_rider_user_id AND l.branch_id = p_branch_id AND sb.qty <> 0));
$$;

CREATE FUNCTION api.rider_settlement_preview(p_user_id INT, p_branch_id INT, p_rider_user_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['riders.settle']);
    RETURN core.rider_breakdown(p_branch_id, p_rider_user_id)
        || jsonb_build_object('rider_name', (SELECT full_name FROM core.app_user WHERE user_id = p_rider_user_id));
END$$;

CREATE FUNCTION api.get_rider_settlement(p_user_id INT, p_settlement_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE s core.rider_settlement;
BEGIN
    SELECT * INTO s FROM core.rider_settlement WHERE settlement_id = p_settlement_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Settlement not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, s.branch_id, ARRAY['riders.settle', 'reports.view']);
    RETURN to_jsonb(s) || jsonb_build_object(
        'rider_name', (SELECT full_name FROM core.app_user WHERE user_id = s.rider_user_id),
        'settled_by', (SELECT full_name FROM core.app_user WHERE user_id = s.created_by),
        'branch_name', (SELECT name FROM core.branch WHERE branch_id = s.branch_id));
END$$;

CREATE OR REPLACE FUNCTION api.settle_rider(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_cash_counted NUMERIC, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_cash    NUMERIC(12,2);
    v_digital NUMERIC(12,2);
    v_count   INT;
    v_id      BIGINT;
    v_no      TEXT;
    v_van     INT;
    v_bd      JSONB;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['riders.settle']);
    v_van := core.rider_location(p_rider_user_id, p_branch_id);
    IF p_cash_counted IS NULL OR p_cash_counted < 0 THEN
        RAISE EXCEPTION 'Enter the cash counted' USING ERRCODE = 'WP422';
    END IF;

    -- lock the rider's open payments
    PERFORM 1 FROM core.payment
     WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
       AND settlement_id IS NULL AND status = 'COMPLETED'
       FOR UPDATE;

    SELECT COALESCE(sum(amount) FILTER (WHERE method = 'CASH'), 0),
           COALESCE(sum(amount) FILTER (WHERE method <> 'CASH'), 0),
           count(*)
      INTO v_cash, v_digital, v_count
      FROM core.payment
     WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
       AND settlement_id IS NULL AND status = 'COMPLETED';

    -- lock the rider's delivered orders that are not settled yet
    PERFORM 1 FROM core.delivery_order
     WHERE rider_user_id = p_rider_user_id AND branch_id = p_branch_id
       AND status = 'DELIVERED' AND settlement_id IS NULL
       FOR UPDATE;
    v_bd := core.rider_breakdown(p_branch_id, p_rider_user_id);

    IF v_count = 0 AND p_cash_counted = 0 AND jsonb_array_length(v_bd->'deliveries') = 0 THEN
        RAISE EXCEPTION 'Nothing to settle for this rider' USING ERRCODE = 'WP409';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'STL');
    INSERT INTO core.rider_settlement (settlement_no, branch_id, rider_user_id, cash_expected, cash_counted,
                                       difference, digital_total, payments_count, notes, created_by)
    VALUES (v_no, p_branch_id, p_rider_user_id, v_cash, p_cash_counted, p_cash_counted - v_cash,
            v_digital, v_count, p_notes, p_user_id)
    RETURNING settlement_id INTO v_id;

    UPDATE core.rider_settlement SET breakdown = v_bd WHERE settlement_id = v_id;
    UPDATE core.delivery_order SET settlement_id = v_id
     WHERE rider_user_id = p_rider_user_id AND branch_id = p_branch_id
       AND status = 'DELIVERED' AND settlement_id IS NULL;

    UPDATE core.payment SET settlement_id = v_id
     WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
       AND settlement_id IS NULL AND status = 'COMPLETED';

    RETURN jsonb_build_object(
        'settlement_id', v_id, 'settlement_no', v_no,
        'cash_expected', v_cash, 'cash_counted', p_cash_counted, 'difference', p_cash_counted - v_cash,
        'digital_total', v_digital, 'payments', v_count,
        'vehicle_stock', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                                 'product', p.name, 'state', sb.stock_state, 'qty', sb.qty)), '[]')
                            FROM core.stock_balance sb JOIN core.product p USING (product_id)
                           WHERE sb.location_id = v_van AND sb.qty <> 0));
END$$;

REVOKE ALL ON FUNCTION core.rider_breakdown(INT, INT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 28 applied.'
