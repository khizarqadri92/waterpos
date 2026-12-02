-- @check: SELECT to_regprocedure('api.complete_delivery(integer,bigint,uuid,jsonb,jsonb,text)') IS NOT NULL
-- =====================================================================
-- 12_delivery_riders.sql   (migration - applied by update.bat)
--   Delivery orders, regular (recurring) customers, rider vehicles,
--   delivery completion (creates a DELIVERY sale from the vehicle stock)
--   and end-of-day rider cash settlement.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- ---------------------------------------------------------------------
-- Schema changes
-- ---------------------------------------------------------------------
ALTER TABLE core.delivery_order ADD COLUMN schedule_id BIGINT REFERENCES core.recurring_order;
CREATE UNIQUE INDEX uq_delivery_schedule_date ON core.delivery_order (schedule_id, requested_date)
    WHERE schedule_id IS NOT NULL AND status <> 'CANCELLED';
CREATE INDEX ix_delivery_branch_date ON core.delivery_order (branch_id, requested_date);

CREATE TABLE core.rider_settlement (
    settlement_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    settlement_no   TEXT NOT NULL UNIQUE,
    branch_id       INT NOT NULL REFERENCES core.branch,
    rider_user_id   INT NOT NULL REFERENCES core.app_user,
    business_date   DATE NOT NULL DEFAULT current_date,
    cash_expected   NUMERIC(12,2) NOT NULL,
    cash_counted    NUMERIC(12,2) NOT NULL CHECK (cash_counted >= 0),
    difference      NUMERIC(12,2) NOT NULL,          -- counted - expected (negative = short)
    digital_total   NUMERIC(12,2) NOT NULL DEFAULT 0,
    payments_count  INT NOT NULL DEFAULT 0,
    notes           TEXT,
    created_by      INT NOT NULL REFERENCES core.app_user,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_settlement_diff CHECK (difference = cash_counted - cash_expected)
);
CREATE INDEX ix_settlement_branch_date ON core.rider_settlement (branch_id, business_date);

ALTER TABLE core.payment ADD COLUMN settlement_id BIGINT REFERENCES core.rider_settlement;
CREATE INDEX ix_payment_unsettled ON core.payment (received_by)
    WHERE settlement_id IS NULL AND status = 'COMPLETED';

-- ---------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------
CREATE FUNCTION core.rider_location(p_rider_user_id INT, p_branch_id INT)
RETURNS INT
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT;
BEGIN
    SELECT l.location_id INTO v_loc
      FROM core.stock_location l
      JOIN core.app_user u ON u.user_id = l.rider_user_id
     WHERE l.rider_user_id = p_rider_user_id AND l.branch_id = p_branch_id
       AND l.is_active AND u.is_active AND u.role = 'RIDER';
    IF v_loc IS NULL THEN
        RAISE EXCEPTION 'User % is not an active rider with a vehicle in this branch', p_rider_user_id
              USING ERRCODE = 'WP422';
    END IF;
    RETURN v_loc;
END$$;

-- Validates delivery lines and writes them for an order
CREATE FUNCTION core.write_delivery_lines(p_order_id BIGINT, p_lines JSONB)
RETURNS INT
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_line JSONB;
    v_prod core.product;
    v_qty  INT;
    v_n    INT := 0;
BEGIN
    IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
        RAISE EXCEPTION 'An order needs at least one item' USING ERRCODE = 'WP422';
    END IF;
    FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
        SELECT * INTO v_prod FROM core.product
         WHERE product_id = (v_line->>'product_id')::INT AND is_active AND kind <> 'MATERIAL';
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product % cannot be delivered', v_line->>'product_id' USING ERRCODE = 'WP422';
        END IF;
        v_qty := COALESCE((v_line->>'qty')::INT, 0);
        IF v_qty <= 0 THEN
            RAISE EXCEPTION 'Quantity must be positive for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;
        v_n := v_n + 1;
        INSERT INTO core.delivery_order_line (order_id, line_no, product_id, qty, expected_empties)
        VALUES (p_order_id, v_n, v_prod.product_id, v_qty,
                CASE WHEN v_prod.kind = 'WATER_RETURNABLE'
                     THEN COALESCE((v_line->>'expected_empties')::INT, v_qty) ELSE 0 END);
    END LOOP;
    RETURN v_n;
