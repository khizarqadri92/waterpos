-- @check: SELECT to_regprocedure('api.my_notifications(integer,integer,integer)') IS NOT NULL
-- =====================================================================
-- 42_rider_notifications.sql   (migration - applied by update.bat)
--   Notifications for the rider himself (his bell in the rider app):
--     NEW_ORDER        an order was given to him
--     ORDER_TAKEN_BACK an order was taken back from him
--     ORDER_CANCELLED  one of his orders was cancelled
--     ADDRESS_CHANGED  the address of one of his orders changed
--     MESSAGE          a message from the shop (manager / owner)
--   Manager notifications (target_user_id NULL) are unchanged.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.notification ADD COLUMN target_user_id INT REFERENCES core.app_user;
ALTER TABLE core.notification DROP CONSTRAINT notification_kind_check;
ALTER TABLE core.notification ADD CONSTRAINT notification_kind_check CHECK (kind IN
    ('DELIVERED', 'NOT_DELIVERED', 'EMPTIES_PICKED', 'BOTTLES_COLLECTED',
     'NEW_ORDER', 'ORDER_TAKEN_BACK', 'ORDER_CANCELLED', 'ADDRESS_CHANGED', 'MESSAGE'));
CREATE INDEX ix_notification_target ON core.notification (target_user_id, notification_id DESC) WHERE target_user_id IS NOT NULL;

CREATE OR REPLACE FUNCTION api.notifications(p_user_id INT, p_branch_id INT, p_limit INT DEFAULT 30) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_seen BIGINT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.view', 'riders.settle']);
    SELECT last_seen INTO v_seen FROM core.notification_seen WHERE user_id = p_user_id AND branch_id = p_branch_id;
    v_seen := COALESCE(v_seen, 0);
    RETURN jsonb_build_object(
        'unread', (SELECT count(*) FROM core.notification WHERE branch_id = p_branch_id AND target_user_id IS NULL AND notification_id > v_seen
                      AND created_at > now() - interval '14 days'),
        'last_seen', v_seen,
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', notification_id, 'kind', kind, 'title', title, 'body', body,
                                   'order_id', order_id, 'customer_id', customer_id, 'at', created_at,
                                   'unread', notification_id > v_seen) ORDER BY notification_id DESC)
                             FROM (SELECT * FROM core.notification WHERE branch_id = p_branch_id AND target_user_id IS NULL
                                    ORDER BY notification_id DESC LIMIT LEAST(GREATEST(p_limit, 1), 100)) n), '[]'));
END$$;

CREATE FUNCTION core.notify_rider() RETURNS TRIGGER
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_cust  TEXT := (SELECT full_name FROM core.customer WHERE customer_id = NEW.customer_id);
    v_items TEXT := (SELECT string_agg(l.qty || ' × ' || p.name, ', ' ORDER BY l.line_no)
                       FROM core.delivery_order_line l JOIN core.product p USING (product_id)
                      WHERE l.order_id = NEW.order_id AND p.kind <> 'SERVICE');
    v_addr  TEXT := (SELECT concat_ws(', ', address_line, area) FROM core.customer_address WHERE address_id = NEW.address_id);
