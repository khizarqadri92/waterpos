-- @check: SELECT to_regclass('core.payment_claim') IS NOT NULL
-- =====================================================================
-- 48_bill_payments_app.sql   (migration - applied by update.bat)
--   Monthly bills in the customer app, and paying them:
--     * the customer opens a bill (same as the printed one) and says how he
--       paid: cash (rider / at the shop), JazzCash, Easypaisa or bank, with the
--       transaction ID
--     * the shop sees it under the bell and on Khata & bills, confirms it, and
--       it is recorded as a normal payment, so the bill is cleared
--   The shop's own JazzCash / Easypaisa / bank details are set in Settings.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.company ADD COLUMN pay_accounts JSONB NOT NULL DEFAULT '{}';

CREATE FUNCTION api.set_payment_accounts(p_user_id INT, p_accounts JSONB) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    UPDATE core.company
       SET pay_accounts = jsonb_strip_nulls(jsonb_build_object(
               'jazzcash', NULLIF(trim(p_accounts->>'jazzcash'), ''), 'easypaisa', NULLIF(trim(p_accounts->>'easypaisa'), ''),
               'bank', NULLIF(trim(p_accounts->>'bank'), ''), 'note', NULLIF(trim(p_accounts->>'note'), ''))),
           updated_by = p_user_id;
    RETURN (SELECT pay_accounts FROM core.company);
END$$;

CREATE FUNCTION api.get_payment_accounts(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    RETURN (SELECT pay_accounts FROM core.company);
END$$;

CREATE FUNCTION core.method_text(p core.payment_method) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE p WHEN 'CASH' THEN 'cash' WHEN 'JAZZCASH' THEN 'JazzCash' WHEN 'EASYPAISA' THEN 'Easypaisa'
                  WHEN 'BANK' THEN 'bank transfer' ELSE 'card' END
$$;

CREATE TABLE core.payment_claim (
    claim_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id   INT NOT NULL REFERENCES core.branch,
    customer_id BIGINT NOT NULL REFERENCES core.customer,
    bill_id     BIGINT REFERENCES core.bill,
    method      core.payment_method NOT NULL,
    amount      NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    reference   TEXT,
    note        TEXT,
    status      TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'CONFIRMED', 'REJECTED', 'CANCELLED')),
    payment_id  BIGINT REFERENCES core.payment,
    reply       TEXT,
    handled_by  INT REFERENCES core.app_user,
    handled_at  TIMESTAMPTZ,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_payment_claim_branch ON core.payment_claim (branch_id, status, claim_id DESC);

ALTER TABLE core.notification DROP CONSTRAINT notification_kind_check;
ALTER TABLE core.notification ADD CONSTRAINT notification_kind_check CHECK (kind IN
    ('DELIVERED', 'NOT_DELIVERED', 'EMPTIES_PICKED', 'BOTTLES_COLLECTED',
     'NEW_ORDER', 'ORDER_TAKEN_BACK', 'ORDER_CANCELLED', 'ADDRESS_CHANGED', 'MESSAGE', 'CUSTOMER_REQUEST', 'PAYMENT_CLAIM'));

-- one bill, as the customer sees it (only his own)
CREATE FUNCTION api.customer_get_bill(p_customer_id BIGINT, p_bill_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.bill WHERE bill_id = p_bill_id AND customer_id = p_customer_id AND status <> 'CANCELLED';
    IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found' USING ERRCODE = 'WP404'; END IF;
    RETURN (SELECT to_jsonb(v) FROM api.v_bills v WHERE v.bill_id = p_bill_id)
        || jsonb_build_object(
            'snapshot', (SELECT snapshot FROM core.bill WHERE bill_id = p_bill_id),
            'company', (SELECT jsonb_build_object('name', name, 'phone', phone, 'has_logo', logo IS NOT NULL,
                                                  'logo_version', COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0)) FROM core.company),
            'branch', (SELECT jsonb_build_object('name', name, 'address', address, 'phone', phone) FROM core.branch WHERE branch_id = v_branch),
            'payments', COALESCE((SELECT jsonb_agg(jsonb_build_object('date', y.received_at, 'method', y.method, 'reference', y.reference,
                                                                     'amount', bp.amount) ORDER BY y.received_at)
                                    FROM core.bill_payment bp JOIN core.payment y USING (payment_id)
                                   WHERE bp.bill_id = p_bill_id), '[]'),
            'claims', COALESCE((SELECT jsonb_agg(jsonb_build_object('method', method, 'amount', amount, 'reference', reference,
                                                                   'status', status, 'reply', reply, 'created_at', created_at) ORDER BY claim_id DESC)
                                  FROM core.payment_claim WHERE bill_id = p_bill_id), '[]'));