END$$;

-- ---------------------------------------------------------------------
-- Orders
-- ---------------------------------------------------------------------
CREATE FUNCTION api.create_delivery_order(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_lines JSONB,
    p_requested_date DATE DEFAULT current_date, p_time_slot TEXT DEFAULT NULL,
    p_address_id BIGINT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_id   BIGINT;
    v_no   TEXT;
    v_addr BIGINT := p_address_id;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF NOT EXISTS (SELECT 1 FROM core.customer WHERE customer_id = p_customer_id AND is_active) THEN
        RAISE EXCEPTION 'Customer not found or inactive' USING ERRCODE = 'WP404';
    END IF;
    IF p_requested_date < current_date THEN
        RAISE EXCEPTION 'Delivery date cannot be in the past' USING ERRCODE = 'WP422';
    END IF;
    IF v_addr IS NULL THEN
        SELECT address_id INTO v_addr FROM core.customer_address
         WHERE customer_id = p_customer_id AND is_default;
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'ORD');
    INSERT INTO core.delivery_order (order_no, branch_id, customer_id, address_id, requested_date,
                                     time_slot, notes, created_by)
    VALUES (v_no, p_branch_id, p_customer_id, v_addr, p_requested_date, p_time_slot, p_notes, p_user_id)
    RETURNING order_id INTO v_id;
    PERFORM core.write_delivery_lines(v_id, p_lines);

    RETURN jsonb_build_object('order_id', v_id, 'order_no', v_no);
END$$;

-- Regular customers: "2 bottles every Monday and Thursday" (weekdays ISO 1=Mon..7=Sun)
CREATE FUNCTION api.set_recurring_order(
    p_user_id INT, p_customer_id BIGINT, p_product_id INT, p_qty INT, p_weekdays SMALLINT[],
    p_schedule_id BIGINT DEFAULT NULL, p_is_active BOOLEAN DEFAULT TRUE, p_address_id BIGINT DEFAULT NULL
) RETURNS BIGINT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_cust core.customer;
    v_id   BIGINT;
BEGIN
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize(p_user_id, v_cust.branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);

    IF p_is_active AND (COALESCE(cardinality(p_weekdays), 0) = 0 OR COALESCE(p_qty, 0) <= 0) THEN
        RAISE EXCEPTION 'Choose at least one day and a quantity' USING ERRCODE = 'WP422';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = p_product_id AND is_active AND kind <> 'MATERIAL') THEN
        RAISE EXCEPTION 'Product cannot be delivered' USING ERRCODE = 'WP422';
    END IF;

    IF p_schedule_id IS NULL THEN
        INSERT INTO core.recurring_order (customer_id, address_id, product_id, qty, weekdays, is_active)
        VALUES (p_customer_id, p_address_id, p_product_id, p_qty,
                (SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_weekdays) d), p_is_active)
        RETURNING schedule_id INTO v_id;
    ELSE
        UPDATE core.recurring_order
           SET product_id = p_product_id, qty = p_qty, is_active = p_is_active,
               address_id = COALESCE(p_address_id, address_id),
               weekdays = COALESCE((SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_weekdays) d), weekdays)
         WHERE schedule_id = p_schedule_id AND customer_id = p_customer_id
        RETURNING schedule_id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'Schedule not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
END$$;