BEGIN
    -- given to a rider
    IF NEW.rider_user_id IS NOT NULL AND NEW.rider_user_id IS DISTINCT FROM OLD.rider_user_id AND NEW.status = 'ASSIGNED' THEN
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, target_user_id)
        VALUES (NEW.branch_id, 'NEW_ORDER',
                CASE WHEN NEW.pickup_first AND NEW.empties_picked = 0 THEN 'Collect empties: ' ELSE 'New order: ' END || v_cust,
                concat_ws(' · ', v_items, NULLIF(NEW.time_slot, ''), v_addr), NEW.order_id, NEW.customer_id, NEW.rider_user_id);
    END IF;
    -- taken back from a rider (not when he picked up the empties himself)
    IF OLD.rider_user_id IS NOT NULL AND NEW.rider_user_id IS DISTINCT FROM OLD.rider_user_id
       AND NEW.status IN ('PENDING', 'ASSIGNED') AND COALESCE(NEW.empties_picked, 0) = COALESCE(OLD.empties_picked, 0) THEN
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, target_user_id)
        VALUES (NEW.branch_id, 'ORDER_TAKEN_BACK', 'Order taken back: ' || v_cust,
                concat_ws(' · ', v_items, NEW.order_no, 'Do not deliver it'), NEW.order_id, NEW.customer_id, OLD.rider_user_id);
    END IF;
    IF NEW.status = 'CANCELLED' AND OLD.status IS DISTINCT FROM 'CANCELLED' AND OLD.rider_user_id IS NOT NULL THEN
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, target_user_id)
        VALUES (NEW.branch_id, 'ORDER_CANCELLED', 'Order cancelled: ' || v_cust,
                concat_ws(' · ', NULLIF(NEW.failure_reason, ''), NEW.order_no, 'Do not deliver it'), NEW.order_id, NEW.customer_id, OLD.rider_user_id);
    END IF;
    IF NEW.address_id IS DISTINCT FROM OLD.address_id AND NEW.rider_user_id IS NOT NULL AND NEW.status = 'ASSIGNED'
       AND NEW.rider_user_id = OLD.rider_user_id THEN
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, target_user_id)
        VALUES (NEW.branch_id, 'ADDRESS_CHANGED', 'New address for ' || v_cust,
                concat_ws(' · ', v_addr, NEW.order_no), NEW.order_id, NEW.customer_id, NEW.rider_user_id);
    END IF;
    RETURN NULL;
END$$;
CREATE TRIGGER trg_notify_rider AFTER UPDATE ON core.delivery_order
    FOR EACH ROW EXECUTE FUNCTION core.notify_rider();

-- a message from the shop to a rider
CREATE FUNCTION api.send_rider_message(p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_text TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    u    core.app_user;
    v_id BIGINT;
BEGIN
    u := core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.manage', 'riders.settle']);
    PERFORM core.rider_location(p_rider_user_id, p_branch_id);              -- must be a rider of this branch
    IF length(trim(COALESCE(p_text, ''))) < 1 THEN RAISE EXCEPTION 'Type a message' USING ERRCODE = 'WP422'; END IF;
    INSERT INTO core.notification (branch_id, kind, title, body, actor_user_id, target_user_id)
    VALUES (p_branch_id, 'MESSAGE', 'Message from ' || (SELECT full_name FROM core.app_user WHERE user_id = p_user_id),
            left(trim(p_text), 500), p_user_id, p_rider_user_id)
    RETURNING notification_id INTO v_id;
    RETURN jsonb_build_object('id', v_id);
END$$;

-- the rider's own list
CREATE FUNCTION api.my_notifications(p_user_id INT, p_branch_id INT, p_limit INT DEFAULT 30) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_seen BIGINT;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    SELECT last_seen INTO v_seen FROM core.notification_seen WHERE user_id = p_user_id AND branch_id = p_branch_id;
    v_seen := COALESCE(v_seen, 0);
    RETURN jsonb_build_object(
        'unread', (SELECT count(*) FROM core.notification WHERE target_user_id = p_user_id AND branch_id = p_branch_id
                      AND notification_id > v_seen AND created_at > now() - interval '14 days'),
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', notification_id, 'kind', kind, 'title', title, 'body', body,
                                   'order_id', order_id, 'at', created_at, 'unread', notification_id > v_seen) ORDER BY notification_id DESC)
                             FROM (SELECT * FROM core.notification WHERE target_user_id = p_user_id AND branch_id = p_branch_id
                                    ORDER BY notification_id DESC LIMIT LEAST(GREATEST(p_limit, 1), 100)) n), '[]'));
END$$;

CREATE FUNCTION api.mark_my_notifications_read(p_user_id INT, p_branch_id INT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    INSERT INTO core.notification_seen (user_id, branch_id, last_seen)
    VALUES (p_user_id, p_branch_id, COALESCE((SELECT max(notification_id) FROM core.notification
                                               WHERE target_user_id = p_user_id AND branch_id = p_branch_id), 0))
    ON CONFLICT (user_id, branch_id) DO UPDATE SET last_seen = GREATEST(core.notification_seen.last_seen, EXCLUDED.last_seen);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 42 applied.'