END$$;

-- the customer says he has paid (or will pay cash)
CREATE FUNCTION api.customer_claim_payment(p_customer_id BIGINT, p_claim JSONB) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    c        core.customer;
    v_bill   core.bill;
    v_method core.payment_method;
    v_amount NUMERIC(12,2) := round(COALESCE((p_claim->>'amount')::NUMERIC, 0), 2);
    v_ref    TEXT := NULLIF(trim(p_claim->>'reference'), '');
    v_id     BIGINT;
BEGIN
    SELECT * INTO c FROM core.customer WHERE customer_id = p_customer_id AND is_active;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM core.customer_login WHERE customer_id = p_customer_id AND is_active) THEN
        RAISE EXCEPTION 'App access is off. Please contact the shop.' USING ERRCODE = 'WP401';
    END IF;
    BEGIN v_method := (p_claim->>'method')::core.payment_method;
    EXCEPTION WHEN others THEN RAISE EXCEPTION 'Choose how you paid' USING ERRCODE = 'WP422'; END;
    IF v_method = 'CARD' THEN RAISE EXCEPTION 'Choose how you paid' USING ERRCODE = 'WP422'; END IF;
    IF v_amount <= 0 OR v_amount > 1000000 THEN RAISE EXCEPTION 'Enter the amount' USING ERRCODE = 'WP422'; END IF;
    IF v_method <> 'CASH' AND (v_ref IS NULL OR length(v_ref) < 4) THEN
        RAISE EXCEPTION 'Enter the transaction ID from your payment message' USING ERRCODE = 'WP422';
    END IF;
    IF NULLIF(p_claim->>'bill_id', '') IS NOT NULL THEN
        SELECT * INTO v_bill FROM core.bill WHERE bill_id = (p_claim->>'bill_id')::BIGINT AND customer_id = p_customer_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    IF (SELECT count(*) FROM core.payment_claim WHERE customer_id = p_customer_id AND created_at > now() - interval '1 hour') >= 5 THEN
        RAISE EXCEPTION 'Too many payments sent. Please call the shop.' USING ERRCODE = 'WP429';
    END IF;

    INSERT INTO core.payment_claim (branch_id, customer_id, bill_id, method, amount, reference, note)
    VALUES (c.branch_id, p_customer_id, v_bill.bill_id, v_method, v_amount, v_ref, left(NULLIF(trim(p_claim->>'note'), ''), 300))
    RETURNING claim_id INTO v_id;

    INSERT INTO core.notification (branch_id, kind, title, body, customer_id)
    VALUES (c.branch_id, 'PAYMENT_CLAIM',
            CASE WHEN v_method = 'CASH' THEN c.full_name || ' will pay cash ' ELSE c.full_name || ' paid by ' || core.method_text(v_method) || ' ' END
              || core.money_text(v_amount),
            concat_ws(' · ', v_bill.bill_no, CASE WHEN v_ref IS NOT NULL THEN 'Transaction ' || v_ref END, 'confirm it on Khata & bills'),
            p_customer_id);
    RETURN jsonb_build_object('claim_id', v_id, 'status', 'PENDING');
END$$;

