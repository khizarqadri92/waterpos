-- @check: SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'core' AND table_name = 'company' AND column_name = 'rider_stock')
-- =====================================================================
-- 44_rider_stock_mode.sql   (migration - applied by update.bat)
--   How rider deliveries move bottles:
--     VEHICLE  (as before) full bottles are loaded onto the vehicle; delivered
--              bottles leave the vehicle; empties ride back on the vehicle and
--              enter the shop when unloaded.
--     SHOP     (simple) no loading: a delivery takes full bottles straight from
--              the shop stock and the empties it brings back count as shop
--              stock at once. The counter shows the change immediately.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.company ADD COLUMN rider_stock TEXT NOT NULL DEFAULT 'VEHICLE' CHECK (rider_stock IN ('VEHICLE', 'SHOP'));

CREATE FUNCTION core.delivery_stock_location(p_rider_user_id INT, p_branch_id INT) RETURNS INT
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT CASE WHEN (SELECT rider_stock FROM core.company) = 'SHOP' OR p_rider_user_id IS NULL
                THEN core.store_location(p_branch_id)
                ELSE core.rider_location(p_rider_user_id, p_branch_id) END;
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

    v_loc := core.delivery_stock_location(v.rider_user_id, v.branch_id);

    -- empties picked up earlier (collect, refill, deliver): count them as returned, already in stock
    IF v.empties_picked > 0 THEN
        p_lines := (SELECT jsonb_agg(CASE WHEN p.kind = 'WATER_RETURNABLE' AND x.n = first_water.n
                                          THEN l || jsonb_build_object(
                                                 'empties_returned', GREATEST(COALESCE((l->>'empties_returned')::INT, 0), v.empties_picked),
                                                 'empties_collected', v.empties_picked)
                                          ELSE l END ORDER BY x.n)
                      FROM jsonb_array_elements(p_lines) WITH ORDINALITY x(l, n)
                      JOIN core.product p ON p.product_id = (x.l->>'product_id')::INT
                      CROSS JOIN LATERAL (SELECT min(y.n) AS n FROM jsonb_array_elements(p_lines) WITH ORDINALITY y(l2, n)
                                            JOIN core.product q ON q.product_id = (y.l2->>'product_id')::INT
                                           WHERE q.kind = 'WATER_RETURNABLE') first_water);
    END IF;

    -- delivery charges are worked out here from what was really delivered
    -- (any charge lines sent by the screen are replaced)
    v_lines := COALESCE((SELECT jsonb_agg(l) FROM jsonb_array_elements(p_lines) l
                          WHERE (l->>'product_id')::INT NOT IN (SELECT product_id FROM core.product WHERE sku IN ('DELIVERY', 'DELIVERY_BOTTLE'))), '[]');
    IF NOT v.fee_waived THEN
        v_lines := v_lines || core.delivery_fee_lines(v.branch_id, v.customer_id, v_lines);
    END IF;

    BEGIN
        v_sale := api.create_sale(p_user_id, v.branch_id, p_idempotency_key, v_lines, v.customer_id,
                                  COALESCE(p_payments, '[]'), 0, 'DELIVERY', v_loc,
                                  COALESCE(p_notes, 'Delivery ' || v.order_no));
    EXCEPTION WHEN SQLSTATE 'WP409' THEN
        -- the vehicle does not carry what is being delivered: say so in plain words
        IF SQLERRM LIKE 'Insufficient stock:%' THEN
            RAISE EXCEPTION '%', CASE WHEN (SELECT rider_stock FROM core.company) = 'SHOP'
                  THEN 'Not enough in shop stock: ' || replace(replace(replace(substr(SQLERRM, 21), '(FILLED)', '(filled)'), '(EMPTY)', '(empty)'), '(GOOD)', '')
                       || '. Refill or receive stock at the shop, then press Delivered again.'
                  ELSE 'Not on the vehicle: ' || replace(replace(replace(substr(SQLERRM, 21), '(FILLED)', '(filled)'), '(EMPTY)', '(empty)'), '(GOOD)', '')
                       || '. Ask the shop to load it (Deliveries > Load), then press Delivered again.' END
                  USING ERRCODE = 'WP409';
        END IF;
        RAISE;
    END;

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

