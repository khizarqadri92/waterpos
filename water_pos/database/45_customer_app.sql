-- @check: SELECT to_regclass('core.customer_request') IS NOT NULL
-- =====================================================================
-- 45_customer_app.sql   (migration - applied by update.bat)
--   An app for the shop's own customers:
--     * the shop gives a customer app access (phone + 6-digit PIN)
--     * the customer asks for a refill / delivery, a bottle pickup, or sends a
--       complaint or message; sees the request's progress
--     * sees his balance, bottles, deposit, bills and recent account entries
--   Staff get each new request under the bell and accept it (it becomes a
--   normal delivery order), reply, or close it.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- ---------------------------------------------------------------- access
CREATE TABLE core.customer_login (
    customer_id   BIGINT PRIMARY KEY REFERENCES core.customer,
    pin_hash      TEXT NOT NULL,
    is_active     BOOLEAN NOT NULL DEFAULT TRUE,
    created_by    INT REFERENCES core.app_user,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_login_at TIMESTAMPTZ
);

-- staff: give (or reset) app access; returns the new PIN once
CREATE FUNCTION api.set_customer_app_access(p_user_id INT, p_customer_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    c     core.customer;
    v_pin TEXT := lpad((floor(random() * 1000000))::INT::TEXT, 6, '0');
BEGIN
    SELECT * INTO c FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, c.branch_id, ARRAY['customers.edit', 'customers.create']);
    IF COALESCE(c.phone, '') = '' THEN RAISE EXCEPTION 'Add the customer''s mobile number first' USING ERRCODE = 'WP422'; END IF;
    INSERT INTO core.customer_login (customer_id, pin_hash, created_by)
    VALUES (p_customer_id, public.crypt(v_pin, public.gen_salt('bf', 8)), p_user_id)
    ON CONFLICT (customer_id) DO UPDATE SET pin_hash = EXCLUDED.pin_hash, is_active = TRUE,
                                            created_by = EXCLUDED.created_by, created_at = now();
    RETURN jsonb_build_object('phone', c.phone, 'pin', v_pin, 'name', c.full_name);
END$$;

CREATE FUNCTION api.disable_customer_app_access(p_user_id INT, p_customer_id BIGINT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_branch, ARRAY['customers.edit']);
    UPDATE core.customer_login SET is_active = FALSE WHERE customer_id = p_customer_id;
END$$;