CREATE FUNCTION api.customer_cancel_claim(p_customer_id BIGINT, p_claim_id BIGINT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    UPDATE core.payment_claim SET status = 'CANCELLED', handled_at = now()
     WHERE claim_id = p_claim_id AND customer_id = p_customer_id AND status = 'PENDING';
    IF NOT FOUND THEN RAISE EXCEPTION 'The shop has already checked this payment' USING ERRCODE = 'WP409'; END IF;
END$$;

-- staff: payments to check
CREATE FUNCTION api.payment_claims(p_user_id INT, p_branch_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['payments.receive', 'billing.view']);
    RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'claim_id', pc.claim_id, 'customer_id', pc.customer_id, 'customer_name', c.full_name, 'phone', c.phone,
                'bill_id', pc.bill_id, 'bill_no', b.bill_no, 'bill_remaining', (SELECT remaining FROM api.v_bills v WHERE v.bill_id = pc.bill_id),
                'method', pc.method, 'amount', pc.amount, 'reference', pc.reference, 'note', pc.note,
                'balance', COALESCE((SELECT balance FROM core.customer_account a WHERE a.customer_id = pc.customer_id), 0),
                'created_at', pc.created_at) ORDER BY pc.claim_id)
             FROM core.payment_claim pc
             JOIN core.customer c USING (customer_id)
             LEFT JOIN core.bill b USING (bill_id)
            WHERE pc.branch_id = p_branch_id AND pc.status = 'PENDING'), '[]');
END$$;

-- confirm: recorded as a normal payment (pays the oldest open bill first, so this bill is cleared)
CREATE FUNCTION api.confirm_payment_claim(p_user_id INT, p_claim_id BIGINT, p_amount NUMERIC DEFAULT NULL) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    pc   core.payment_claim;
    v_r  JSONB;
    v_amt NUMERIC(12,2);
    v_left NUMERIC;
BEGIN
    SELECT * INTO pc FROM core.payment_claim WHERE claim_id = p_claim_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, pc.branch_id, ARRAY['payments.receive']);
    IF pc.status <> 'PENDING' THEN RAISE EXCEPTION 'This payment was already checked' USING ERRCODE = 'WP409'; END IF;
    v_amt := COALESCE(NULLIF(p_amount, 0), pc.amount);
    v_r := api.receive_payment(p_user_id, pc.branch_id, pc.customer_id, v_amt, pc.method, gen_random_uuid(),
                               pc.reference, 'Paid in the customer app');
    UPDATE core.payment_claim SET status = 'CONFIRMED', amount = v_amt, payment_id = (v_r->>'payment_id')::BIGINT,
                                  handled_by = p_user_id, handled_at = now()
     WHERE claim_id = p_claim_id;
    SELECT remaining INTO v_left FROM api.v_bills WHERE bill_id = pc.bill_id;
    PERFORM core.notify_customer(pc.customer_id, 'Payment received. Thank you!',
        concat_ws(' · ', core.money_text(v_amt) || ' by ' || core.method_text(pc.method),
                  CASE WHEN pc.bill_id IS NOT NULL THEN CASE WHEN COALESCE(v_left, 0) <= 0 THEN 'bill cleared'
                                                            ELSE core.money_text(v_left) || ' still to pay on this bill' END END));
    RETURN v_r || jsonb_build_object('claim_id', p_claim_id, 'bill_remaining', v_left);
END$$;

CREATE FUNCTION api.reject_payment_claim(p_user_id INT, p_claim_id BIGINT, p_reason TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE pc core.payment_claim;
BEGIN
    SELECT * INTO pc FROM core.payment_claim WHERE claim_id = p_claim_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, pc.branch_id, ARRAY['payments.receive']);
    IF pc.status <> 'PENDING' THEN RAISE EXCEPTION 'This payment was already checked' USING ERRCODE = 'WP409'; END IF;
    IF length(trim(COALESCE(p_reason, ''))) < 2 THEN RAISE EXCEPTION 'Write a short reason for the customer' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.payment_claim SET status = 'REJECTED', reply = trim(p_reason), handled_by = p_user_id, handled_at = now()
     WHERE claim_id = p_claim_id;
    PERFORM core.notify_customer(pc.customer_id, 'Payment not found',
        concat_ws(' · ', core.money_text(pc.amount) || ' by ' || core.method_text(pc.method), trim(p_reason)));
END$$;

