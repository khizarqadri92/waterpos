-- @check: SELECT to_regprocedure('api.notification_detail(integer,bigint)') IS NOT NULL
-- =====================================================================
-- 41_notification_detail.sql   (migration - applied by update.bat)
--   Details behind a notification: when the order was taken, given to the
--   rider and delivered; what was delivered, empties back, money collected
--   (cash / digital / paid at shop / khata); or the bottles collected.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.notification ADD COLUMN return_id BIGINT;

CREATE OR REPLACE FUNCTION core.notify_bottle_return() RETURNS TRIGGER
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE u core.app_user;
BEGIN
    SELECT * INTO u FROM core.app_user WHERE user_id = NEW.created_by;
    IF u.role = 'RIDER' THEN
        INSERT INTO core.notification (branch_id, kind, title, body, customer_id, actor_user_id, return_id)
        VALUES (NEW.branch_id, 'BOTTLES_COLLECTED',
                u.full_name || ' collected ' || NEW.qty || ' bottle' || CASE WHEN NEW.qty = 1 THEN '' ELSE 's' END
                  || ' from ' || (SELECT full_name FROM core.customer WHERE customer_id = NEW.customer_id),
                CASE WHEN NEW.deposit_refunded > 0 THEN core.money_text(NEW.deposit_refunded) || ' deposit back to the account'
                     ELSE 'Bottles were on loan' END || ' · ' || NEW.return_no || ' · unload them from the vehicle',
                NEW.customer_id, NEW.created_by, NEW.return_id);
    END IF;
    RETURN NULL;
END$$;

CREATE FUNCTION api.notification_detail(p_user_id INT, p_notification_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    n   core.notification;
    o   core.delivery_order;
    s   core.sale;
    v_paid NUMERIC := 0;
BEGIN
    SELECT * INTO n FROM core.notification WHERE notification_id = p_notification_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Notification not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, n.branch_id, ARRAY['deliveries.view', 'riders.settle']);

    IF n.order_id IS NOT NULL THEN
        SELECT * INTO o FROM core.delivery_order WHERE order_id = n.order_id;
        SELECT * INTO s FROM core.sale WHERE sale_id = o.sale_id;
        SELECT COALESCE(sum(amount), 0) INTO v_paid FROM core.payment WHERE sale_id = s.sale_id AND status = 'COMPLETED';
    END IF;

    RETURN jsonb_build_object(
        'id', n.notification_id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'at', n.created_at,
        'rider', (SELECT full_name FROM core.app_user WHERE user_id = COALESCE(o.rider_user_id, n.actor_user_id)),
        'customer', (SELECT jsonb_build_object('name', c.full_name, 'phone', c.phone, 'code', c.code,
                            'balance', COALESCE((SELECT account_balance FROM api.v_customer_overview v WHERE v.customer_id = c.customer_id), 0),
                            'bottles_held', COALESCE((SELECT sum(qty_held) FROM core.customer_bottle_balance b WHERE b.customer_id = c.customer_id), 0))
                       FROM core.customer c WHERE c.customer_id = n.customer_id),
        'order', CASE WHEN o.order_id IS NULL THEN NULL ELSE jsonb_build_object(
            'order_no', o.order_no, 'status', o.status, 'plan', o.payment_plan, 'reason', o.failure_reason, 'notes', o.notes,
            'address', (SELECT label || ': ' || concat_ws(', ', address_line, area, landmark) FROM core.customer_address WHERE address_id = o.address_id),
            'requested_date', o.requested_date, 'time_slot', o.time_slot,
            'ordered_at', o.created_at, 'ordered_by', (SELECT full_name FROM core.app_user WHERE user_id = o.created_by),
            'assigned_at', o.assigned_at, 'delivered_at', o.delivered_at,
            'picked_at', o.picked_at, 'empties_picked', o.empties_picked,
            'items', (SELECT jsonb_agg(jsonb_build_object('product', p.name, 'qty', l.qty, 'expected_empties', l.expected_empties) ORDER BY l.line_no)
                        FROM core.delivery_order_line l JOIN core.product p USING (product_id) WHERE l.order_id = o.order_id AND p.kind <> 'SERVICE')) END,
        'sale', CASE WHEN s.sale_id IS NULL THEN NULL ELSE jsonb_build_object(
            'invoice_no', s.invoice_no, 'total', s.grand_total,
            'lines', (SELECT jsonb_agg(jsonb_build_object('product', p.name, 'kind', p.kind, 'qty', l.qty,
                                                           'empties', l.empties_returned, 'amount', l.line_amount) ORDER BY l.line_no)
                        FROM core.sale_line l JOIN core.product p USING (product_id) WHERE l.sale_id = s.sale_id),
            'payments', (SELECT COALESCE(jsonb_agg(jsonb_build_object('method', method, 'amount', amount, 'reference', reference,
                                                                       'at', received_at) ORDER BY payment_id), '[]')
                           FROM core.payment WHERE sale_id = s.sale_id AND status = 'COMPLETED'),
            'paid_at_counter', LEAST(o.paid_in_advance, s.grand_total),
            'on_khata', GREATEST(s.grand_total - LEAST(o.paid_in_advance, s.grand_total) - v_paid, 0)) END,
        'return', (SELECT jsonb_build_object('return_no', r.return_no, 'qty', r.qty, 'deposit_back', r.deposit_refunded,
                                             'at', r.created_at, 'notes', r.notes)
                     FROM core.bottle_return r WHERE r.return_id = n.return_id));
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 41 applied.'
