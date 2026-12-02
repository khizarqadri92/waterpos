-- @check: SELECT to_regclass('core.notification') IS NOT NULL
-- =====================================================================
-- 40_notifications.sql   (migration - applied by update.bat)
--   Notifications for owners and managers when a rider:
--     * marks an order delivered (bottles and money)
--     * could not deliver
--     * picks up empties first (collect-refill-deliver)
--     * collects the shop's bottles from a customer
--   Each person has their own "read up to" mark per branch.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE TABLE core.notification (
    notification_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id       INT NOT NULL REFERENCES core.branch,
    kind            TEXT NOT NULL CHECK (kind IN ('DELIVERED', 'NOT_DELIVERED', 'EMPTIES_PICKED', 'BOTTLES_COLLECTED')),
    title           TEXT NOT NULL,
    body            TEXT,
    order_id        BIGINT,
    customer_id     BIGINT,
    actor_user_id   INT REFERENCES core.app_user,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_notification_branch ON core.notification (branch_id, notification_id DESC);

CREATE TABLE core.notification_seen (
    user_id     INT NOT NULL REFERENCES core.app_user,
    branch_id   INT NOT NULL REFERENCES core.branch,
    last_seen   BIGINT NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, branch_id)
);

CREATE FUNCTION core.money_text(p NUMERIC) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$ SELECT 'Rs ' || to_char(round(p), 'FM999,999,999') $$;

-- orders: delivered / not delivered / empties picked up
CREATE FUNCTION core.notify_delivery() RETURNS TRIGGER
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_rider TEXT;
    v_cust  TEXT;
    v_full  INT;
    v_empty INT;
    v_cash  NUMERIC;
    v_dig   NUMERIC;
    v_bill  NUMERIC;
    v_money TEXT;
BEGIN
    SELECT full_name INTO v_rider FROM core.app_user WHERE user_id = COALESCE(NEW.picked_by, NEW.rider_user_id);
    SELECT full_name INTO v_cust FROM core.customer WHERE customer_id = NEW.customer_id;

    IF NEW.status = 'DELIVERED' AND OLD.status IS DISTINCT FROM 'DELIVERED' THEN
        SELECT COALESCE(sum(l.qty) FILTER (WHERE p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0),
               COALESCE(sum(l.empties_returned), 0) + COALESCE(NEW.empties_picked, 0)
          INTO v_full, v_empty
          FROM core.sale_line l JOIN core.product p USING (product_id) WHERE l.sale_id = NEW.sale_id;
        SELECT COALESCE(sum(amount) FILTER (WHERE method = 'CASH'), 0), COALESCE(sum(amount) FILTER (WHERE method <> 'CASH'), 0)
          INTO v_cash, v_dig FROM core.payment WHERE sale_id = NEW.sale_id AND status = 'COMPLETED';
        SELECT grand_total INTO v_bill FROM core.sale WHERE sale_id = NEW.sale_id;
        v_money := concat_ws(' + ',
            CASE WHEN v_cash > 0 THEN core.money_text(v_cash) || ' cash' END,
            CASE WHEN v_dig > 0 THEN core.money_text(v_dig) || ' digital' END);
        IF v_money = '' THEN
            v_money := CASE WHEN NEW.paid_in_advance >= v_bill THEN 'paid at the shop' ELSE core.money_text(v_bill - NEW.paid_in_advance) || ' on khata' END;
        END IF;
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, actor_user_id)
        VALUES (NEW.branch_id, 'DELIVERED',
                COALESCE(v_rider, 'Rider') || ' delivered to ' || v_cust,
                v_full || ' full out, ' || v_empty || ' empt' || CASE WHEN v_empty = 1 THEN 'y' ELSE 'ies' END || ' back · ' || v_money
                  || ' · ' || NEW.order_no,
                NEW.order_id, NEW.customer_id, NEW.rider_user_id);
    ELSIF NEW.status = 'FAILED' AND OLD.status IS DISTINCT FROM 'FAILED' THEN
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, actor_user_id)
        VALUES (NEW.branch_id, 'NOT_DELIVERED', COALESCE(v_rider, 'Rider') || ' could not deliver to ' || v_cust,
                COALESCE(NULLIF(NEW.failure_reason, ''), 'No reason given') || ' · ' || NEW.order_no,
                NEW.order_id, NEW.customer_id, NEW.rider_user_id);
    ELSIF COALESCE(NEW.empties_picked, 0) > 0 AND COALESCE(OLD.empties_picked, 0) = 0 THEN
        INSERT INTO core.notification (branch_id, kind, title, body, order_id, customer_id, actor_user_id)
        VALUES (NEW.branch_id, 'EMPTIES_PICKED',
                COALESCE(v_rider, 'Someone') || ' picked up ' || NEW.empties_picked || ' empt' || CASE WHEN NEW.empties_picked = 1 THEN 'y' ELSE 'ies' END || ' from ' || v_cust,
                'Refill and send · ' || NEW.order_no, NEW.order_id, NEW.customer_id, NEW.picked_by);
    END IF;
    RETURN NULL;
