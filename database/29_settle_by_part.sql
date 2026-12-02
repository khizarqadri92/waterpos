-- @check: SELECT to_regprocedure('api.settle_rider_part(integer,integer,integer,text,numeric,bigint[],text)') IS NOT NULL
-- =====================================================================
-- 29_settle_by_part.sql   (migration - applied by update.bat)
--   A rider can be settled part by part:
--     CASH    - count the cash he collected
--     DIGITAL - confirm JazzCash / Easypaisa / card / bank payments arrived
--     COUNTER - confirm orders that were paid at the counter
--     KHATA   - confirm orders that went on khata
--   An order is fully settled once all its parts are. "Settle everything"
--   still does all parts at once.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.delivery_order ADD COLUMN counter_settlement_id BIGINT REFERENCES core.rider_settlement;
ALTER TABLE core.delivery_order ADD COLUMN khata_settlement_id BIGINT REFERENCES core.rider_settlement;
ALTER TABLE core.rider_settlement ADD COLUMN part TEXT NOT NULL DEFAULT 'ALL'
    CHECK (part IN ('ALL', 'CASH', 'DIGITAL', 'COUNTER', 'KHATA'));
UPDATE core.delivery_order SET counter_settlement_id = settlement_id, khata_settlement_id = settlement_id
 WHERE settlement_id IS NOT NULL;