-- Creates the day's orders for regular customers (safe to run more than once)
CREATE FUNCTION api.generate_recurring_orders(p_user_id INT, p_branch_id INT, p_date DATE DEFAULT current_date)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    r       RECORD;
    v_id    BIGINT;
    v_no    TEXT;
    v_count INT := 0;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF p_date < current_date THEN
        RAISE EXCEPTION 'Cannot create orders for a past date' USING ERRCODE = 'WP422';
    END IF;

    FOR r IN
        SELECT ro.*, COALESCE(ro.address_id,
                              (SELECT address_id FROM core.customer_address a
                                WHERE a.customer_id = ro.customer_id AND a.is_default)) AS addr
          FROM core.recurring_order ro
          JOIN core.customer c USING (customer_id)
         WHERE ro.is_active AND c.is_active AND c.branch_id = p_branch_id
           AND EXTRACT(ISODOW FROM p_date)::SMALLINT = ANY (ro.weekdays)
           AND NOT EXISTS (SELECT 1 FROM core.delivery_order o
                            WHERE o.schedule_id = ro.schedule_id AND o.requested_date = p_date
                              AND o.status <> 'CANCELLED')
         ORDER BY ro.schedule_id
    LOOP
        v_no := core.next_doc_no(p_branch_id, 'ORD');
        INSERT INTO core.delivery_order (order_no, branch_id, customer_id, address_id, requested_date,
                                         schedule_id, notes, created_by)
        VALUES (v_no, p_branch_id, r.customer_id, r.addr, p_date, r.schedule_id, 'Regular order', p_user_id)
        RETURNING order_id INTO v_id;
        PERFORM core.write_delivery_lines(v_id, jsonb_build_array(
                    jsonb_build_object('product_id', r.product_id, 'qty', r.qty)));
        v_count := v_count + 1;
    END LOOP;

    RETURN jsonb_build_object('created', v_count, 'date', p_date);
END$$;

