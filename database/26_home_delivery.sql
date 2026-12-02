-- @check: SELECT to_regprocedure('api.place_delivery_order(integer,integer,bigint,jsonb,date,text,text,jsonb,uuid)') IS NOT NULL
-- =====================================================================
-- 26_home_delivery.sql   (migration - applied by update.bat)
--   Self pick-up or home delivery at the counter.
--   * New product type SERVICE (no stock). A "Home delivery charge" service
--     product is created; its price can differ per price list (e.g. free for
--     offices). Charged per order or per bottle (company setting).
--   * api.place_delivery_order: a counter order for home delivery, optionally
--     paid in advance at the counter (shown to the rider as already paid).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;

ALTER TYPE core.product_kind ADD VALUE IF NOT EXISTS 'SERVICE';

BEGIN;

ALTER TABLE core.company ADD COLUMN delivery_fee_mode TEXT NOT NULL DEFAULT 'PER_ORDER'
    CHECK (delivery_fee_mode IN ('PER_ORDER', 'PER_BOTTLE'));
ALTER TABLE core.delivery_order ADD COLUMN paid_in_advance NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (paid_in_advance >= 0);
ALTER TABLE core.delivery_order ADD COLUMN idempotency_key UUID UNIQUE;

INSERT INTO core.product_category (name, sort_order)
SELECT 'Services', 20 WHERE NOT EXISTS (SELECT 1 FROM core.product_category WHERE lower(name) = 'services');

-- fixed, high id so it never takes the place of a product added later
INSERT INTO core.product (product_id, sku, name, category_id, kind, base_price, unit, is_active)
OVERRIDING SYSTEM VALUE
SELECT 900000, 'DELIVERY', 'Home delivery charge', (SELECT category_id FROM core.product_category WHERE lower(name) = 'services'),
       'SERVICE', 50, 'order', FALSE
 WHERE NOT EXISTS (SELECT 1 FROM core.product WHERE sku = 'DELIVERY');

-- ---------------------------------------------------------------------
CREATE FUNCTION core.delivery_product() RETURNS core.product
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT * FROM core.product WHERE sku = 'DELIVERY';
$$;

