-- @check: SELECT to_regprocedure('api.rider_collect_bottles(integer,integer,bigint,integer,text,uuid,text)') IS NOT NULL
-- =====================================================================
-- 39_rider_collect_bottles.sql   (migration - applied by update.bat)
--   The rider collects the shop's bottles still at a customer (pending
--   empties), outside a delivery. The empties go onto his vehicle; the
--   deposit for them goes back to the customer's account (or stays held).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE OR REPLACE FUNCTION api.rider_history(p_user_id INT, p_branch_id INT, p_rider_user_id INT DEFAULT NULL,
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
                          'bottles_held', b.held, 'deposit_held', b.deposit, 'last_delivered', last.day) ORDER BY b.held DESC, c.full_name)
                      FROM (SELECT o.customer_id, max(o.delivered_at)::date AS day
                              FROM core.delivery_order o
                             WHERE o.rider_user_id = v_rider AND o.branch_id = p_branch_id AND o.status = 'DELIVERED'
                               AND o.delivered_at >= now() - interval '120 days'
                             GROUP BY o.customer_id) last
                      JOIN core.customer c ON c.customer_id = last.customer_id
                      JOIN LATERAL (SELECT COALESCE(sum(qty_held), 0) AS held, COALESCE(sum(deposit_held), 0) AS deposit FROM core.customer_bottle_balance
                                     WHERE customer_id = c.customer_id) b ON b.held > 0
                      LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default), '[]'))
    FROM (SELECT 1) one);
END$$;

-- p_refund: ACCOUNT (deposit credited to the customer's account) or NONE (deposit stays held)
CREATE FUNCTION api.rider_collect_bottles(p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_qty INT,
                                          p_refund TEXT DEFAULT 'ACCOUNT', p_idempotency_key UUID DEFAULT NULL,
                                          p_notes TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    u        core.app_user;
    v_loc    INT;
    v_left   INT := p_qty;
    v_take   INT;
    v_refund NUMERIC(12,2);
    v_total  NUMERIC(12,2) := 0;
    v_no     TEXT;
    v_id     BIGINT;
    b        core.customer_bottle_balance;
    v_held   INT;
BEGIN
    u := core.authorize(p_user_id, p_branch_id);
    IF u.role <> 'RIDER' AND NOT core.has_perm(p_user_id, 'bottles.return') THEN
        RAISE EXCEPTION 'Not allowed to collect bottles' USING ERRCODE = 'WP403';
    END IF;
    IF p_refund NOT IN ('ACCOUNT', 'NONE') THEN RAISE EXCEPTION 'Unknown refund choice' USING ERRCODE = 'WP422'; END IF;
    IF p_idempotency_key IS NOT NULL AND EXISTS (SELECT 1 FROM core.bottle_return WHERE idempotency_key = p_idempotency_key) THEN
        RETURN jsonb_build_object('replayed', TRUE);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.customer WHERE customer_id = p_customer_id AND branch_id = p_branch_id) THEN
        RAISE EXCEPTION 'Customer not found in this branch' USING ERRCODE = 'WP404';
    END IF;
    SELECT COALESCE(sum(qty_held), 0) INTO v_held FROM core.customer_bottle_balance WHERE customer_id = p_customer_id;
    IF p_qty IS NULL OR p_qty < 1 THEN RAISE EXCEPTION 'Enter how many bottles you collected' USING ERRCODE = 'WP422'; END IF;
    IF p_qty > v_held THEN RAISE EXCEPTION 'The customer has only % of our bottles', v_held USING ERRCODE = 'WP409'; END IF;

    -- onto the rider's vehicle (a manager collecting puts them straight into the shop)
    v_loc := CASE WHEN u.role = 'RIDER' THEN core.rider_location(p_user_id, p_branch_id) ELSE core.store_location(p_branch_id) END;

    FOR b IN SELECT * FROM core.customer_bottle_balance WHERE customer_id = p_customer_id AND qty_held > 0
             ORDER BY qty_held DESC FOR UPDATE LOOP
        EXIT WHEN v_left = 0;
        v_take := LEAST(v_left, b.qty_held);
        v_refund := CASE WHEN p_refund = 'ACCOUNT' THEN round(b.deposit_held * v_take / b.qty_held, 2) ELSE 0 END;
        v_no := core.next_doc_no(p_branch_id, 'RET');
        INSERT INTO core.bottle_return (return_no, branch_id, location_id, customer_id, container_product_id,
                    qty, damaged_qty, deposit_refunded, refund_method, idempotency_key, notes, created_by)
        VALUES (v_no, p_branch_id, v_loc, p_customer_id, b.container_product_id, v_take, 0, v_refund,
                (CASE WHEN v_refund > 0 THEN 'ACCOUNT' ELSE 'NONE' END)::core.refund_method,
                CASE WHEN v_left = p_qty THEN p_idempotency_key END,
                concat_ws(' · ', 'Collected by rider', NULLIF(trim(p_notes), '')), p_user_id)
        RETURNING return_id INTO v_id;
        PERFORM core.move_stock(p_branch_id, v_loc, b.container_product_id, 'EMPTY', v_take,
                                'EMPTY_RETURN', 'RETURN', v_id, v_no, p_user_id);
        INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id, movement_type,
                    qty_change, deposit_change, ref_type, ref_id, ref_no, created_by)
        VALUES (p_customer_id, p_branch_id, b.container_product_id, 'RETURN', -v_take, -v_refund, 'RETURN', v_id, v_no, p_user_id);
        IF v_refund > 0 THEN
            INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit, ref_type, ref_id, ref_no, created_by)
            VALUES (p_customer_id, p_branch_id, 'DEPOSIT_REFUND', v_refund, 'RETURN', v_id, v_no, p_user_id);
        END IF;
        v_total := v_total + v_refund;
        v_left := v_left - v_take;
    END LOOP;

    RETURN jsonb_build_object('collected', p_qty, 'deposit_to_account', v_total, 'bottles_still_held', v_held - p_qty);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 39 applied.'
