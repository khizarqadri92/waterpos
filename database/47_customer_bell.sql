-- @check: SELECT to_regclass('core.customer_notification') IS NOT NULL
-- =====================================================================
-- 47_customer_bell.sql   (migration - applied by update.bat)
--   The customer's own bell in the customer app:
--     request answered, new order taken by the shop, order on the way,
--     delivered (bottles and money), not delivered, cancelled, new monthly bill.
--   Only customers with app access get them.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE TABLE core.customer_notification (
    notification_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id     BIGINT NOT NULL REFERENCES core.customer,
    title           TEXT NOT NULL,
    body            TEXT,
    order_id        BIGINT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_customer_notification ON core.customer_notification (customer_id, notification_id DESC);
ALTER TABLE core.customer_login ADD COLUMN notif_seen BIGINT NOT NULL DEFAULT 0;

-- only for customers who use the app
CREATE FUNCTION core.notify_customer(p_customer_id BIGINT, p_title TEXT, p_body TEXT, p_order_id BIGINT DEFAULT NULL) RETURNS VOID
LANGUAGE sql SET search_path = core, pg_temp AS $$
    INSERT INTO core.customer_notification (customer_id, title, body, order_id)
    SELECT p_customer_id, p_title, p_body, p_order_id
     WHERE EXISTS (SELECT 1 FROM core.customer_login WHERE customer_id = p_customer_id AND is_active);
$$;

CREATE FUNCTION core.customer_notify_order() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_items TEXT := (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                       FROM core.delivery_order_line l JOIN core.product p USING (product_id)
                      WHERE l.order_id = NEW.order_id AND p.kind <> 'SERVICE');
    v_rider TEXT := (SELECT full_name FROM core.app_user WHERE user_id = NEW.rider_user_id);
    v_full  INT; v_empty INT; v_paid NUMERIC; v_bill NUMERIC;
BEGIN
    IF NEW.status = 'ASSIGNED' AND NEW.rider_user_id IS NOT NULL AND NEW.rider_user_id IS DISTINCT FROM OLD.rider_user_id THEN
        PERFORM core.notify_customer(NEW.customer_id, 'Your water is on the way',
            concat_ws(' · ', v_items, 'with ' || v_rider, NEW.order_no), NEW.order_id);
    ELSIF NEW.status = 'DELIVERED' AND OLD.status IS DISTINCT FROM 'DELIVERED' THEN
        SELECT COALESCE(sum(l.qty) FILTER (WHERE p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0), COALESCE(sum(l.empties_returned), 0)
          INTO v_full, v_empty FROM core.sale_line l JOIN core.product p USING (product_id) WHERE l.sale_id = NEW.sale_id;
        SELECT COALESCE(sum(amount), 0) INTO v_paid FROM core.payment WHERE sale_id = NEW.sale_id AND status = 'COMPLETED';
        SELECT grand_total INTO v_bill FROM core.sale WHERE sale_id = NEW.sale_id;
        PERFORM core.notify_customer(NEW.customer_id, 'Delivered. Thank you!',
            concat_ws(' · ', v_full || ' full, ' || (v_empty + COALESCE(NEW.empties_picked, 0)) || ' empty back',
                      'bill ' || core.money_text(v_bill),
                      CASE WHEN v_paid > 0 THEN 'paid ' || core.money_text(v_paid) END,
                      CASE WHEN v_bill - LEAST(NEW.paid_in_advance, v_bill) - v_paid > 0.5
                           THEN core.money_text(v_bill - LEAST(NEW.paid_in_advance, v_bill) - v_paid) || ' on your khata' END), NEW.order_id);
    ELSIF NEW.status = 'FAILED' AND OLD.status IS DISTINCT FROM 'FAILED' THEN
        PERFORM core.notify_customer(NEW.customer_id, 'We could not deliver',
            concat_ws(' · ', NULLIF(NEW.failure_reason, ''), 'the shop will contact you'), NEW.order_id);
    ELSIF NEW.status = 'CANCELLED' AND OLD.status IS DISTINCT FROM 'CANCELLED' THEN
        PERFORM core.notify_customer(NEW.customer_id, 'Order cancelled', concat_ws(' · ', v_items, NULLIF(NEW.failure_reason, '')), NEW.order_id);
    END IF;
    RETURN NULL;
END$$;
CREATE TRIGGER trg_customer_notify_order AFTER UPDATE ON core.delivery_order
    FOR EACH ROW EXECUTE FUNCTION core.customer_notify_order();

-- a new order taken by the shop (counter, phone): told at the end of the save, when its items are in
CREATE FUNCTION core.customer_notify_new_order() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE o core.delivery_order;
BEGIN
    SELECT * INTO o FROM core.delivery_order WHERE order_id = NEW.order_id;
    IF o.source IS DISTINCT FROM 'APP' AND COALESCE(o.notes, '') NOT LIKE 'From the customer app%' THEN
        PERFORM core.notify_customer(o.customer_id, 'New order from the shop',
            concat_ws(' · ', (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                                FROM core.delivery_order_line l JOIN core.product p USING (product_id)
                               WHERE l.order_id = o.order_id AND p.kind <> 'SERVICE'),
                      to_char(o.requested_date, 'DD Mon'), NULLIF(o.time_slot, ''), o.order_no), o.order_id);
    END IF;
    RETURN NULL;
END$$;
CREATE CONSTRAINT TRIGGER trg_customer_notify_new_order AFTER INSERT ON core.delivery_order
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION core.customer_notify_new_order();

CREATE FUNCTION core.customer_notify_request() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    IF NEW.status IS DISTINCT FROM OLD.status AND OLD.status = 'NEW' AND NEW.status IN ('ACCEPTED', 'REJECTED', 'DONE') THEN
        PERFORM core.notify_customer(NEW.customer_id,
            CASE NEW.status WHEN 'ACCEPTED' THEN 'Order confirmed' WHEN 'REJECTED' THEN 'Request not possible' ELSE 'The shop replied' END,
            NEW.reply, NEW.order_id);
    END IF;
    RETURN NULL;
END$$;
CREATE TRIGGER trg_customer_notify_request AFTER UPDATE ON core.customer_request
    FOR EACH ROW EXECUTE FUNCTION core.customer_notify_request();

CREATE FUNCTION core.customer_notify_bill() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    IF NEW.amount_due > 0 THEN
        PERFORM core.notify_customer(NEW.customer_id, 'New monthly bill',
            to_char(NEW.period_from, 'DD Mon') || ' to ' || to_char(NEW.period_to, 'DD Mon') || ' · ' || core.money_text(NEW.amount_due)
            || ' · please pay by ' || to_char(NEW.due_date, 'DD Mon'));
    END IF;
    RETURN NULL;
END$$;
CREATE TRIGGER trg_customer_notify_bill AFTER INSERT ON core.bill
    FOR EACH ROW EXECUTE FUNCTION core.customer_notify_bill();

CREATE FUNCTION api.customer_notifications_read(p_customer_id BIGINT) RETURNS VOID
LANGUAGE sql SECURITY DEFINER SET search_path = core, pg_temp AS $$
    UPDATE core.customer_login
       SET notif_seen = GREATEST(notif_seen, COALESCE((SELECT max(notification_id) FROM core.customer_notification WHERE customer_id = p_customer_id), 0))
     WHERE customer_id = p_customer_id;
$$;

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

REVOKE ALL ON FUNCTION core.notify_customer(BIGINT, TEXT, TEXT, BIGINT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 47 applied.'