CREATE OR REPLACE FUNCTION api.customer_home(p_customer_id BIGINT) RETURNS JSONB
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
        -- every delivery for this customer, however it was ordered (app, phone, at the shop)
        'orders', COALESCE((SELECT jsonb_agg(x ORDER BY x->>'created_at' DESC) FROM (
                      SELECT jsonb_build_object('order_id', o.order_id, 'order_no', o.order_no, 'status', o.status,
                             'source', o.source, 'created_at', o.created_at, 'requested_date', o.requested_date,
                             'time_slot', o.time_slot, 'delivered_at', o.delivered_at, 'reason', o.failure_reason,
                             'rider', ru.full_name, 'pickup_first', o.pickup_first, 'empties_picked', o.empties_picked,
                             'total', s.grand_total,
                             'items', (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                                         FROM core.delivery_order_line l JOIN core.product p USING (product_id)
                                        WHERE l.order_id = o.order_id AND p.kind <> 'SERVICE'),
                             'reply', (SELECT reply FROM core.customer_request q WHERE q.order_id = o.order_id LIMIT 1)) AS x
                        FROM core.delivery_order o
                        LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
                        LEFT JOIN core.sale s ON s.sale_id = o.sale_id
                       WHERE o.customer_id = p_customer_id
                       ORDER BY o.order_id DESC LIMIT 25) q), '[]'),
        -- bought at the shop counter (self pick-up)
        'purchases', COALESCE((SELECT jsonb_agg(x ORDER BY x->>'at' DESC) FROM (
                      SELECT jsonb_build_object('invoice_no', s.invoice_no, 'at', s.created_at, 'total', s.grand_total,
                             'status', s.status,
                             'paid', (SELECT COALESCE(sum(amount), 0) FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'),
                             'items', (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                                         FROM core.sale_line l JOIN core.product p USING (product_id)
                                        WHERE l.sale_id = s.sale_id AND p.kind <> 'SERVICE')) AS x
                        FROM core.sale s
                       WHERE s.customer_id = p_customer_id AND s.channel = 'COUNTER'
                       ORDER BY s.sale_id DESC LIMIT 25) q), '[]'),
        'notifications', jsonb_build_object(
            'unread', (SELECT count(*) FROM core.customer_notification n WHERE n.customer_id = p_customer_id
                          AND n.notification_id > COALESCE((SELECT notif_seen FROM core.customer_login WHERE customer_id = p_customer_id), 0)),
            'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', notification_id, 'title', title, 'body', body, 'at', created_at,
                                   'order_id', order_id,
                                   'unread', notification_id > COALESCE((SELECT notif_seen FROM core.customer_login WHERE customer_id = p_customer_id), 0))
                                   ORDER BY notification_id DESC)
                                 FROM (SELECT * FROM core.customer_notification WHERE customer_id = p_customer_id
                                        ORDER BY notification_id DESC LIMIT 30) n), '[]')),
        'pay_accounts', (SELECT pay_accounts FROM core.company),
        'claims', COALESCE((SELECT jsonb_agg(jsonb_build_object('claim_id', claim_id, 'bill_id', bill_id, 'method', method,
                               'amount', amount, 'reference', reference, 'status', status, 'reply', reply,
                               'created_at', created_at, 'handled_at', handled_at) ORDER BY claim_id DESC)
                             FROM (SELECT * FROM core.payment_claim WHERE customer_id = p_customer_id ORDER BY claim_id DESC LIMIT 15) pc), '[]'),
        'bills', COALESCE((SELECT jsonb_agg(jsonb_build_object('bill_id', bill_id, 'bill_no', bill_no, 'from', period_from, 'to', period_to,
                               'amount_due', amount_due, 'paid', paid_amount, 'remaining', remaining, 'status', status,
                               'due_date', due_date, 'overdue', overdue) ORDER BY period_from DESC)
                             FROM (SELECT * FROM api.v_bills WHERE customer_id = p_customer_id AND status <> 'CANCELLED'
                                    ORDER BY period_from DESC LIMIT 12) b), '[]'),
        'entries', COALESCE((SELECT jsonb_agg(jsonb_build_object('at', created_at, 'type', entry_type, 'ref', ref_no,
                               'debit', debit, 'credit', credit, 'note', note) ORDER BY entry_id DESC)
                             FROM (SELECT * FROM core.customer_ledger WHERE customer_id = p_customer_id
                                    ORDER BY entry_id DESC LIMIT 30) e), '[]'));
END$$;

REVOKE ALL ON FUNCTION core.method_text(core.payment_method) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 48 applied.'
