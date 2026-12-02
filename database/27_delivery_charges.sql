-- @check: SELECT to_regprocedure('api.set_delivery_charges(integer,numeric,numeric,integer,boolean)') IS NOT NULL
-- =====================================================================
-- 27_delivery_charges.sql   (migration - applied by update.bat)
--   Delivery charges, second version:
--   * a fixed charge per delivery and/or a charge per bottle of water,
--     optionally free from N bottles; both can differ per price list
--   * charges are added when the order is DELIVERED, from what was really
--     delivered (also for regular and Deliveries-screen orders), unless the
--     order says "no delivery charge"
--   * counter orders can be paid now, collected by the rider, or put on khata
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.company ADD COLUMN delivery_free_from INT CHECK (delivery_free_from IS NULL OR delivery_free_from > 0);
ALTER TABLE core.delivery_order ADD COLUMN payment_plan TEXT NOT NULL DEFAULT 'COLLECT'
    CHECK (payment_plan IN ('COLLECT', 'PAID', 'KHATA'));
ALTER TABLE core.delivery_order ADD COLUMN fee_waived BOOLEAN NOT NULL DEFAULT FALSE;

UPDATE core.product SET name = 'Delivery charge' WHERE sku = 'DELIVERY';
INSERT INTO core.product (product_id, sku, name, category_id, kind, base_price, unit, is_active)
OVERRIDING SYSTEM VALUE
SELECT 900001, 'DELIVERY_BOTTLE', 'Delivery charge per bottle',
       (SELECT category_id FROM core.product_category WHERE lower(name) = 'services'), 'SERVICE', 0, 'bottle', FALSE
 WHERE NOT EXISTS (SELECT 1 FROM core.product WHERE sku = 'DELIVERY_BOTTLE');

-- the old single setting becomes the new pair
UPDATE core.product d SET base_price = f.base_price, is_active = f.is_active
  FROM core.product f, core.company c
 WHERE d.sku = 'DELIVERY_BOTTLE' AND f.sku = 'DELIVERY' AND c.delivery_fee_mode = 'PER_BOTTLE';
UPDATE core.product SET is_active = FALSE
 WHERE sku = 'DELIVERY' AND (SELECT delivery_fee_mode FROM core.company) = 'PER_BOTTLE';

-- ---------------------------------------------------------------------
-- The charge lines for a delivery of p_lines to this customer
CREATE FUNCTION core.delivery_fee_lines(p_branch_id INT, p_customer_id BIGINT, p_lines JSONB) RETURNS JSONB
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
DECLARE
    v_bottles INT;
    v_free    INT := (SELECT delivery_free_from FROM core.company);
    v_out     JSONB := '[]';
    f         core.product;
BEGIN
    SELECT COALESCE(sum((l->>'qty')::INT), 0) INTO v_bottles
      FROM jsonb_array_elements(COALESCE(p_lines, '[]')) l
      JOIN core.product p ON p.product_id = (l->>'product_id')::INT
     WHERE p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE');
    IF v_free IS NOT NULL AND v_bottles >= v_free THEN RETURN '[]'; END IF;

    SELECT * INTO f FROM core.product WHERE sku = 'DELIVERY';
    IF f.is_active AND (SELECT unit_price FROM core.resolve_price(f.product_id, p_branch_id, p_customer_id)) > 0 THEN
        v_out := v_out || jsonb_build_array(jsonb_build_object('product_id', f.product_id, 'qty', 1));
    END IF;
    SELECT * INTO f FROM core.product WHERE sku = 'DELIVERY_BOTTLE';
    IF f.is_active AND v_bottles > 0 AND (SELECT unit_price FROM core.resolve_price(f.product_id, p_branch_id, p_customer_id)) > 0 THEN
        v_out := v_out || jsonb_build_array(jsonb_build_object('product_id', f.product_id, 'qty', v_bottles));
    END IF;
    RETURN v_out;
END$$;