-- What the counter needs: is a charge on, how it is counted, and the price for this customer
CREATE FUNCTION api.delivery_charge(p_user_id INT, p_branch_id INT, p_customer_id BIGINT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE p core.product := core.delivery_product();
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    RETURN jsonb_build_object(
        'product_id', p.product_id, 'name', p.name, 'active', COALESCE(p.is_active, FALSE),
        'mode', (SELECT delivery_fee_mode FROM core.company), 'base_price', p.base_price,
        'unit_price', (SELECT unit_price FROM core.resolve_price(p.product_id, p_branch_id, p_customer_id)));
END$$;

CREATE FUNCTION api.set_delivery_charge(p_user_id INT, p_price NUMERIC, p_mode TEXT, p_active BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Enter the delivery charge' USING ERRCODE = 'WP422'; END IF;
    IF p_mode NOT IN ('PER_ORDER', 'PER_BOTTLE') THEN RAISE EXCEPTION 'Unknown charge type' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.product SET base_price = p_price, is_active = p_active,
                            unit = CASE WHEN p_mode = 'PER_BOTTLE' THEN 'bottle' ELSE 'order' END
     WHERE sku = 'DELIVERY';
    UPDATE core.company SET delivery_fee_mode = p_mode, updated_by = p_user_id;
    RETURN api.delivery_charge(p_user_id, (SELECT min(branch_id) FROM core.branch), NULL);
END$$;

-- Counter: order for home delivery. p_payment = {"method": "CASH", "amount": 500, "reference": "..."}
-- when the customer pays now; the rider then collects only what is left.
CREATE FUNCTION api.place_delivery_order(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_lines JSONB,
    p_requested_date DATE DEFAULT current_date, p_time_slot TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL,
    p_payment JSONB DEFAULT NULL, p_idempotency_key UUID DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_order JSONB;
    v_pay   JSONB;
    v_amt   NUMERIC(12,2) := COALESCE((p_payment->>'amount')::NUMERIC, 0);
BEGIN
    -- the same key sent again (double click, retry) returns the first order
    IF p_idempotency_key IS NOT NULL THEN
        SELECT jsonb_build_object('order_id', order_id, 'order_no', order_no, 'replayed', TRUE,
                                  'paid_in_advance', paid_in_advance)
          INTO v_order FROM core.delivery_order WHERE idempotency_key = p_idempotency_key;
        IF v_order IS NOT NULL THEN RETURN v_order; END IF;
    END IF;

    v_order := api.create_delivery_order(p_user_id, p_branch_id, p_customer_id, p_lines, p_requested_date,
                                         p_time_slot, NULL, p_notes);
    UPDATE core.delivery_order SET idempotency_key = p_idempotency_key WHERE order_id = (v_order->>'order_id')::BIGINT;
    IF v_amt > 0 THEN
        v_pay := api.receive_payment(p_user_id, p_branch_id, p_customer_id, v_amt,
                                     (p_payment->>'method')::core.payment_method,
                                     COALESCE(p_idempotency_key, gen_random_uuid()), NULLIF(p_payment->>'reference', ''),
                                     'Paid at the counter for ' || (v_order->>'order_no'));
        UPDATE core.delivery_order
           SET paid_in_advance = v_amt,
               notes = concat_ws(' · ', NULLIF(notes, ''), 'Paid at counter ' || v_amt || ' (' || (v_pay->>'receipt_no') || ')')
         WHERE order_id = (v_order->>'order_id')::BIGINT;
    ELSIF v_amt < 0 THEN
        RAISE EXCEPTION 'Amount cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    RETURN v_order || jsonb_build_object('paid_in_advance', v_amt, 'receipt_no', v_pay->>'receipt_no');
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
       o.paid_in_advance
  FROM core.delivery_order o
  JOIN core.customer c ON c.customer_id = o.customer_id
  JOIN core.customer_account acc ON acc.customer_id = o.customer_id
  LEFT JOIN core.customer_address a ON a.address_id = o.address_id
  LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
  LEFT JOIN core.sale s ON s.sale_id = o.sale_id;

-- ---------------------------------------------------------------------
-- Sales: SERVICE lines move no stock
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION api.create_sale(
    p_user_id         INT,
    p_branch_id       INT,
    p_idempotency_key UUID,
    p_lines           JSONB,
    p_customer_id     BIGINT DEFAULT NULL,
    p_payments        JSONB DEFAULT '[]',
    p_discount        NUMERIC DEFAULT 0,
    p_channel         core.sale_channel DEFAULT 'COUNTER',
    p_location_id     INT DEFAULT NULL,
    p_notes           TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user       core.app_user;
    v_sale_id    BIGINT;
    v_inv        TEXT;
    v_cust       core.customer;
    v_balance    NUMERIC(12,2);
    v_loc        INT;
    v_line       JSONB;
    v_calc       JSONB := '[]';
    v_prod       core.product;
    v_qty        INT;
    v_empties    INT;
    v_issued     INT;
    v_mode       core.bottle_issue_mode;
    v_price      NUMERIC(12,2);
    v_dummy      NUMERIC(12,2);
    v_disc       NUMERIC(12,2);
    v_c_price    NUMERIC(12,2);
    v_c_dep      NUMERIC(12,2);
    v_dep_per    NUMERIC(12,2);
    v_bottle_prc NUMERIC(12,2);
    v_subtotal   NUMERIC(12,2) := 0;
    v_disc_total NUMERIC(12,2) := COALESCE(p_discount, 0);
    v_dep_total  NUMERIC(12,2) := 0;
    v_grand      NUMERIC(12,2);
    v_paid       NUMERIC(12,2) := 0;
    v_pay        JSONB;
    v_new_bal    NUMERIC(12,2);
    r            RECORD;
BEGIN
    v_user := core.authorize_perm(p_user_id, p_branch_id, ARRAY['sales.create']);

    -- ---------- idempotent replay ----------
    SELECT sale_id INTO v_sale_id FROM core.sale WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN core.sale_receipt(v_sale_id) || '{"replayed": true}';
    END IF;

    -- ---------- header validation ----------
    IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
        RAISE EXCEPTION 'Sale must have at least one line' USING ERRCODE = 'WP422';
    END IF;
    IF jsonb_typeof(COALESCE(p_payments, '[]')) <> 'array' THEN
        RAISE EXCEPTION 'payments must be an array' USING ERRCODE = 'WP422';
    END IF;
    IF v_disc_total < 0 THEN
        RAISE EXCEPTION 'Discount cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF v_disc_total > 0 AND NOT core.has_perm(p_user_id, 'sales.discount') THEN
        RAISE EXCEPTION 'You do not have permission to give discounts' USING ERRCODE = 'WP403';
    END IF;

    IF p_location_id IS NULL THEN
        v_loc := core.store_location(p_branch_id);
    ELSE
        SELECT location_id INTO v_loc FROM core.stock_location
         WHERE location_id = p_location_id AND branch_id = p_branch_id AND is_active;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Location % does not belong to this branch', p_location_id USING ERRCODE = 'WP422';
        END IF;
    END IF;

    IF p_customer_id IS NOT NULL THEN
        SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
        IF NOT FOUND OR NOT v_cust.is_active THEN
            RAISE EXCEPTION 'Customer not found or inactive' USING ERRCODE = 'WP404';
        END IF;
        -- lock the account row: serialises concurrent credit checks for this customer
        SELECT balance INTO v_balance FROM core.customer_account
         WHERE customer_id = p_customer_id FOR UPDATE;
    END IF;

    -- ---------- pass 1: price & validate every line ----------
    FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
        SELECT * INTO v_prod FROM core.product
         WHERE product_id = (v_line->>'product_id')::INT AND is_active;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product % not found or inactive', v_line->>'product_id' USING ERRCODE = 'WP404';
        END IF;
        IF v_prod.kind = 'MATERIAL' THEN
            RAISE EXCEPTION '% is a material and cannot be sold', v_prod.name USING ERRCODE = 'WP422';
        END IF;

        v_qty     := COALESCE((v_line->>'qty')::INT, 0);
        v_empties := COALESCE((v_line->>'empties_returned')::INT, 0);
        v_disc    := COALESCE((v_line->>'discount')::NUMERIC, 0);
        IF v_qty <= 0 OR v_empties < 0 OR v_disc < 0 THEN
            RAISE EXCEPTION 'Invalid qty / empties / discount for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;

        SELECT unit_price INTO v_price FROM core.resolve_price(v_prod.product_id, p_branch_id, p_customer_id);
        IF v_line ? 'unit_price' AND (v_line->>'unit_price')::NUMERIC <> v_price THEN
            IF NOT core.has_perm(p_user_id, 'sales.price_override') THEN
                RAISE EXCEPTION 'You do not have permission to change prices' USING ERRCODE = 'WP403';
            END IF;
            v_price := (v_line->>'unit_price')::NUMERIC;
        END IF;
        IF v_disc > 0 AND NOT core.has_perm(p_user_id, 'sales.discount') THEN
            RAISE EXCEPTION 'You do not have permission to give discounts' USING ERRCODE = 'WP403';
        END IF;
        IF v_qty * v_price - v_disc < 0 THEN
            RAISE EXCEPTION 'Discount larger than line value for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;

        v_issued := 0; v_mode := NULL; v_dep_per := 0; v_bottle_prc := 0;

        IF v_prod.kind = 'WATER_RETURNABLE' THEN
            v_issued := GREATEST(v_qty - v_empties, 0);
            IF v_empties > v_qty AND p_customer_id IS NULL THEN
                RAISE EXCEPTION 'Select the customer to return extra bottles' USING ERRCODE = 'WP422';
            END IF;
            IF v_issued > 0 THEN
                v_mode := COALESCE((v_line->>'issue_mode')::core.bottle_issue_mode,
                                   CASE WHEN p_customer_id IS NULL THEN 'SOLD' ELSE 'DEPOSIT' END::core.bottle_issue_mode);
                IF v_mode IN ('DEPOSIT','LOAN') AND p_customer_id IS NULL THEN
                    RAISE EXCEPTION 'Bottles on % need a registered customer', v_mode USING ERRCODE = 'WP422';
                END IF;
                SELECT unit_price, deposit_amount INTO v_c_price, v_c_dep
                  FROM core.resolve_price(v_prod.container_product_id, p_branch_id, p_customer_id);
                IF v_mode = 'DEPOSIT' THEN v_dep_per := v_c_dep;    END IF;
                IF v_mode = 'SOLD'    THEN v_bottle_prc := v_c_price; END IF;
            END IF;
        ELSIF v_empties > 0 THEN
            RAISE EXCEPTION 'Empties can only be returned on returnable water lines' USING ERRCODE = 'WP422';
        END IF;

        v_subtotal   := v_subtotal + v_qty * v_price + v_issued * v_bottle_prc;
        v_disc_total := v_disc_total + v_disc;
        v_dep_total  := v_dep_total + v_issued * v_dep_per;

        v_calc := v_calc || jsonb_build_object(
            'product_id', v_prod.product_id, 'kind', v_prod.kind,
            'container_id', v_prod.container_product_id,
            'qty', v_qty, 'unit_price', v_price, 'discount', v_disc,
            'empties', v_empties, 'issued', v_issued, 'mode', v_mode,
            'dep_per', v_dep_per, 'bottle_price', v_bottle_prc);
    END LOOP;

    IF v_subtotal - v_disc_total < 0 THEN
        RAISE EXCEPTION 'Discount exceeds sale value' USING ERRCODE = 'WP422';
    END IF;
    v_grand := v_subtotal - v_disc_total + v_dep_total;

    -- ---------- payments & credit ----------
    FOR v_pay IN SELECT value FROM jsonb_array_elements(COALESCE(p_payments, '[]')) LOOP
        IF COALESCE((v_pay->>'amount')::NUMERIC, 0) <= 0 THEN
            RAISE EXCEPTION 'Payment amount must be positive' USING ERRCODE = 'WP422';
        END IF;
        PERFORM (v_pay->>'method')::core.payment_method;   -- validates the method
        v_paid := v_paid + (v_pay->>'amount')::NUMERIC;
    END LOOP;

    IF p_customer_id IS NULL THEN
        IF v_paid <> v_grand THEN
            RAISE EXCEPTION 'Walk-in sale must be paid in full: total %, received %', v_grand, v_paid
                  USING ERRCODE = 'WP422';
        END IF;
    ELSE
        v_new_bal := v_balance + v_grand - v_paid;
        -- something goes on khata when the customer ends up owing more than before
        IF v_new_bal > 0 AND v_new_bal > v_balance THEN
            IF NOT core.has_perm(p_user_id, 'sales.credit') THEN
                RAISE EXCEPTION 'You do not have permission to put sales on khata' USING ERRCODE = 'WP403';
            END IF;
            IF v_cust.billing_mode = 'PAY_NOW' THEN
                RAISE EXCEPTION 'This customer pays each time and has no khata. Take the full payment, or open a khata for them.'
                      USING ERRCODE = 'WP402';
            END IF;
            -- CREDIT: up to the credit limit. MONTHLY: no limit, paid when the monthly bill comes.
            IF v_cust.billing_mode = 'CREDIT' AND v_new_bal > v_cust.credit_limit THEN
                RAISE EXCEPTION 'Credit limit reached: limit Rs %, would owe Rs %. Take at least Rs % now.',
                      v_cust.credit_limit, v_new_bal, v_new_bal - GREATEST(v_cust.credit_limit, v_balance)
                      USING ERRCODE = 'WP402';
            END IF;
        END IF;
    END IF;

    -- ---------- header (concurrent duplicate key -> return the winner) ----------
    BEGIN
        v_inv := core.next_doc_no(p_branch_id, 'INV');
        INSERT INTO core.sale (invoice_no, branch_id, location_id, channel, customer_id, cashier_id,
                               subtotal, discount_total, deposit_total, grand_total,
                               paid_amount, balance_due, idempotency_key, notes)
        VALUES (v_inv, p_branch_id, v_loc, p_channel, p_customer_id, p_user_id,
                v_subtotal, v_disc_total, v_dep_total, v_grand,
                v_paid, v_grand - v_paid, p_idempotency_key, p_notes)
        RETURNING sale_id INTO v_sale_id;
    EXCEPTION WHEN unique_violation THEN
        SELECT sale_id INTO v_sale_id FROM core.sale WHERE idempotency_key = p_idempotency_key;
        IF FOUND THEN
            RETURN core.sale_receipt(v_sale_id) || '{"replayed": true}';
        END IF;
        RAISE;
    END;

    -- ---------- pass 2: lines, stock, bottles ----------
    FOR r IN SELECT value AS l, ordinality AS n FROM jsonb_array_elements(v_calc) WITH ORDINALITY LOOP
        INSERT INTO core.sale_line (sale_id, line_no, product_id, qty, unit_price, line_discount, line_amount,
                                    empties_returned, bottles_issued, issue_mode,
                                    deposit_per_bottle, deposit_amount, bottle_price, bottle_amount)
        VALUES (v_sale_id, r.n, (r.l->>'product_id')::INT, (r.l->>'qty')::INT,
                (r.l->>'unit_price')::NUMERIC, (r.l->>'discount')::NUMERIC,
                (r.l->>'qty')::INT * (r.l->>'unit_price')::NUMERIC - (r.l->>'discount')::NUMERIC,
                (r.l->>'empties')::INT, (r.l->>'issued')::INT, (r.l->>'mode')::core.bottle_issue_mode,
                (r.l->>'dep_per')::NUMERIC, (r.l->>'issued')::INT * (r.l->>'dep_per')::NUMERIC,
                (r.l->>'bottle_price')::NUMERIC, (r.l->>'issued')::INT * (r.l->>'bottle_price')::NUMERIC);

        CASE r.l->>'kind'
        WHEN 'WATER_RETURNABLE' THEN
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'FILLED',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'EMPTY',
                                    (r.l->>'empties')::INT, 'EMPTY_RETURN', 'SALE', v_sale_id, v_inv, p_user_id);

            IF p_customer_id IS NOT NULL AND (r.l->>'qty')::INT <> (r.l->>'empties')::INT THEN
                INSERT INTO core.customer_bottle_movement
                       (customer_id, branch_id, container_product_id, movement_type,
                        qty_change, deposit_change, owned_change, ref_type, ref_id, ref_no, created_by)
                VALUES (p_customer_id, p_branch_id, (r.l->>'container_id')::INT,
                        CASE WHEN (r.l->>'issued')::INT > 0 THEN 'ISSUE' ELSE 'RETURN' END::core.bottle_move_type,
                        CASE WHEN r.l->>'mode' = 'SOLD' THEN 0
                             ELSE (r.l->>'qty')::INT - (r.l->>'empties')::INT END,
                        (r.l->>'issued')::INT * (r.l->>'dep_per')::NUMERIC,
                        CASE WHEN r.l->>'mode' = 'SOLD' THEN (r.l->>'issued')::INT ELSE 0 END,
                        'SALE', v_sale_id, v_inv, p_user_id);
            END IF;
        WHEN 'WATER_NEW_BOTTLE' THEN
            -- a filled bottle leaves for good: the customer now owns it
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'FILLED',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
            IF p_customer_id IS NOT NULL THEN
                INSERT INTO core.customer_bottle_movement
                       (customer_id, branch_id, container_product_id, movement_type, owned_change,
                        ref_type, ref_id, ref_no, created_by)
                VALUES (p_customer_id, p_branch_id, (r.l->>'container_id')::INT, 'ISSUE',
                        (r.l->>'qty')::INT, 'SALE', v_sale_id, v_inv, p_user_id);
            END IF;
        WHEN 'SERVICE' THEN
            NULL;   -- e.g. home delivery charge: no stock
        WHEN 'CONTAINER' THEN
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'product_id')::INT, 'EMPTY',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
            IF p_customer_id IS NOT NULL THEN
                INSERT INTO core.customer_bottle_movement
                       (customer_id, branch_id, container_product_id, movement_type, owned_change,
                        ref_type, ref_id, ref_no, created_by)
                VALUES (p_customer_id, p_branch_id, (r.l->>'product_id')::INT, 'ISSUE',
                        (r.l->>'qty')::INT, 'SALE', v_sale_id, v_inv, p_user_id);
            END IF;
        ELSE
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'product_id')::INT, 'GOOD',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
        END CASE;
    END LOOP;

    -- ---------- payments + customer ledger ----------
    IF p_customer_id IS NOT NULL AND v_grand > 0 THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, debit,
                                          ref_type, ref_id, ref_no, created_by)
        VALUES (p_customer_id, p_branch_id, 'SALE', v_grand, 'SALE', v_sale_id, v_inv, p_user_id);
    END IF;

    FOR v_pay IN SELECT value FROM jsonb_array_elements(COALESCE(p_payments, '[]')) LOOP
        WITH ins AS (
            INSERT INTO core.payment (branch_id, customer_id, sale_id, amount, method, reference, received_by)
            VALUES (p_branch_id, p_customer_id, v_sale_id, (v_pay->>'amount')::NUMERIC,
                    (v_pay->>'method')::core.payment_method, v_pay->>'reference', p_user_id)
            RETURNING payment_id, amount, method
        )
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit,
                                          ref_type, ref_id, ref_no, note, created_by)
        SELECT p_customer_id, p_branch_id, 'PAYMENT', ins.amount,
               'PAYMENT', ins.payment_id, v_inv, ins.method::TEXT, p_user_id
          FROM ins
         WHERE p_customer_id IS NOT NULL;
    END LOOP;

    RETURN core.sale_receipt(v_sale_id);
END$$;

REVOKE ALL ON FUNCTION core.delivery_product() FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 26 applied.'
