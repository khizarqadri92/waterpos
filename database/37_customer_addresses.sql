-- @check: SELECT to_regprocedure('api.save_customer_address(integer,bigint,bigint,text,text,text,text,numeric,numeric,boolean)') IS NOT NULL
-- =====================================================================
-- 37_customer_addresses.sql   (migration - applied by update.bat)
--   A customer can have several delivery addresses (Home, Office, Shop...).
--   One is the default; an order uses the default unless another is chosen.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE VIEW api.v_customer_addresses AS
SELECT a.address_id, a.customer_id, c.branch_id, a.label, a.address_line, a.area, a.landmark,
       a.latitude, a.longitude, a.is_default, a.created_at
  FROM core.customer_address a JOIN core.customer c USING (customer_id);

CREATE FUNCTION core.customer_for_staff(p_user_id INT, p_customer_id BIGINT, p_perms TEXT[]) RETURNS core.customer
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
DECLARE c core.customer;
BEGIN
    SELECT * INTO c FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, c.branch_id, p_perms);
    RETURN c;
END$$;

CREATE FUNCTION api.customer_addresses(p_user_id INT, p_customer_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.customer_for_staff(p_user_id, p_customer_id, ARRAY['customers.view', 'deliveries.manage', 'sales.create']);
    RETURN COALESCE((SELECT jsonb_agg(to_jsonb(a) - 'branch_id' ORDER BY a.is_default DESC, a.address_id)
                       FROM api.v_customer_addresses a WHERE a.customer_id = p_customer_id), '[]');
END$$;

-- Add (p_address_id NULL) or change an address. The first address is always the default.
CREATE FUNCTION api.save_customer_address(
    p_user_id INT, p_customer_id BIGINT, p_address_id BIGINT, p_label TEXT, p_address_line TEXT,
    p_area TEXT DEFAULT NULL, p_landmark TEXT DEFAULT NULL, p_latitude NUMERIC DEFAULT NULL, p_longitude NUMERIC DEFAULT NULL,
    p_make_default BOOLEAN DEFAULT FALSE
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_id    BIGINT := p_address_id;
    v_first BOOLEAN;
BEGIN
    PERFORM core.customer_for_staff(p_user_id, p_customer_id, ARRAY['customers.edit', 'customers.create', 'deliveries.manage']);
    IF COALESCE(trim(p_address_line), '') = '' THEN RAISE EXCEPTION 'Enter the address' USING ERRCODE = 'WP422'; END IF;
    PERFORM 1 FROM core.customer_address WHERE customer_id = p_customer_id FOR UPDATE;
    v_first := NOT EXISTS (SELECT 1 FROM core.customer_address WHERE customer_id = p_customer_id AND address_id IS DISTINCT FROM p_address_id);

    IF p_make_default OR v_first THEN
        UPDATE core.customer_address SET is_default = FALSE WHERE customer_id = p_customer_id AND is_default;
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO core.customer_address (customer_id, label, address_line, area, landmark, latitude, longitude, is_default)
        VALUES (p_customer_id, COALESCE(NULLIF(trim(p_label), ''), 'Home'), trim(p_address_line), NULLIF(trim(p_area), ''),
                NULLIF(trim(p_landmark), ''), p_latitude, p_longitude, p_make_default OR v_first)
        RETURNING address_id INTO v_id;
    ELSE
        UPDATE core.customer_address
           SET label = COALESCE(NULLIF(trim(p_label), ''), label), address_line = trim(p_address_line),
               area = NULLIF(trim(p_area), ''), landmark = NULLIF(trim(p_landmark), ''),
               latitude = p_latitude, longitude = p_longitude,
               is_default = is_default OR p_make_default OR v_first
         WHERE address_id = v_id AND customer_id = p_customer_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Address not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN jsonb_build_object('addresses', api.customer_addresses(p_user_id, p_customer_id), 'saved_address_id', v_id);
END$$;

CREATE FUNCTION api.set_default_address(p_user_id INT, p_address_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_cust BIGINT;
BEGIN
    SELECT customer_id INTO v_cust FROM core.customer_address WHERE address_id = p_address_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Address not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.customer_for_staff(p_user_id, v_cust, ARRAY['customers.edit', 'deliveries.manage']);
    UPDATE core.customer_address SET is_default = FALSE WHERE customer_id = v_cust AND is_default;
    UPDATE core.customer_address SET is_default = TRUE WHERE address_id = p_address_id;
    RETURN api.customer_addresses(p_user_id, v_cust);
END$$;

-- Remove an address. Open orders that used it go to the default address; past orders keep it.
CREATE FUNCTION api.delete_customer_address(p_user_id INT, p_address_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    a core.customer_address;
    v_new BIGINT;
BEGIN
    SELECT * INTO a FROM core.customer_address WHERE address_id = p_address_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Address not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.customer_for_staff(p_user_id, a.customer_id, ARRAY['customers.edit']);
    IF (SELECT count(*) FROM core.customer_address WHERE customer_id = a.customer_id) = 1 THEN
        RAISE EXCEPTION 'This is the only address. Change it instead of removing it.' USING ERRCODE = 'WP409';
    END IF;
    SELECT address_id INTO v_new FROM core.customer_address
     WHERE customer_id = a.customer_id AND address_id <> p_address_id
     ORDER BY is_default DESC, address_id LIMIT 1;
    UPDATE core.delivery_order SET address_id = v_new WHERE address_id = p_address_id AND status IN ('PENDING', 'ASSIGNED');
    UPDATE core.recurring_order SET address_id = NULL WHERE address_id = p_address_id;
    IF EXISTS (SELECT 1 FROM core.delivery_order WHERE address_id = p_address_id) THEN
        -- used by past deliveries: keep the row for history, just hide it from the list
        RAISE EXCEPTION 'This address was used for past deliveries and cannot be removed. Make another address the default instead.'
              USING ERRCODE = 'WP409';
    END IF;
    DELETE FROM core.customer_address WHERE address_id = p_address_id;
    IF a.is_default THEN UPDATE core.customer_address SET is_default = TRUE WHERE address_id = v_new; END IF;
    RETURN api.customer_addresses(p_user_id, a.customer_id);
END$$;

-- Deliver an open order to another of the customer's addresses
CREATE FUNCTION api.set_delivery_order_address(p_user_id INT, p_order_id BIGINT, p_address_id BIGINT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    SELECT * INTO v FROM core.delivery_order WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v.branch_id, ARRAY['deliveries.manage']);
    IF v.status NOT IN ('PENDING', 'ASSIGNED') THEN RAISE EXCEPTION 'Order % is closed', v.order_no USING ERRCODE = 'WP409'; END IF;
    IF NOT EXISTS (SELECT 1 FROM core.customer_address WHERE address_id = p_address_id AND customer_id = v.customer_id) THEN
        RAISE EXCEPTION 'That address belongs to another customer' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order SET address_id = p_address_id WHERE order_id = p_order_id;
END$$;

REVOKE ALL ON FUNCTION core.customer_for_staff(INT, BIGINT, TEXT[]) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 37 applied.'