END$$;
CREATE TRIGGER trg_notify_delivery AFTER UPDATE ON core.delivery_order
    FOR EACH ROW EXECUTE FUNCTION core.notify_delivery();

-- bottles collected by a rider outside a delivery
CREATE FUNCTION core.notify_bottle_return() RETURNS TRIGGER
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE u core.app_user;
BEGIN
    SELECT * INTO u FROM core.app_user WHERE user_id = NEW.created_by;
    IF u.role = 'RIDER' THEN
        INSERT INTO core.notification (branch_id, kind, title, body, customer_id, actor_user_id)
        VALUES (NEW.branch_id, 'BOTTLES_COLLECTED',
                u.full_name || ' collected ' || NEW.qty || ' bottle' || CASE WHEN NEW.qty = 1 THEN '' ELSE 's' END
                  || ' from ' || (SELECT full_name FROM core.customer WHERE customer_id = NEW.customer_id),
                CASE WHEN NEW.deposit_refunded > 0 THEN core.money_text(NEW.deposit_refunded) || ' deposit back to the account'
                     ELSE 'Bottles were on loan' END || ' · ' || NEW.return_no || ' · unload them from the vehicle',
                NEW.customer_id, NEW.created_by);
    END IF;
    RETURN NULL;
END$$;
CREATE TRIGGER trg_notify_bottle_return AFTER INSERT ON core.bottle_return
    FOR EACH ROW EXECUTE FUNCTION core.notify_bottle_return();

-- the list for owners / managers (newest first) and the unread count
CREATE FUNCTION api.notifications(p_user_id INT, p_branch_id INT, p_limit INT DEFAULT 30) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_seen BIGINT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.view', 'riders.settle']);
    SELECT last_seen INTO v_seen FROM core.notification_seen WHERE user_id = p_user_id AND branch_id = p_branch_id;
    v_seen := COALESCE(v_seen, 0);
    RETURN jsonb_build_object(
        'unread', (SELECT count(*) FROM core.notification WHERE branch_id = p_branch_id AND notification_id > v_seen
                      AND created_at > now() - interval '14 days'),
        'last_seen', v_seen,
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', notification_id, 'kind', kind, 'title', title, 'body', body,
                                   'order_id', order_id, 'customer_id', customer_id, 'at', created_at,
                                   'unread', notification_id > v_seen) ORDER BY notification_id DESC)
                             FROM (SELECT * FROM core.notification WHERE branch_id = p_branch_id
                                    ORDER BY notification_id DESC LIMIT LEAST(GREATEST(p_limit, 1), 100)) n), '[]'));
END$$;

CREATE FUNCTION api.mark_notifications_read(p_user_id INT, p_branch_id INT, p_up_to BIGINT DEFAULT NULL) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.view', 'riders.settle']);
    INSERT INTO core.notification_seen (user_id, branch_id, last_seen)
    VALUES (p_user_id, p_branch_id, COALESCE(p_up_to, (SELECT max(notification_id) FROM core.notification WHERE branch_id = p_branch_id), 0))
    ON CONFLICT (user_id, branch_id) DO UPDATE SET last_seen = GREATEST(core.notification_seen.last_seen, EXCLUDED.last_seen);
END$$;

REVOKE ALL ON FUNCTION core.money_text(NUMERIC) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 40 applied.'