CREATE OR REPLACE FUNCTION api.pickup_empties(p_user_id INT, p_order_id BIGINT, p_qty INT, p_notes TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v      core.delivery_order;
    u      core.app_user;
    v_cont INT;
    v_loc  INT;
BEGIN
    SELECT * INTO v FROM core.delivery_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'WP404'; END IF;
    u := core.authorize(p_user_id, v.branch_id);
    IF NOT (v.rider_user_id = p_user_id OR core.has_perm(p_user_id, 'deliveries.manage')) THEN
        RAISE EXCEPTION 'This order is not yours' USING ERRCODE = 'WP403';
    END IF;
    IF NOT v.pickup_first THEN RAISE EXCEPTION 'Order % is not a collect-first order', v.order_no USING ERRCODE = 'WP409'; END IF;
    IF v.empties_picked > 0 THEN RAISE EXCEPTION 'Empties for % were already collected', v.order_no USING ERRCODE = 'WP409'; END IF;
    IF v.status NOT IN ('PENDING', 'ASSIGNED') THEN RAISE EXCEPTION 'Order % is closed', v.order_no USING ERRCODE = 'WP409'; END IF;
    IF p_qty IS NULL OR p_qty < 1 THEN RAISE EXCEPTION 'Enter how many empty bottles were collected' USING ERRCODE = 'WP422'; END IF;

    SELECT p.container_product_id INTO v_cont
      FROM core.delivery_order_line l JOIN core.product p USING (product_id)
     WHERE l.order_id = p_order_id AND p.kind = 'WATER_RETURNABLE'
     ORDER BY l.line_no LIMIT 1;
    IF v_cont IS NULL THEN RAISE EXCEPTION 'This order has no refill to collect empties for' USING ERRCODE = 'WP422'; END IF;

    -- onto the rider's vehicle when a rider collects; otherwise straight into the shop
    IF v.rider_user_id IS NOT NULL THEN
        v_loc := core.delivery_stock_location(v.rider_user_id, v.branch_id);
    ELSE
        v_loc := core.store_location(v.branch_id);
    END IF;
    PERFORM core.move_stock(v.branch_id, v_loc, v_cont, 'EMPTY', p_qty, 'EMPTY_RETURN', 'PICKUP', v.order_id, v.order_no,
                            p_user_id, 'Empties collected for ' || v.order_no);

    -- back to the shop list: refill, then give it to a rider to deliver
    UPDATE core.delivery_order
       SET empties_picked = p_qty, picked_at = now(), picked_by = p_user_id,
           status = 'PENDING', rider_user_id = NULL,
           notes = concat_ws(' · ', NULLIF(notes, ''), NULLIF(trim(p_notes), ''))
     WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_no', v.order_no, 'empties_picked', p_qty);
END$$;

CREATE OR REPLACE FUNCTION api.rider_collect_bottles(p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_qty INT,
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
    v_loc := CASE WHEN u.role = 'RIDER' THEN core.delivery_stock_location(p_user_id, p_branch_id) ELSE core.store_location(p_branch_id) END;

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

CREATE FUNCTION api.set_rider_stock_mode(p_user_id INT, p_mode TEXT) RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF p_mode NOT IN ('VEHICLE', 'SHOP') THEN RAISE EXCEPTION 'Unknown choice' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.company SET rider_stock = p_mode, updated_by = p_user_id;
    RETURN p_mode;
END$$;



CREATE OR REPLACE FUNCTION api.company_public() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT jsonb_build_object('name', name, 'tagline', tagline, 'has_logo', logo IS NOT NULL,
                              'logo_version', COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0),
                              'theme', theme, 'receipt_print', receipt_print, 'bill_print', bill_print,
                              'rider_stock', rider_stock)
      FROM core.company;
$$;

REVOKE ALL ON FUNCTION core.delivery_stock_location(INT, INT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 44 applied.'
