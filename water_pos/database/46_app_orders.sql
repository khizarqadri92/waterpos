-- @check: SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'core' AND table_name = 'delivery_order' AND column_name = 'source')
-- =====================================================================
-- 46_app_orders.sql   (migration - applied by update.bat)
--   * an accepted app request becomes a normal delivery order marked APP;
--     the request list on Deliveries shows only requests still waiting
--   * the customer app shows every order of the customer (app, phone or
--     at the shop) and the counter purchases, not only app requests
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.delivery_order ADD COLUMN source TEXT NOT NULL DEFAULT 'SHOP' CHECK (source IN ('SHOP', 'APP'));
UPDATE core.delivery_order o SET source = 'APP' FROM core.customer_request r WHERE r.order_id = o.order_id;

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
       o.pickup_first, o.empties_picked, o.picked_at,
       (SELECT COALESCE(sum(owned_qty), 0) FROM core.customer_bottle_balance WHERE customer_id = o.customer_id) AS bottles_owned,
       o.source
  FROM core.delivery_order o
  JOIN core.customer c ON c.customer_id = o.customer_id
  JOIN core.customer_account acc ON acc.customer_id = o.customer_id
  LEFT JOIN core.customer_address a ON a.address_id = o.address_id
  LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
  LEFT JOIN core.sale s ON s.sale_id = o.sale_id;

CREATE OR REPLACE FUNCTION api.accept_customer_request(p_user_id INT, p_request_id BIGINT, p_reply TEXT DEFAULT NULL) RETURNS JSONB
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
        UPDATE core.delivery_order SET source = 'APP' WHERE order_id = v_id;
    END IF;

    UPDATE core.customer_request
       SET status = CASE WHEN r.kind = 'REFILL' THEN 'ACCEPTED' ELSE 'DONE' END,
           order_id = v_id, handled_by = p_user_id, handled_at = now(),
           reply = COALESCE(NULLIF(trim(p_reply), ''), CASE WHEN r.kind = 'REFILL' THEN 'Order confirmed' ELSE 'Noted, thank you' END)
     WHERE request_id = p_request_id;
    RETURN jsonb_build_object('request_id', p_request_id, 'order_id', v_id, 'order_no', v_order->>'order_no');
END$$;

CREATE OR REPLACE FUNCTION api.customer_requests(p_user_id INT, p_branch_id INT, p_open_only BOOLEAN DEFAULT TRUE) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.view', 'deliveries.manage']);
    RETURN COALESCE((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.status <> 'NEW', v.request_id DESC)
                       FROM (SELECT * FROM api.v_customer_requests
                              WHERE branch_id = p_branch_id
                                AND (NOT p_open_only OR status = 'NEW')
                              ORDER BY request_id DESC LIMIT 100) v), '[]');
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

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 46 applied.'
