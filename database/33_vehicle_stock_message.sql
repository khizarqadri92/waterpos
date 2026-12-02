-- @check: SELECT position('Not on the vehicle' in pg_get_functiondef('api.complete_delivery(integer,bigint,uuid,jsonb,jsonb,text)'::regprocedure)) > 0
-- =====================================================================
-- 33_vehicle_stock_message.sql   (migration - applied by update.bat)
--   A delivery that needs something the vehicle does not carry now says
--   so in plain words ("Not on the vehicle: ... Ask the shop to load it").
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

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

    BEGIN
        v_sale := api.create_sale(p_user_id, v.branch_id, p_idempotency_key, v_lines, v.customer_id,
                                  COALESCE(p_payments, '[]'), 0, 'DELIVERY', v_loc,
                                  COALESCE(p_notes, 'Delivery ' || v.order_no));
    EXCEPTION WHEN SQLSTATE 'WP409' THEN
        -- the vehicle does not carry what is being delivered: say so in plain words
        IF SQLERRM LIKE 'Insufficient stock:%' THEN
            RAISE EXCEPTION 'Not on the vehicle: %. Ask the shop to load it (Deliveries > Load), then press Delivered again.',
                  replace(replace(replace(substr(SQLERRM, 21), '(FILLED)', '(filled)'), '(EMPTY)', '(empty)'), '(GOOD)', '')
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

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 33 applied.'
