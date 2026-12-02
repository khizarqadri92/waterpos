-- @check: SELECT to_regprocedure('api.settle_rider_orders(integer,integer,integer,bigint[],bigint[],numeric,text)') IS NOT NULL
-- =====================================================================
-- 31_settle_selected.sql   (migration - applied by update.bat)
--   Settle the deliveries (customers) you tick: for each one its cash and
--   digital payments are settled, counter-paid and khata amounts confirmed.
--   Other money the rider took (old khata) can be ticked too.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE OR REPLACE FUNCTION core.rider_breakdown(p_branch_id INT, p_rider_user_id INT) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    WITH dels AS (
        SELECT o.order_id, o.order_no, o.delivered_at, o.payment_plan, o.paid_in_advance AS paid_at_counter,
               o.counter_settlement_id, o.khata_settlement_id,
               c.full_name AS customer, c.phone, ad.address_line, ad.area, c.billing_mode,
               s.sale_id, s.invoice_no, s.grand_total AS bill,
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
                 WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED' AND y.method <> 'CASH') AS digital_methods,
               COALESCE((SELECT sum(y.amount) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                            AND y.method = 'CASH' AND y.settlement_id IS NULL), 0) AS cash_open,
               COALESCE((SELECT sum(y.amount) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                            AND y.method <> 'CASH' AND y.settlement_id IS NULL), 0) AS digital_open,
               EXISTS (SELECT 1 FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                          AND y.method = 'CASH' AND y.settlement_id IS NOT NULL) AS cash_settled,
               EXISTS (SELECT 1 FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                          AND y.method <> 'CASH' AND y.settlement_id IS NOT NULL) AS digital_settled
          FROM core.delivery_order o
          JOIN core.customer c ON c.customer_id = o.customer_id
          LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
          JOIN core.sale s ON s.sale_id = o.sale_id
         WHERE o.rider_user_id = p_rider_user_id AND o.branch_id = p_branch_id
           AND o.status = 'DELIVERED' AND o.settlement_id IS NULL
    ),
    d AS (
        SELECT *, GREATEST(bill - paid_at_counter - rider_cash - rider_digital, 0) AS on_khata,
               counter_settlement_id IS NOT NULL AS counter_done, khata_settlement_id IS NOT NULL AS khata_done,
               CASE WHEN counter_settlement_id IS NULL THEN LEAST(paid_at_counter, bill) ELSE 0 END AS counter_open,
               CASE WHEN khata_settlement_id IS NULL THEN GREATEST(bill - paid_at_counter - rider_cash - rider_digital, 0) ELSE 0 END AS khata_open
          FROM dels
    ),
    pays AS (   -- every payment the rider took that is not settled yet
        SELECT y.payment_id, y.received_at, COALESCE(c.full_name, 'Walk-in') AS customer, y.method::TEXT AS method,
               y.amount, y.reference, o.order_no, (y.sale_id IS NULL OR o.order_id IS NULL) AS other
          FROM core.payment y
          LEFT JOIN core.customer c ON c.customer_id = y.customer_id
          LEFT JOIN core.delivery_order o ON o.sale_id = y.sale_id AND y.sale_id IS NOT NULL
         WHERE y.received_by = p_rider_user_id AND y.branch_id = p_branch_id
           AND y.settlement_id IS NULL AND y.status = 'COMPLETED'
    ),
    counter_items AS (SELECT order_id, order_no, customer, delivered_at, bill, LEAST(paid_at_counter, bill) AS amount
                        FROM d WHERE paid_at_counter > 0 AND NOT counter_done),
    khata_items AS (SELECT order_id, order_no, customer, delivered_at, bill, on_khata AS amount
                      FROM d WHERE on_khata > 0 AND NOT khata_done)
    SELECT jsonb_build_object(
        'deliveries', COALESCE((SELECT jsonb_agg(to_jsonb(d) - 'sale_id' - 'counter_settlement_id' - 'khata_settlement_id'
                                        ORDER BY delivered_at) FROM d), '[]'),
        'cash_items', COALESCE((SELECT jsonb_agg(to_jsonb(pays) ORDER BY received_at) FROM pays WHERE method = 'CASH'), '[]'),
        'digital_items', COALESCE((SELECT jsonb_agg(to_jsonb(pays) ORDER BY received_at) FROM pays WHERE method <> 'CASH'), '[]'),
        'counter_items', COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY delivered_at) FROM counter_items x), '[]'),
        'khata_items', COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY delivered_at) FROM khata_items x), '[]'),
        'other_collections', COALESCE((SELECT jsonb_agg(to_jsonb(pays) ORDER BY received_at) FROM pays WHERE other), '[]'),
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
            'rider_cash', (SELECT COALESCE(sum(rider_cash), 0) FROM d),
            'rider_digital', (SELECT COALESCE(sum(rider_digital), 0) FROM d),
            'other_cash', (SELECT COALESCE(sum(amount), 0) FROM pays WHERE other AND method = 'CASH'),
            'other_digital', (SELECT COALESCE(sum(amount), 0) FROM pays WHERE other AND method <> 'CASH'),
            -- the four parts still open
            'cash_to_hand_in', (SELECT COALESCE(sum(amount), 0) FROM pays WHERE method = 'CASH'),
            'digital_to_check', (SELECT COALESCE(sum(amount), 0) FROM pays WHERE method <> 'CASH'),
            'paid_at_counter', (SELECT COALESCE(sum(amount), 0) FROM counter_items),
            'on_khata', (SELECT COALESCE(sum(amount), 0) FROM khata_items),
            'counter_orders', (SELECT count(*) FROM counter_items),
            'khata_orders', (SELECT count(*) FROM khata_items)),
        'vehicle', (SELECT COALESCE(jsonb_agg(jsonb_build_object('product', p.name, 'state', sb.stock_state, 'qty', sb.qty)
                                    ORDER BY p.name, sb.stock_state), '[]')
                      FROM core.stock_balance sb JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
                     WHERE l.rider_user_id = p_rider_user_id AND l.branch_id = p_branch_id AND sb.qty <> 0));