CREATE OR REPLACE FUNCTION core.rider_breakdown(p_branch_id INT, p_rider_user_id INT) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    WITH dels AS (
        SELECT o.order_id, o.order_no, o.delivered_at, o.payment_plan, o.paid_in_advance AS paid_at_counter,
               o.counter_settlement_id, o.khata_settlement_id,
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
                 WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED' AND y.method <> 'CASH') AS digital_methods,
               EXISTS (SELECT 1 FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                          AND y.method = 'CASH' AND y.settlement_id IS NOT NULL) AS cash_settled,
               EXISTS (SELECT 1 FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'
                          AND y.method <> 'CASH' AND y.settlement_id IS NOT NULL) AS digital_settled
          FROM core.delivery_order o
          JOIN core.customer c ON c.customer_id = o.customer_id
          JOIN core.sale s ON s.sale_id = o.sale_id
         WHERE o.rider_user_id = p_rider_user_id AND o.branch_id = p_branch_id
           AND o.status = 'DELIVERED' AND o.settlement_id IS NULL
    ),
    d AS (
        SELECT *, GREATEST(bill - paid_at_counter - rider_cash - rider_digital, 0) AS on_khata,
               counter_settlement_id IS NOT NULL AS counter_done, khata_settlement_id IS NOT NULL AS khata_done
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
        'other_collections', COALESCE((SELECT jsonb_agg(to_jsonb(pays) - 'payment_id' ORDER BY received_at) FROM pays WHERE other), '[]'),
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

-- Orders whose every part is settled are closed with this settlement
CREATE FUNCTION core.close_settled_orders(p_branch_id INT, p_rider_user_id INT, p_settlement_id BIGINT) RETURNS VOID
LANGUAGE sql SET search_path = core, pg_temp AS $$
    UPDATE core.delivery_order o SET settlement_id = p_settlement_id
      FROM core.sale s
     WHERE s.sale_id = o.sale_id AND o.rider_user_id = p_rider_user_id AND o.branch_id = p_branch_id
       AND o.status = 'DELIVERED' AND o.settlement_id IS NULL
       AND NOT EXISTS (SELECT 1 FROM core.payment y WHERE y.sale_id = o.sale_id AND y.status = 'COMPLETED' AND y.settlement_id IS NULL)
       AND (o.paid_in_advance = 0 OR o.counter_settlement_id IS NOT NULL)
       AND (o.khata_settlement_id IS NOT NULL
            OR s.grand_total - o.paid_in_advance
               - COALESCE((SELECT sum(amount) FROM core.payment y WHERE y.sale_id = o.sale_id AND y.status = 'COMPLETED'), 0) <= 0);
$$;

-- Settle one part. p_ids: payment ids (DIGITAL) or order ids (COUNTER, KHATA); NULL = all open ones.
CREATE FUNCTION api.settle_rider_part(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_part TEXT,
    p_cash_counted NUMERIC DEFAULT NULL, p_ids BIGINT[] DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_bd      JSONB;
    v_items   JSONB;
    v_ids     BIGINT[];
    v_amount  NUMERIC(12,2);
    v_id      BIGINT;
    v_no      TEXT;
    v_counted NUMERIC(12,2) := 0;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['riders.settle']);
    PERFORM core.rider_location(p_rider_user_id, p_branch_id);
    IF p_part NOT IN ('CASH', 'DIGITAL', 'COUNTER', 'KHATA') THEN RAISE EXCEPTION 'Unknown part' USING ERRCODE = 'WP422'; END IF;

    PERFORM 1 FROM core.payment WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
                                  AND settlement_id IS NULL AND status = 'COMPLETED' FOR UPDATE;
    PERFORM 1 FROM core.delivery_order WHERE rider_user_id = p_rider_user_id AND branch_id = p_branch_id
                                         AND status = 'DELIVERED' AND settlement_id IS NULL FOR UPDATE;
    v_bd := core.rider_breakdown(p_branch_id, p_rider_user_id);
    v_items := v_bd -> (lower(p_part) || '_items');
    IF p_part <> 'CASH' AND p_ids IS NOT NULL THEN
        v_items := COALESCE((SELECT jsonb_agg(i) FROM jsonb_array_elements(v_items) i
                              WHERE COALESCE((i->>'payment_id')::BIGINT, (i->>'order_id')::BIGINT) = ANY (p_ids)), '[]');
    END IF;
    IF jsonb_array_length(v_items) = 0 AND NOT (p_part = 'CASH' AND COALESCE(p_cash_counted, 0) > 0) THEN
        RAISE EXCEPTION 'Nothing to settle here' USING ERRCODE = 'WP409';
    END IF;
    SELECT COALESCE(sum((i->>'amount')::NUMERIC), 0) INTO v_amount FROM jsonb_array_elements(v_items) i;
    IF p_part = 'CASH' THEN
        IF p_cash_counted IS NULL OR p_cash_counted < 0 THEN RAISE EXCEPTION 'Enter the cash counted' USING ERRCODE = 'WP422'; END IF;
        v_counted := p_cash_counted;
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'STL');
    INSERT INTO core.rider_settlement (settlement_no, branch_id, rider_user_id, cash_expected, cash_counted, difference,
                                       digital_total, payments_count, notes, created_by, part, breakdown)
    VALUES (v_no, p_branch_id, p_rider_user_id,
            CASE WHEN p_part = 'CASH' THEN v_amount ELSE 0 END, v_counted,
            CASE WHEN p_part = 'CASH' THEN v_counted - v_amount ELSE 0 END,
            CASE WHEN p_part = 'DIGITAL' THEN v_amount ELSE 0 END,
            CASE WHEN p_part IN ('CASH', 'DIGITAL') THEN jsonb_array_length(v_items) ELSE 0 END,
            concat_ws(' · ', CASE p_part WHEN 'DIGITAL' THEN 'Digital payments confirmed'
                                         WHEN 'COUNTER' THEN 'Paid at counter confirmed'
                                         WHEN 'KHATA' THEN 'Khata confirmed' END, NULLIF(trim(p_notes), '')),
            p_user_id, p_part,
            jsonb_build_object('part', p_part, 'items', v_items, 'amount', v_amount))
    RETURNING settlement_id INTO v_id;

    SELECT array_agg(COALESCE((i->>'payment_id')::BIGINT, (i->>'order_id')::BIGINT)) INTO v_ids FROM jsonb_array_elements(v_items) i;
    IF p_part IN ('CASH', 'DIGITAL') THEN
        UPDATE core.payment SET settlement_id = v_id WHERE payment_id = ANY (COALESCE(v_ids, '{}'));
    ELSIF p_part = 'COUNTER' THEN
        UPDATE core.delivery_order SET counter_settlement_id = v_id WHERE order_id = ANY (v_ids);
    ELSE
        UPDATE core.delivery_order SET khata_settlement_id = v_id WHERE order_id = ANY (v_ids);
    END IF;
    PERFORM core.close_settled_orders(p_branch_id, p_rider_user_id, v_id);

    RETURN jsonb_build_object('settlement_id', v_id, 'settlement_no', v_no, 'part', p_part, 'amount', v_amount,
                              'cash_counted', v_counted, 'difference', CASE WHEN p_part = 'CASH' THEN v_counted - v_amount ELSE 0 END,
                              'items', jsonb_array_length(v_items));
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

    IF v_count = 0 AND p_cash_counted = 0 AND jsonb_array_length(v_bd->'deliveries') = 0 AND jsonb_array_length(v_bd->'digital_items') = 0 THEN
        RAISE EXCEPTION 'Nothing to settle for this rider' USING ERRCODE = 'WP409';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'STL');
    INSERT INTO core.rider_settlement (settlement_no, branch_id, rider_user_id, cash_expected, cash_counted,
                                       difference, digital_total, payments_count, notes, created_by)
    VALUES (v_no, p_branch_id, p_rider_user_id, v_cash, p_cash_counted, p_cash_counted - v_cash,
            v_digital, v_count, p_notes, p_user_id)
    RETURNING settlement_id INTO v_id;

    UPDATE core.rider_settlement SET breakdown = v_bd WHERE settlement_id = v_id;
    UPDATE core.delivery_order
       SET settlement_id = v_id,
           counter_settlement_id = COALESCE(counter_settlement_id, v_id),
           khata_settlement_id = COALESCE(khata_settlement_id, v_id)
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

REVOKE ALL ON FUNCTION core.close_settled_orders(INT, INT, BIGINT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 29 applied.'