DROP FUNCTION api.delivery_charge(INT, INT, BIGINT);
CREATE FUNCTION api.delivery_charge(p_user_id INT, p_branch_id INT, p_customer_id BIGINT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    a core.product := (SELECT p FROM core.product p WHERE sku = 'DELIVERY');
    b core.product := (SELECT p FROM core.product p WHERE sku = 'DELIVERY_BOTTLE');
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    RETURN jsonb_build_object(
        'fixed', jsonb_build_object('product_id', a.product_id, 'active', a.is_active, 'base_price', a.base_price,
                                    'price', (SELECT unit_price FROM core.resolve_price(a.product_id, p_branch_id, p_customer_id))),
        'per_bottle', jsonb_build_object('product_id', b.product_id, 'active', b.is_active, 'base_price', b.base_price,
                                    'price', (SELECT unit_price FROM core.resolve_price(b.product_id, p_branch_id, p_customer_id))),
        'free_from', (SELECT delivery_free_from FROM core.company),
        'active', a.is_active OR b.is_active);
END$$;

DROP FUNCTION api.set_delivery_charge(INT, NUMERIC, TEXT, BOOLEAN);
-- 0 switches a part off. p_free_from NULL = never free.
CREATE FUNCTION api.set_delivery_charges(p_user_id INT, p_fixed NUMERIC, p_per_bottle NUMERIC, p_free_from INT, p_active BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF COALESCE(p_fixed, 0) < 0 OR COALESCE(p_per_bottle, 0) < 0 THEN
        RAISE EXCEPTION 'Charges cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF p_active AND COALESCE(p_fixed, 0) = 0 AND COALESCE(p_per_bottle, 0) = 0 THEN
        RAISE EXCEPTION 'Enter a charge per delivery or per bottle' USING ERRCODE = 'WP422';
    END IF;
    IF p_free_from IS NOT NULL AND p_free_from < 1 THEN RAISE EXCEPTION 'Free delivery needs at least 1 bottle' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.product SET base_price = COALESCE(p_fixed, 0), is_active = p_active AND COALESCE(p_fixed, 0) > 0 WHERE sku = 'DELIVERY';
    UPDATE core.product SET base_price = COALESCE(p_per_bottle, 0), is_active = p_active AND COALESCE(p_per_bottle, 0) > 0 WHERE sku = 'DELIVERY_BOTTLE';
    UPDATE core.company SET delivery_free_from = p_free_from, updated_by = p_user_id;
    RETURN api.delivery_charge(p_user_id, (SELECT min(branch_id) FROM core.branch WHERE is_active), NULL);
END$$;

-- "No delivery charge" on one order (manager / cashier choice)
CREATE FUNCTION api.set_order_fee_waived(p_user_id INT, p_order_id BIGINT, p_waived BOOLEAN) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    SELECT * INTO v FROM core.delivery_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v.branch_id, ARRAY['sales.discount']);
    IF v.status NOT IN ('PENDING', 'ASSIGNED') THEN RAISE EXCEPTION 'Order % is already closed', v.order_no USING ERRCODE = 'WP409'; END IF;
    UPDATE core.delivery_order SET fee_waived = p_waived WHERE order_id = p_order_id;
END$$;

-- ---------------------------------------------------------------------
-- Counter order: p_plan = COLLECT (rider collects), PAID (paid now, p_payment), KHATA (on the customer's khata)
DROP FUNCTION api.place_delivery_order(INT, INT, BIGINT, JSONB, DATE, TEXT, TEXT, JSONB, UUID);
CREATE FUNCTION api.place_delivery_order(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_lines JSONB,
    p_requested_date DATE DEFAULT current_date, p_time_slot TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL,
    p_plan TEXT DEFAULT 'COLLECT', p_payment JSONB DEFAULT NULL, p_waive_fee BOOLEAN DEFAULT FALSE,
    p_idempotency_key UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_order JSONB;
    v_pay   JSONB;
    v_cust  core.customer;
    v_amt   NUMERIC(12,2) := COALESCE((p_payment->>'amount')::NUMERIC, 0);
    v_lines JSONB;
BEGIN
    IF p_idempotency_key IS NOT NULL THEN
        SELECT jsonb_build_object('order_id', order_id, 'order_no', order_no, 'replayed', TRUE,
                                  'paid_in_advance', paid_in_advance, 'payment_plan', payment_plan)
          INTO v_order FROM core.delivery_order WHERE idempotency_key = p_idempotency_key;
        IF v_order IS NOT NULL THEN RETURN v_order; END IF;
    END IF;
    IF p_plan NOT IN ('COLLECT', 'PAID', 'KHATA') THEN RAISE EXCEPTION 'Choose how it is paid' USING ERRCODE = 'WP422'; END IF;
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
    IF p_plan = 'KHATA' THEN
        PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['sales.credit']);
        IF v_cust.billing_mode = 'PAY_NOW' THEN
            RAISE EXCEPTION '% has no khata. Choose Paid now or Pay on delivery.', v_cust.full_name USING ERRCODE = 'WP402';
        END IF;
    END IF;
    IF p_plan = 'PAID' AND v_amt <= 0 THEN RAISE EXCEPTION 'Enter the amount paid now' USING ERRCODE = 'WP422'; END IF;
    IF p_waive_fee THEN PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['sales.discount']); END IF;

    -- delivery charges are added on delivery, not stored as order lines
    v_lines := COALESCE((SELECT jsonb_agg(l) FROM jsonb_array_elements(p_lines) l
                          WHERE (l->>'product_id')::INT NOT IN (SELECT product_id FROM core.product WHERE sku IN ('DELIVERY', 'DELIVERY_BOTTLE'))), '[]');
    v_order := api.create_delivery_order(p_user_id, p_branch_id, p_customer_id, v_lines, p_requested_date,
                                         p_time_slot, NULL, p_notes);
    UPDATE core.delivery_order SET idempotency_key = p_idempotency_key, payment_plan = p_plan, fee_waived = p_waive_fee
     WHERE order_id = (v_order->>'order_id')::BIGINT;

    IF p_plan = 'PAID' THEN
        v_pay := api.receive_payment(p_user_id, p_branch_id, p_customer_id, v_amt,
                                     (p_payment->>'method')::core.payment_method,
                                     COALESCE(p_idempotency_key, gen_random_uuid()), NULLIF(p_payment->>'reference', ''),
                                     'Paid at the counter for ' || (v_order->>'order_no'));
        UPDATE core.delivery_order
           SET paid_in_advance = v_amt,
               notes = concat_ws(' · ', NULLIF(notes, ''), 'Paid at counter ' || v_amt || ' (' || (v_pay->>'receipt_no') || ')')
         WHERE order_id = (v_order->>'order_id')::BIGINT;
    END IF;
    RETURN v_order || jsonb_build_object('paid_in_advance', CASE WHEN p_plan = 'PAID' THEN v_amt ELSE 0 END,
                                         'payment_plan', p_plan, 'receipt_no', v_pay->>'receipt_no');
END$$;

CREATE OR REPLACE VIEW api.v_delivery_orders AS
SELECT o.order_id, o.order_no, o.branch_id, o.requested_date, o.time_slot, o.status,
       o.customer_id, c.code AS customer_code, c.full_name AS customer_name, c.phone, c.alt_phone,
       a.address_line, a.area, a.landmark, a.latitude, a.longitude,
       o.rider_user_id, ru.full_name AS rider_name, o.assigned_at, o.delivered_at,
       o.failure_reason, o.notes, o.schedule_id,
       o.sale_id, s.invoice_no, s.grand_total, s.paid_amount,
       acc.balance AS customer_balance,
       (SELECT COALESCE(sum(qty_held), 0) FROM core.customer_bottle_balance WHERE customer_id = o.customer_id) AS bottles_held,
       (SELECT jsonb_agg(jsonb_build_object('product_id', l.product_id, 'product', p.name, 'kind', p.kind,
                                            'qty', l.qty, 'expected_empties', l.expected_empties) ORDER BY l.line_no)
          FROM core.delivery_order_line l JOIN core.product p USING (product_id)
         WHERE l.order_id = o.order_id) AS lines,
       o.created_at,
       o.paid_in_advance,
       o.payment_plan, o.fee_waived
  FROM core.delivery_order o
  JOIN core.customer c ON c.customer_id = o.customer_id
  JOIN core.customer_account acc ON acc.customer_id = o.customer_id
  LEFT JOIN core.customer_address a ON a.address_id = o.address_id
  LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
  LEFT JOIN core.sale s ON s.sale_id = o.sale_id;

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
    UPDATE core.delivery_order
       SET status = 'DELIVERED', delivered_at = now(), sale_id = (v_sale->>'sale_id')::BIGINT
     WHERE order_id = p_order_id;

    RETURN v_sale || jsonb_build_object('order_id', p_order_id, 'order_no', v.order_no);
END$$;

REVOKE ALL ON FUNCTION core.delivery_fee_lines(INT, BIGINT, JSONB) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 27 applied.'