$$;

CREATE FUNCTION api.settle_rider_orders(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_order_ids BIGINT[], p_payment_ids BIGINT[] DEFAULT NULL,
    p_cash_counted NUMERIC DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_bd     JSONB;
    v_rows   JSONB;
    v_other  JSONB;
    v_pays   BIGINT[];
    v_cash   NUMERIC(12,2);
    v_dig    NUMERIC(12,2);
    v_count  INT;
    v_id     BIGINT;
    v_no     TEXT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['riders.settle']);
    PERFORM core.rider_location(p_rider_user_id, p_branch_id);
    IF COALESCE(cardinality(p_order_ids), 0) = 0 AND COALESCE(cardinality(p_payment_ids), 0) = 0 THEN
        RAISE EXCEPTION 'Tick at least one customer' USING ERRCODE = 'WP422';
    END IF;

    PERFORM 1 FROM core.payment WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
                                  AND settlement_id IS NULL AND status = 'COMPLETED' FOR UPDATE;
    PERFORM 1 FROM core.delivery_order WHERE rider_user_id = p_rider_user_id AND branch_id = p_branch_id
                                         AND status = 'DELIVERED' AND settlement_id IS NULL FOR UPDATE;
    v_bd := core.rider_breakdown(p_branch_id, p_rider_user_id);
    v_rows := COALESCE((SELECT jsonb_agg(d) FROM jsonb_array_elements(v_bd->'deliveries') d
                         WHERE (d->>'order_id')::BIGINT = ANY (COALESCE(p_order_ids, '{}'))), '[]');
    v_other := COALESCE((SELECT jsonb_agg(x) FROM jsonb_array_elements(v_bd->'other_collections') x
                          WHERE (x->>'payment_id')::BIGINT = ANY (COALESCE(p_payment_ids, '{}'))), '[]');
    IF jsonb_array_length(v_rows) + jsonb_array_length(v_other) = 0 THEN
        RAISE EXCEPTION 'These are already settled' USING ERRCODE = 'WP409';
    END IF;

    -- the open payments of the ticked deliveries, plus the ticked other payments
    SELECT array_agg(y.payment_id),
           COALESCE(sum(y.amount) FILTER (WHERE y.method = 'CASH'), 0),
           COALESCE(sum(y.amount) FILTER (WHERE y.method <> 'CASH'), 0), count(*)
      INTO v_pays, v_cash, v_dig, v_count
      FROM core.payment y
     WHERE y.received_by = p_rider_user_id AND y.branch_id = p_branch_id
       AND y.settlement_id IS NULL AND y.status = 'COMPLETED'
       AND (y.sale_id IN (SELECT (d->>'sale_id')::BIGINT FROM jsonb_array_elements(v_rows) d WHERE d ? 'sale_id')
            OR y.sale_id IN (SELECT sale_id FROM core.delivery_order
                              WHERE order_id IN (SELECT (d->>'order_id')::BIGINT FROM jsonb_array_elements(v_rows) d))
            OR y.payment_id IN (SELECT (x->>'payment_id')::BIGINT FROM jsonb_array_elements(v_other) x));

    IF v_cash > 0 AND (p_cash_counted IS NULL OR p_cash_counted < 0) THEN
        RAISE EXCEPTION 'Enter the cash counted for these customers' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'STL');
    INSERT INTO core.rider_settlement (settlement_no, branch_id, rider_user_id, cash_expected, cash_counted, difference,
                                       digital_total, payments_count, notes, created_by, part, breakdown)
    VALUES (v_no, p_branch_id, p_rider_user_id, v_cash, COALESCE(p_cash_counted, 0), COALESCE(p_cash_counted, 0) - v_cash,
            v_dig, COALESCE(v_count, 0), NULLIF(trim(p_notes), ''), p_user_id, 'ALL',
            -- the slip shows only what was settled now
            jsonb_set(jsonb_set(jsonb_set(v_bd, '{deliveries}', v_rows), '{other_collections}', v_other), '{totals}',
                      jsonb_build_object(
                          'orders', jsonb_array_length(v_rows),
                          'bottles', (SELECT COALESCE(sum((d->>'bottles')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'empties', (SELECT COALESCE(sum((d->>'empties')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'bills', (SELECT COALESCE(sum((d->>'bill')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'paid_at_counter', (SELECT COALESCE(sum((d->>'counter_open')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'on_khata', (SELECT COALESCE(sum((d->>'khata_open')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'rider_cash', (SELECT COALESCE(sum((d->>'rider_cash')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'rider_digital', (SELECT COALESCE(sum((d->>'rider_digital')::NUMERIC), 0) FROM jsonb_array_elements(v_rows) d),
                          'cash_to_hand_in', v_cash, 'digital_to_check', v_dig)))
    RETURNING settlement_id INTO v_id;

    UPDATE core.payment SET settlement_id = v_id WHERE payment_id = ANY (COALESCE(v_pays, '{}'));
    UPDATE core.delivery_order
       SET counter_settlement_id = COALESCE(counter_settlement_id, v_id),
           khata_settlement_id = COALESCE(khata_settlement_id, v_id)
     WHERE order_id IN (SELECT (d->>'order_id')::BIGINT FROM jsonb_array_elements(v_rows) d);
    PERFORM core.close_settled_orders(p_branch_id, p_rider_user_id, v_id);

    RETURN jsonb_build_object('settlement_id', v_id, 'settlement_no', v_no, 'customers', jsonb_array_length(v_rows),
                              'cash_expected', v_cash, 'cash_counted', COALESCE(p_cash_counted, 0),
                              'difference', COALESCE(p_cash_counted, 0) - v_cash, 'digital_total', v_dig);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 31 applied.'