-- Assign (or with NULL rider: unassign) orders
CREATE FUNCTION api.assign_deliveries(p_user_id INT, p_branch_id INT, p_order_ids BIGINT[], p_rider_user_id INT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_n   INT;
    v_bad TEXT;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF p_rider_user_id IS NOT NULL THEN
        PERFORM core.rider_location(p_rider_user_id, p_branch_id);
    END IF;

    SELECT string_agg(order_no || ' (' || status || ')', ', ') INTO v_bad
      FROM core.delivery_order
     WHERE order_id = ANY (p_order_ids) AND (branch_id <> p_branch_id OR status NOT IN ('PENDING','ASSIGNED'));
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'These orders cannot be assigned: %', v_bad USING ERRCODE = 'WP409';
    END IF;

    UPDATE core.delivery_order
       SET rider_user_id = p_rider_user_id,
           status = CASE WHEN p_rider_user_id IS NULL THEN 'PENDING' ELSE 'ASSIGNED' END::core.delivery_status,
           assigned_at = CASE WHEN p_rider_user_id IS NULL THEN NULL ELSE now() END
     WHERE order_id = ANY (p_order_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN jsonb_build_object('updated', v_n);
END$$;

CREATE FUNCTION core.lock_order(p_order_id BIGINT) RETURNS core.delivery_order
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    SELECT * INTO v FROM core.delivery_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Delivery order not found' USING ERRCODE = 'WP404'; END IF;
    RETURN v;
END$$;

CREATE FUNCTION api.cancel_delivery(p_user_id INT, p_order_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    v := core.lock_order(p_order_id);
    PERFORM core.authorize(p_user_id, v.branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF v.status IN ('DELIVERED','CANCELLED') THEN
        RAISE EXCEPTION 'Order % is already %', v.order_no, lower(v.status::TEXT) USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order SET status = 'CANCELLED', failure_reason = p_reason WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_id', p_order_id, 'status', 'CANCELLED');
END$$;

-- Rider couldn't deliver (customer not home, wrong address...)
CREATE FUNCTION api.fail_delivery(p_user_id INT, p_order_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v    core.delivery_order;
    v_me core.app_user;
BEGIN
    v := core.lock_order(p_order_id);
    v_me := core.authorize(p_user_id, v.branch_id);
    IF v_me.role = 'RIDER' AND v.rider_user_id IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'This order is not assigned to you' USING ERRCODE = 'WP403';
    END IF;
    IF v.status <> 'ASSIGNED' THEN
        RAISE EXCEPTION 'Only assigned orders can be marked as not delivered' USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Say why it could not be delivered' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order SET status = 'FAILED', failure_reason = p_reason WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_id', p_order_id, 'status', 'FAILED');
END$$;

CREATE FUNCTION api.reschedule_delivery(p_user_id INT, p_order_id BIGINT, p_date DATE)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    v := core.lock_order(p_order_id);
    PERFORM core.authorize(p_user_id, v.branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF v.status NOT IN ('PENDING','ASSIGNED','FAILED') THEN
        RAISE EXCEPTION 'Order % is % and cannot be rescheduled', v.order_no, lower(v.status::TEXT) USING ERRCODE = 'WP409';
    END IF;
    IF p_date < current_date THEN
        RAISE EXCEPTION 'Date cannot be in the past' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order
       SET requested_date = p_date, status = 'PENDING', rider_user_id = NULL, assigned_at = NULL
     WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_id', p_order_id, 'status', 'PENDING', 'requested_date', p_date);
END$$;

-- ---------------------------------------------------------------------
-- Delivered: creates a DELIVERY sale from the rider's vehicle stock.
-- p_lines / p_payments are exactly as in api.create_sale.
-- ---------------------------------------------------------------------
CREATE FUNCTION api.complete_delivery(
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
BEGIN
    -- replay of a completed request
    SELECT sale_id INTO v_prior FROM core.sale WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN core.sale_receipt(v_prior) || jsonb_build_object('replayed', true, 'order_id', p_order_id);
    END IF;

    v := core.lock_order(p_order_id);
    v_me := core.authorize(p_user_id, v.branch_id);
    IF v_me.role = 'RIDER' AND v.rider_user_id IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'This order is not assigned to you' USING ERRCODE = 'WP403';
    END IF;
    IF v.status <> 'ASSIGNED' THEN
        RAISE EXCEPTION 'Order % is % - only assigned orders can be delivered', v.order_no, lower(v.status::TEXT)
              USING ERRCODE = 'WP409';
    END IF;

    v_loc := core.rider_location(v.rider_user_id, v.branch_id);

    v_sale := api.create_sale(p_user_id, v.branch_id, p_idempotency_key, p_lines, v.customer_id,
                              COALESCE(p_payments, '[]'), 0, 'DELIVERY', v_loc,
                              COALESCE(p_notes, 'Delivery ' || v.order_no));

    UPDATE core.sale SET delivery_order_id = p_order_id WHERE sale_id = (v_sale->>'sale_id')::BIGINT;
    UPDATE core.delivery_order
       SET status = 'DELIVERED', delivered_at = now(), sale_id = (v_sale->>'sale_id')::BIGINT
     WHERE order_id = p_order_id;

    RETURN v_sale || jsonb_build_object('order_id', p_order_id, 'order_no', v.order_no);
END$$;

-- ---------------------------------------------------------------------
-- Vehicle stock: LOAD (store -> vehicle) / UNLOAD (vehicle -> store)
-- p_items: [{"product_id":1,"qty":20,"state":"FILLED"}]
-- A WATER_RETURNABLE product id is taken as its FILLED container.
-- ---------------------------------------------------------------------
CREATE FUNCTION api.move_vehicle_stock(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_direction TEXT, p_items JSONB, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_store INT := core.store_location(p_branch_id);
    v_van   INT;
    v_from  INT;
    v_to    INT;
    v_type  core.movement_type;
    v_no    TEXT;
    v_item  JSONB;
    v_prod  core.product;
    v_pid   INT;
    v_state core.stock_state;
    v_qty   INT;
    v_n     INT := 0;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    v_van := core.rider_location(p_rider_user_id, p_branch_id);
    IF p_direction = 'LOAD' THEN
        v_from := v_store; v_to := v_van; v_type := 'LOAD'; v_no := core.next_doc_no(p_branch_id, 'LD');
    ELSIF p_direction = 'UNLOAD' THEN
        v_from := v_van; v_to := v_store; v_type := 'UNLOAD'; v_no := core.next_doc_no(p_branch_id, 'UL');
    ELSE
        RAISE EXCEPTION 'Direction must be LOAD or UNLOAD' USING ERRCODE = 'WP422';
    END IF;
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'No items' USING ERRCODE = 'WP422';
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
        v_qty := COALESCE((v_item->>'qty')::INT, 0);
        CONTINUE WHEN v_qty = 0;
        IF v_qty < 0 THEN RAISE EXCEPTION 'Quantities must be positive' USING ERRCODE = 'WP422'; END IF;

        SELECT * INTO v_prod FROM core.product WHERE product_id = (v_item->>'product_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Product % not found', v_item->>'product_id' USING ERRCODE = 'WP404'; END IF;

        IF v_prod.kind = 'WATER_RETURNABLE' THEN
            v_pid := v_prod.container_product_id; v_state := 'FILLED';
        ELSIF v_prod.kind = 'CONTAINER' THEN
            v_pid := v_prod.product_id;
            v_state := COALESCE((v_item->>'state')::core.stock_state, 'FILLED');
        ELSE
            v_pid := v_prod.product_id; v_state := 'GOOD';
        END IF;

        PERFORM core.move_stock(p_branch_id, v_from, v_pid, v_state, -v_qty, v_type, p_direction, NULL, v_no, p_user_id, p_notes);
        PERFORM core.move_stock(p_branch_id, v_to,   v_pid, v_state,  v_qty, v_type, p_direction, NULL, v_no, p_user_id, p_notes);
        v_n := v_n + 1;
    END LOOP;
    IF v_n = 0 THEN RAISE EXCEPTION 'Enter at least one quantity' USING ERRCODE = 'WP422'; END IF;

    RETURN jsonb_build_object('doc_no', v_no, 'lines', v_n);
END$$;

-- ---------------------------------------------------------------------
-- Rider hands in the money: all unsettled payments the rider received
-- are closed against this settlement. Difference = counted - expected.
-- ---------------------------------------------------------------------
CREATE FUNCTION api.settle_rider(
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
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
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

    IF v_count = 0 AND p_cash_counted = 0 THEN
        RAISE EXCEPTION 'Nothing to settle for this rider' USING ERRCODE = 'WP409';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'STL');
    INSERT INTO core.rider_settlement (settlement_no, branch_id, rider_user_id, cash_expected, cash_counted,
                                       difference, digital_total, payments_count, notes, created_by)
    VALUES (v_no, p_branch_id, p_rider_user_id, v_cash, p_cash_counted, p_cash_counted - v_cash,
            v_digital, v_count, p_notes, p_user_id)
    RETURNING settlement_id INTO v_id;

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

-- ---------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------
CREATE VIEW api.v_delivery_orders AS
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
       o.created_at
  FROM core.delivery_order o
  JOIN core.customer c ON c.customer_id = o.customer_id
  JOIN core.customer_account acc ON acc.customer_id = o.customer_id
  LEFT JOIN core.customer_address a ON a.address_id = o.address_id
  LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
  LEFT JOIN core.sale s ON s.sale_id = o.sale_id;

CREATE VIEW api.v_riders AS
SELECT l.branch_id, u.user_id AS rider_user_id, u.full_name AS rider_name, u.phone, l.location_id,
       COALESCE(st.filled, 0) AS filled_on_vehicle,
       COALESCE(st.empty, 0)  AS empty_on_vehicle,
       COALESCE(st.other, 0)  AS other_on_vehicle,
       COALESCE(py.cash, 0)    AS cash_to_hand_in,
       COALESCE(py.digital, 0) AS digital_unsettled,
       (SELECT count(*) FROM core.delivery_order o WHERE o.rider_user_id = u.user_id AND o.branch_id = l.branch_id
           AND o.requested_date = current_date AND o.status = 'ASSIGNED')  AS open_today,
       (SELECT count(*) FROM core.delivery_order o WHERE o.rider_user_id = u.user_id AND o.branch_id = l.branch_id
           AND o.requested_date = current_date AND o.status = 'DELIVERED') AS delivered_today
  FROM core.app_user u
  JOIN core.stock_location l ON l.rider_user_id = u.user_id AND l.is_active
  LEFT JOIN LATERAL (
        SELECT sum(sb.qty) FILTER (WHERE p.kind = 'CONTAINER' AND sb.stock_state = 'FILLED') AS filled,
               sum(sb.qty) FILTER (WHERE p.kind = 'CONTAINER' AND sb.stock_state = 'EMPTY')  AS empty,
               sum(sb.qty) FILTER (WHERE p.kind <> 'CONTAINER')                              AS other
          FROM core.stock_balance sb JOIN core.product p USING (product_id)
         WHERE sb.location_id = l.location_id) st ON TRUE
  LEFT JOIN LATERAL (
        SELECT sum(amount) FILTER (WHERE method = 'CASH')  AS cash,
               sum(amount) FILTER (WHERE method <> 'CASH') AS digital
          FROM core.payment y
         WHERE y.received_by = u.user_id AND y.branch_id = l.branch_id
           AND y.settlement_id IS NULL AND y.status = 'COMPLETED') py ON TRUE
 WHERE u.role = 'RIDER' AND u.is_active;

CREATE VIEW api.v_vehicle_stock AS
SELECT l.branch_id, l.rider_user_id, l.location_id, p.product_id, p.name AS product_name, p.kind,
       sb.stock_state, sb.qty
  FROM core.stock_balance sb
  JOIN core.stock_location l USING (location_id)
  JOIN core.product p USING (product_id)
 WHERE l.location_type = 'VEHICLE' AND sb.qty <> 0;

CREATE VIEW api.v_recurring_orders AS
SELECT ro.schedule_id, ro.customer_id, c.full_name AS customer_name, c.branch_id,
       ro.product_id, p.name AS product_name, ro.qty, ro.weekdays, ro.is_active, ro.address_id, ro.created_at
  FROM core.recurring_order ro
  JOIN core.customer c USING (customer_id)
  JOIN core.product p USING (product_id);

CREATE VIEW api.v_rider_settlements AS
SELECT s.settlement_id, s.settlement_no, s.branch_id, s.business_date, s.created_at,
       s.rider_user_id, r.full_name AS rider_name,
       s.cash_expected, s.cash_counted, s.difference, s.digital_total, s.payments_count, s.notes,
       s.created_by, u.full_name AS settled_by_name
  FROM core.rider_settlement s
  JOIN core.app_user r ON r.user_id = s.rider_user_id
  JOIN core.app_user u ON u.user_id = s.created_by;

-- ---------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION core.rider_location(INT, INT), core.write_delivery_lines(BIGINT, JSONB),
               core.lock_order(BIGINT) FROM PUBLIC;
REVOKE ALL ON FUNCTION
    api.create_delivery_order(INT, INT, BIGINT, JSONB, DATE, TEXT, BIGINT, TEXT),
    api.set_recurring_order(INT, BIGINT, INT, INT, SMALLINT[], BIGINT, BOOLEAN, BIGINT),
    api.generate_recurring_orders(INT, INT, DATE),
    api.assign_deliveries(INT, INT, BIGINT[], INT),
    api.cancel_delivery(INT, BIGINT, TEXT),
    api.fail_delivery(INT, BIGINT, TEXT),
    api.reschedule_delivery(INT, BIGINT, DATE),
    api.complete_delivery(INT, BIGINT, UUID, JSONB, JSONB, TEXT),
    api.move_vehicle_stock(INT, INT, INT, TEXT, JSONB, TEXT),
    api.settle_rider(INT, INT, INT, NUMERIC, TEXT)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    api.create_delivery_order(INT, INT, BIGINT, JSONB, DATE, TEXT, BIGINT, TEXT),
    api.set_recurring_order(INT, BIGINT, INT, INT, SMALLINT[], BIGINT, BOOLEAN, BIGINT),
    api.generate_recurring_orders(INT, INT, DATE),
    api.assign_deliveries(INT, INT, BIGINT[], INT),
    api.cancel_delivery(INT, BIGINT, TEXT),
    api.fail_delivery(INT, BIGINT, TEXT),
    api.reschedule_delivery(INT, BIGINT, DATE),
    api.complete_delivery(INT, BIGINT, UUID, JSONB, JSONB, TEXT),
    api.move_vehicle_stock(INT, INT, INT, TEXT, JSONB, TEXT),
    api.settle_rider(INT, INT, INT, NUMERIC, TEXT)
  TO water_api;
GRANT SELECT ON api.v_delivery_orders, api.v_riders, api.v_vehicle_stock,
                api.v_recurring_orders, api.v_rider_settlements TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 12 applied.'
