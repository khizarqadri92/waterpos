-- @check: SELECT to_regprocedure('api.pickup_empties(integer,bigint,integer,text)') IS NOT NULL
-- =====================================================================
-- 34_collect_refill_deliver.sql   (migration - applied by update.bat)
--   "Collect empties first": the rider picks up the customer's empty bottles,
--   the shop refills them, and the order is then delivered.
--     1. order made with pickup_first
--     2. rider: api.pickup_empties  -> empties go onto his vehicle (stock),
--        the order goes back to the shop list as "Empties collected"
--     3. shop refills, gives the order to a rider again
--     4. delivery: the collected empties count as returned (not moved twice),
--        so the bottle balance and deposits stay right; payment as usual
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.delivery_order ADD COLUMN pickup_first BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE core.delivery_order ADD COLUMN empties_picked INT NOT NULL DEFAULT 0 CHECK (empties_picked >= 0);
ALTER TABLE core.delivery_order ADD COLUMN picked_at TIMESTAMPTZ;
ALTER TABLE core.delivery_order ADD COLUMN picked_by INT REFERENCES core.app_user;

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
       o.payment_plan, o.fee_waived,
       o.pickup_first, o.empties_picked, o.picked_at
  FROM core.delivery_order o
  JOIN core.customer c ON c.customer_id = o.customer_id
  JOIN core.customer_account acc ON acc.customer_id = o.customer_id
  LEFT JOIN core.customer_address a ON a.address_id = o.address_id
  LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
  LEFT JOIN core.sale s ON s.sale_id = o.sale_id;

-- Mark an order "collect empties first" (counter / Deliveries screen)
CREATE FUNCTION api.set_order_pickup_first(p_user_id INT, p_order_id BIGINT, p_on BOOLEAN) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    SELECT * INTO v FROM core.delivery_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v.branch_id, ARRAY['deliveries.manage']);
    IF v.status NOT IN ('PENDING', 'ASSIGNED') OR v.empties_picked > 0 THEN
        RAISE EXCEPTION 'Order % can no longer be changed', v.order_no USING ERRCODE = 'WP409';
    END IF;
    UPDATE core.delivery_order SET pickup_first = p_on WHERE order_id = p_order_id;
END$$;

-- The rider (or the shop) records the empties picked up from the customer
CREATE FUNCTION api.pickup_empties(p_user_id INT, p_order_id BIGINT, p_qty INT, p_notes TEXT DEFAULT NULL)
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
        v_loc := core.rider_location(v.rider_user_id, v.branch_id);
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
            -- empties already picked up before this delivery: in stock already, not moved again
            'collected', LEAST(GREATEST(COALESCE((v_line->>'empties_collected')::INT, 0), 0), v_empties),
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
            IF (r.l->>'empties')::INT - COALESCE((r.l->>'collected')::INT, 0) <> 0 THEN
                PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'EMPTY',
                                        (r.l->>'empties')::INT - COALESCE((r.l->>'collected')::INT, 0),
                                        'EMPTY_RETURN', 'SALE', v_sale_id, v_inv, p_user_id);
            END IF;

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
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 34 applied.'