CREATE FUNCTION api.customer_app_status(p_user_id INT, p_customer_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.customer WHERE customer_id = p_customer_id;
    PERFORM core.authorize_perm(p_user_id, v_branch, ARRAY['customers.view']);
    RETURN COALESCE((SELECT jsonb_build_object('active', is_active, 'since', created_at, 'last_login', last_login_at)
                       FROM core.customer_login WHERE customer_id = p_customer_id), jsonb_build_object('active', FALSE));
END$$;

-- customer: sign in with phone + PIN (digits of the phone are compared, so 0321-1234567 = 03211234567)
CREATE FUNCTION api.customer_login(p_phone TEXT, p_pin TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE r RECORD;
BEGIN
    SELECT c.customer_id, c.branch_id, c.full_name, l.pin_hash INTO r
      FROM core.customer c JOIN core.customer_login l USING (customer_id)
     WHERE l.is_active AND c.is_active
       AND regexp_replace(c.phone, '\D', '', 'g') = regexp_replace(COALESCE(p_phone, ''), '\D', '', 'g')
       AND l.pin_hash = public.crypt(COALESCE(p_pin, ''), l.pin_hash)
     LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'Wrong mobile number or PIN' USING ERRCODE = 'WP401'; END IF;
    UPDATE core.customer_login SET last_login_at = now() WHERE customer_id = r.customer_id;
    RETURN jsonb_build_object('customer_id', r.customer_id, 'branch_id', r.branch_id, 'name', r.full_name);
END$$;

CREATE FUNCTION api.customer_change_pin(p_customer_id BIGINT, p_old TEXT, p_new TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    IF p_new !~ '^\d{4,8}$' THEN RAISE EXCEPTION 'The new PIN must be 4 to 8 digits' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.customer_login SET pin_hash = public.crypt(p_new, public.gen_salt('bf', 8))
     WHERE customer_id = p_customer_id AND is_active AND pin_hash = public.crypt(COALESCE(p_old, ''), pin_hash);
    IF NOT FOUND THEN RAISE EXCEPTION 'The current PIN is not right' USING ERRCODE = 'WP422'; END IF;
END$$;

-- ---------------------------------------------------------------- requests
CREATE TABLE core.customer_request (
    request_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id    INT NOT NULL REFERENCES core.branch,
    customer_id  BIGINT NOT NULL REFERENCES core.customer,
    kind         TEXT NOT NULL CHECK (kind IN ('REFILL', 'BOTTLE_PICKUP', 'COMPLAINT', 'MESSAGE')),
    lines        JSONB NOT NULL DEFAULT '[]',
    address_id   BIGINT REFERENCES core.customer_address,
    wanted_date  DATE,
    time_slot    TEXT,
    empties      TEXT CHECK (empties IN ('AT_DOOR', 'NONE')),
    pay          TEXT CHECK (pay IN ('ON_DELIVERY', 'KHATA')),
    bottles      INT,
    notes        TEXT,
    status       TEXT NOT NULL DEFAULT 'NEW' CHECK (status IN ('NEW', 'ACCEPTED', 'REJECTED', 'DONE', 'CANCELLED')),
    reply        TEXT,
    order_id     BIGINT REFERENCES core.delivery_order,
    handled_by   INT REFERENCES core.app_user,
    handled_at   TIMESTAMPTZ,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_customer_request_branch ON core.customer_request (branch_id, status, request_id DESC);
CREATE INDEX ix_customer_request_customer ON core.customer_request (customer_id, request_id DESC);

ALTER TABLE core.notification DROP CONSTRAINT notification_kind_check;
ALTER TABLE core.notification ADD CONSTRAINT notification_kind_check CHECK (kind IN
    ('DELIVERED', 'NOT_DELIVERED', 'EMPTIES_PICKED', 'BOTTLES_COLLECTED',
     'NEW_ORDER', 'ORDER_TAKEN_BACK', 'ORDER_CANCELLED', 'ADDRESS_CHANGED', 'MESSAGE', 'CUSTOMER_REQUEST'));
ALTER TABLE core.notification ADD COLUMN request_id BIGINT;

-- what the customer can order: refills and other goods at his own prices
CREATE FUNCTION core.customer_products(p_customer_id BIGINT) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('product_id', p.product_id, 'name', p.name, 'kind', p.kind,
                                                 'price', pr.unit_price) ORDER BY p.kind <> 'WATER_RETURNABLE', p.name), '[]')
      FROM core.product p
      JOIN core.customer c ON c.customer_id = p_customer_id
      CROSS JOIN LATERAL core.resolve_price(p.product_id, c.branch_id, p_customer_id) pr
     WHERE p.is_active AND p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE', 'RETAIL') AND pr.unit_price IS NOT NULL;
$$;

-- the customer's home screen: account, bottles, addresses, products, requests
CREATE FUNCTION api.customer_home(p_customer_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE c core.customer;
BEGIN
    SELECT * INTO c FROM core.customer WHERE customer_id = p_customer_id AND is_active;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM core.customer_login WHERE customer_id = p_customer_id AND is_active) THEN
        RAISE EXCEPTION 'App access is off. Please contact the shop.' USING ERRCODE = 'WP401';
    END IF;
    RETURN jsonb_build_object(
        'customer', jsonb_build_object('name', c.full_name, 'code', c.code, 'phone', c.phone, 'khata', c.billing_mode,
                                       'credit_limit', c.credit_limit),
        'shop', (SELECT jsonb_build_object('name', co.name, 'branch', b.name, 'phone', COALESCE(b.phone, co.phone))
                   FROM core.company co CROSS JOIN core.branch b WHERE b.branch_id = c.branch_id),
        'balance', COALESCE((SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id), 0),
        'bottles_held', COALESCE((SELECT sum(qty_held) FROM core.customer_bottle_balance WHERE customer_id = p_customer_id), 0),
        'bottles_owned', COALESCE((SELECT sum(owned_qty) FROM core.customer_bottle_balance WHERE customer_id = p_customer_id), 0),
        'deposit_held', COALESCE((SELECT sum(deposit_held) FROM core.customer_bottle_balance WHERE customer_id = p_customer_id), 0),
        'addresses', COALESCE((SELECT jsonb_agg(jsonb_build_object('address_id', address_id, 'label', label,
                                   'text', concat_ws(', ', address_line, area), 'is_default', is_default)
                                   ORDER BY is_default DESC, address_id)
                                 FROM core.customer_address WHERE customer_id = p_customer_id), '[]'),
        'products', core.customer_products(p_customer_id),
        'requests', COALESCE((SELECT jsonb_agg(x ORDER BY (x->>'request_id')::BIGINT DESC) FROM (
                        SELECT jsonb_build_object('request_id', r.request_id, 'kind', r.kind, 'status', r.status,
                               'lines', r.lines, 'bottles', r.bottles, 'notes', r.notes, 'reply', r.reply,
                               'wanted_date', r.wanted_date, 'time_slot', r.time_slot, 'created_at', r.created_at,
                               'order_status', o.status, 'rider', ru.full_name, 'delivered_at', o.delivered_at,
                               'order_no', o.order_no) AS x
                          FROM core.customer_request r
                          LEFT JOIN core.delivery_order o ON o.order_id = r.order_id
                          LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
                         WHERE r.customer_id = p_customer_id
                         ORDER BY r.request_id DESC LIMIT 20) q), '[]'),
        'bills', COALESCE((SELECT jsonb_agg(jsonb_build_object('bill_no', bill_no, 'from', period_from, 'to', period_to,
                               'amount_due', amount_due, 'paid', paid_amount, 'remaining', remaining, 'status', status,
                               'due_date', due_date, 'overdue', overdue) ORDER BY period_from DESC)
                             FROM (SELECT * FROM api.v_bills WHERE customer_id = p_customer_id AND status <> 'CANCELLED'
                                    ORDER BY period_from DESC LIMIT 6) b), '[]'),
        'entries', COALESCE((SELECT jsonb_agg(jsonb_build_object('at', created_at, 'type', entry_type, 'ref', ref_no,
                               'debit', debit, 'credit', credit, 'note', note) ORDER BY entry_id DESC)
                             FROM (SELECT * FROM core.customer_ledger WHERE customer_id = p_customer_id
                                    ORDER BY entry_id DESC LIMIT 30) e), '[]'));
END$$;

-- the customer sends a request
CREATE FUNCTION api.customer_create_request(p_customer_id BIGINT, p_request JSONB) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    c       core.customer;
    v_kind  TEXT := p_request->>'kind';
    v_lines JSONB := '[]';
    v_addr  BIGINT := NULLIF(p_request->>'address_id', '')::BIGINT;
    v_id    BIGINT;
    v_title TEXT;
    v_body  TEXT;
BEGIN
    SELECT * INTO c FROM core.customer WHERE customer_id = p_customer_id AND is_active;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM core.customer_login WHERE customer_id = p_customer_id AND is_active) THEN
        RAISE EXCEPTION 'App access is off. Please contact the shop.' USING ERRCODE = 'WP401';
    END IF;
    IF v_kind NOT IN ('REFILL', 'BOTTLE_PICKUP', 'COMPLAINT', 'MESSAGE') THEN
        RAISE EXCEPTION 'Unknown request' USING ERRCODE = 'WP422';
    END IF;
    IF (SELECT count(*) FROM core.customer_request WHERE customer_id = p_customer_id AND created_at > now() - interval '1 hour') >= 10 THEN
        RAISE EXCEPTION 'Too many requests. Please call the shop.' USING ERRCODE = 'WP429';
    END IF;
    IF v_addr IS NOT NULL AND NOT EXISTS (SELECT 1 FROM core.customer_address WHERE address_id = v_addr AND customer_id = p_customer_id) THEN
        v_addr := NULL;
    END IF;
    v_addr := COALESCE(v_addr, (SELECT address_id FROM core.customer_address WHERE customer_id = p_customer_id AND is_default));

    IF v_kind = 'REFILL' THEN
        -- only products the customer may order, positive quantities
        SELECT COALESCE(jsonb_agg(jsonb_build_object('product_id', p.product_id, 'name', p.name,
                                  'qty', LEAST((l->>'qty')::INT, 100))), '[]')
          INTO v_lines
          FROM jsonb_array_elements(COALESCE(p_request->'lines', '[]')) l
          JOIN jsonb_array_elements(core.customer_products(p_customer_id)) p0 ON (p0->>'product_id')::INT = (l->>'product_id')::INT
          JOIN core.product p ON p.product_id = (l->>'product_id')::INT
         WHERE COALESCE((l->>'qty')::INT, 0) > 0;
        IF jsonb_array_length(v_lines) = 0 THEN RAISE EXCEPTION 'Choose at least one item' USING ERRCODE = 'WP422'; END IF;
    END IF;
    IF v_kind IN ('COMPLAINT', 'MESSAGE') AND length(trim(COALESCE(p_request->>'notes', ''))) < 2 THEN
        RAISE EXCEPTION 'Please write your message' USING ERRCODE = 'WP422';
    END IF;

    INSERT INTO core.customer_request (branch_id, customer_id, kind, lines, address_id, wanted_date, time_slot,
                                       empties, pay, bottles, notes)
    VALUES (c.branch_id, p_customer_id, v_kind, v_lines, v_addr,
            CASE WHEN v_kind IN ('REFILL', 'BOTTLE_PICKUP') THEN GREATEST(COALESCE(NULLIF(p_request->>'wanted_date', '')::DATE, current_date), current_date) END,
            NULLIF(p_request->>'time_slot', ''),
            CASE WHEN v_kind = 'REFILL' THEN COALESCE(NULLIF(p_request->>'empties', ''), 'AT_DOOR') END,
            CASE WHEN v_kind = 'REFILL' THEN CASE WHEN p_request->>'pay' = 'KHATA' AND c.billing_mode <> 'PAY_NOW' THEN 'KHATA' ELSE 'ON_DELIVERY' END END,
            CASE WHEN v_kind = 'BOTTLE_PICKUP' THEN GREATEST(COALESCE((p_request->>'bottles')::INT, 1), 1) END,
            left(NULLIF(trim(p_request->>'notes'), ''), 500))
    RETURNING request_id INTO v_id;

    v_title := CASE v_kind WHEN 'REFILL' THEN 'App order from ' WHEN 'BOTTLE_PICKUP' THEN 'Bottle pickup request from '
                           WHEN 'COMPLAINT' THEN 'Complaint from ' ELSE 'Message from ' END || c.full_name;
    v_body := CASE WHEN v_kind = 'REFILL'
                   THEN (SELECT string_agg((l->>'qty') || ' × ' || (l->>'name'), ', ') FROM jsonb_array_elements(v_lines) l)
                        || ' · ' || COALESCE(NULLIF(p_request->>'time_slot', ''), 'any time')
                   WHEN v_kind = 'BOTTLE_PICKUP' THEN GREATEST(COALESCE((p_request->>'bottles')::INT, 1), 1) || ' bottles to collect'
                   ELSE left(trim(p_request->>'notes'), 140) END;
    INSERT INTO core.notification (branch_id, kind, title, body, customer_id, request_id)
    VALUES (c.branch_id, 'CUSTOMER_REQUEST', v_title, v_body, p_customer_id, v_id);
    RETURN jsonb_build_object('request_id', v_id, 'status', 'NEW');
END$$;

CREATE FUNCTION api.customer_cancel_request(p_customer_id BIGINT, p_request_id BIGINT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    UPDATE core.customer_request SET status = 'CANCELLED', handled_at = now()
     WHERE request_id = p_request_id AND customer_id = p_customer_id AND status = 'NEW';
    IF NOT FOUND THEN RAISE EXCEPTION 'The shop has already handled this request' USING ERRCODE = 'WP409'; END IF;
END$$;

-- ---------------------------------------------------------------- staff side
CREATE VIEW api.v_customer_requests AS
SELECT r.request_id, r.branch_id, r.customer_id, c.full_name AS customer_name, c.phone, c.code AS customer_code,
       r.kind, r.lines, r.bottles, r.notes, r.wanted_date, r.time_slot, r.empties, r.pay, r.status, r.reply,
       r.order_id, o.order_no, o.status AS order_status, r.created_at, r.handled_at, hu.full_name AS handled_by_name,
       (SELECT concat_ws(', ', label || ':', address_line, area) FROM core.customer_address WHERE address_id = r.address_id) AS address,
       COALESCE((SELECT balance FROM core.customer_account a WHERE a.customer_id = r.customer_id), 0) AS balance
  FROM core.customer_request r
  JOIN core.customer c USING (customer_id)
  LEFT JOIN core.delivery_order o ON o.order_id = r.order_id
  LEFT JOIN core.app_user hu ON hu.user_id = r.handled_by;

CREATE FUNCTION api.customer_requests(p_user_id INT, p_branch_id INT, p_open_only BOOLEAN DEFAULT TRUE) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.view', 'deliveries.manage']);
    RETURN COALESCE((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.status <> 'NEW', v.request_id DESC)
                       FROM (SELECT * FROM api.v_customer_requests
                              WHERE branch_id = p_branch_id
                                AND (NOT p_open_only OR status = 'NEW' OR (status = 'ACCEPTED' AND order_status IN ('PENDING', 'ASSIGNED'))
                                     OR created_at > now() - interval '2 days')
                              ORDER BY request_id DESC LIMIT 100) v), '[]');
END$$;

-- accept: a refill becomes a normal delivery order; a pickup becomes a "collect bottles" note for the rider
CREATE FUNCTION api.accept_customer_request(p_user_id INT, p_request_id BIGINT, p_reply TEXT DEFAULT NULL) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    r       core.customer_request;
    v_order JSONB;
    v_id    BIGINT;
BEGIN
    SELECT * INTO r FROM core.customer_request WHERE request_id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Request not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, r.branch_id, ARRAY['deliveries.manage']);
    IF r.status <> 'NEW' THEN RAISE EXCEPTION 'This request was already handled' USING ERRCODE = 'WP409'; END IF;

    IF r.kind = 'REFILL' THEN
        v_order := api.place_delivery_order(p_user_id, r.branch_id, r.customer_id,
                     (SELECT jsonb_agg(jsonb_build_object('product_id', (l->>'product_id')::INT, 'qty', (l->>'qty')::INT,
                                         'expected_empties', CASE WHEN r.empties = 'NONE' THEN 0 ELSE (l->>'qty')::INT END))
                        FROM jsonb_array_elements(r.lines) l),
                     COALESCE(r.wanted_date, current_date), r.time_slot,
                     concat_ws(' · ', 'From the customer app', r.notes),
                     CASE WHEN r.pay = 'KHATA' THEN 'KHATA' ELSE 'COLLECT' END, NULL, FALSE, NULL);
        v_id := (v_order->>'order_id')::BIGINT;
        IF r.address_id IS NOT NULL THEN PERFORM api.set_delivery_order_address(p_user_id, v_id, r.address_id); END IF;
    END IF;

    UPDATE core.customer_request
       SET status = CASE WHEN r.kind = 'REFILL' THEN 'ACCEPTED' ELSE 'DONE' END,
           order_id = v_id, handled_by = p_user_id, handled_at = now(),
           reply = COALESCE(NULLIF(trim(p_reply), ''), CASE WHEN r.kind = 'REFILL' THEN 'Order confirmed' ELSE 'Noted, thank you' END)
     WHERE request_id = p_request_id;
    RETURN jsonb_build_object('request_id', p_request_id, 'order_id', v_id, 'order_no', v_order->>'order_no');
END$$;

CREATE FUNCTION api.reject_customer_request(p_user_id INT, p_request_id BIGINT, p_reply TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE r core.customer_request;
BEGIN
    SELECT * INTO r FROM core.customer_request WHERE request_id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Request not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, r.branch_id, ARRAY['deliveries.manage']);
    IF r.status <> 'NEW' THEN RAISE EXCEPTION 'This request was already handled' USING ERRCODE = 'WP409'; END IF;
    IF length(trim(COALESCE(p_reply, ''))) < 2 THEN RAISE EXCEPTION 'Write a short reason for the customer' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.customer_request SET status = 'REJECTED', reply = trim(p_reply), handled_by = p_user_id, handled_at = now()
     WHERE request_id = p_request_id;
END$$;

REVOKE ALL ON FUNCTION core.customer_products(BIGINT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 45 applied.'
