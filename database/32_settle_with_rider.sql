-- @check: SELECT position('with_rider' in pg_get_functiondef('core.rider_breakdown(integer,integer)'::regprocedure)) > 0
-- =====================================================================
-- 32_settle_with_rider.sql   (migration - applied by update.bat)
--   * The settlement view also lists orders still with the rider (not
--     marked delivered yet), so they can be marked delivered there.
--   * An order marked delivered at the office for a rider keeps its money
--     with the rider (to hand in at settlement).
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
        'with_rider', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                           'order_id', o.order_id, 'order_no', o.order_no, 'customer', c.full_name, 'phone', c.phone,
                           'address', concat_ws(', ', ad.address_line, ad.area), 'requested_date', o.requested_date,
                           'payment_plan', o.payment_plan,
                           'items', (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                                       FROM core.delivery_order_line l JOIN core.product p USING (product_id)
                                      WHERE l.order_id = o.order_id AND p.kind <> 'SERVICE')) ORDER BY o.order_no)
                         FROM core.delivery_order o JOIN core.customer c USING (customer_id)
                         LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
                        WHERE o.rider_user_id = p_rider_user_id AND o.branch_id = p_branch_id AND o.status = 'ASSIGNED'), '[]'),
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

CREATE OR REPLACE FUNCTION api.complete_delivery(
    p_user_id INT, p_order_id BIGINT, p_idempotency_key UUID,
    p_lines JSONB, p_payments JSONB DEFAULT '[]', p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v       core.delivery_order;
    v_me    core.app_user;
    v_loc   INT;
    v_sale  JSONB;
    v_prior BIGINT;
    v_lines JSONB;
BEGIN
    -- replay of a completed request
    SELECT sale_id INTO v_prior FROM core.sale WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN core.sale_receipt(v_prior) || jsonb_build_object('replayed', true, 'order_id', p_order_id);
    END IF;

    v := core.lock_order(p_order_id);
    v_me := core.authorize(p_user_id, v.branch_id);
    IF v_me.role <> 'RIDER' AND NOT core.has_perm(p_user_id, 'deliveries.manage') THEN
        RAISE EXCEPTION 'You do not have permission to manage deliveries' USING ERRCODE = 'WP403';
    END IF;
    IF v_me.role = 'RIDER' AND v.rider_user_id IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'This order is not assigned to you' USING ERRCODE = 'WP403';
    END IF;
    IF v.status <> 'ASSIGNED' THEN
        RAISE EXCEPTION 'Order % is % - only assigned orders can be delivered', v.order_no, lower(v.status::TEXT)
              USING ERRCODE = 'WP409';
    END IF;

    v_loc := core.rider_location(v.rider_user_id, v.branch_id);

    -- delivery charges are worked out here from what was really delivered
    -- (any charge lines sent by the screen are replaced)
    v_lines := COALESCE((SELECT jsonb_agg(l) FROM jsonb_array_elements(p_lines) l
                          WHERE (l->>'product_id')::INT NOT IN (SELECT product_id FROM core.product WHERE sku IN ('DELIVERY', 'DELIVERY_BOTTLE'))), '[]');
    IF NOT v.fee_waived THEN
        v_lines := v_lines || core.delivery_fee_lines(v.branch_id, v.customer_id, v_lines);
    END IF;

    v_sale := api.create_sale(p_user_id, v.branch_id, p_idempotency_key, v_lines, v.customer_id,
                              COALESCE(p_payments, '[]'), 0, 'DELIVERY', v_loc,
                              COALESCE(p_notes, 'Delivery ' || v.order_no));

    UPDATE core.sale SET delivery_order_id = p_order_id WHERE sale_id = (v_sale->>'sale_id')::BIGINT;
    -- marked delivered at the office for the rider: the money is still the rider's to hand in
    IF v.rider_user_id IS NOT NULL AND v.rider_user_id <> p_user_id THEN
        UPDATE core.payment SET received_by = v.rider_user_id
         WHERE sale_id = (v_sale->>'sale_id')::BIGINT AND settlement_id IS NULL;
    END IF;
    UPDATE core.delivery_order
       SET status = 'DELIVERED', delivered_at = now(), sale_id = (v_sale->>'sale_id')::BIGINT
     WHERE order_id = p_order_id;

    RETURN v_sale || jsonb_build_object('order_id', p_order_id, 'order_no', v.order_no);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 32 applied.'
