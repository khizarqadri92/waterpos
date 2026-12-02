-- @check: SELECT to_regprocedure('api.customer_update_profile(bigint,jsonb)') IS NOT NULL
-- =====================================================================
-- 50_customer_profile.sql   (migration - applied by update.bat)
--   Customer app > Settings > My profile: the customer can change the name
--   the shop sees, a second phone number and the home (default) address.
--   The mobile number itself stays as the shop set it (it is the sign-in).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.customer_profile(p_customer_id BIGINT) RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT jsonb_build_object('full_name', c.full_name, 'phone', c.phone, 'alt_phone', c.alt_phone, 'code', c.code,
                              'address_line', a.address_line, 'area', a.area, 'landmark', a.landmark)
      FROM core.customer c
      LEFT JOIN core.customer_address a ON a.customer_id = c.customer_id AND a.is_default
     WHERE c.customer_id = p_customer_id;
$$;

CREATE FUNCTION api.customer_update_profile(p_customer_id BIGINT, p JSONB) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_name TEXT := NULLIF(trim(p->>'full_name'), '');
    v_alt  TEXT := NULLIF(regexp_replace(COALESCE(p->>'alt_phone', ''), '[^0-9+]', '', 'g'), '');
    v_addr TEXT := NULLIF(trim(p->>'address_line'), '');
BEGIN
    IF NOT EXISTS (SELECT 1 FROM core.customer_login WHERE customer_id = p_customer_id AND is_active) THEN
        RAISE EXCEPTION 'App access is off. Please contact the shop.' USING ERRCODE = 'WP401';
    END IF;
    IF v_name IS NULL OR length(v_name) < 2 THEN RAISE EXCEPTION 'Type your name' USING ERRCODE = 'WP422'; END IF;
    IF v_alt IS NOT NULL AND v_alt !~ '^[0-9+]{7,15}$' THEN RAISE EXCEPTION 'The second phone number looks wrong' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.customer SET full_name = left(v_name, 80), alt_phone = v_alt, updated_at = now() WHERE customer_id = p_customer_id;
    IF v_addr IS NOT NULL THEN
        UPDATE core.customer_address
           SET address_line = left(v_addr, 200), area = left(NULLIF(trim(p->>'area'), ''), 80), landmark = left(NULLIF(trim(p->>'landmark'), ''), 120)
         WHERE customer_id = p_customer_id AND is_default;
        IF NOT FOUND THEN
            INSERT INTO core.customer_address (customer_id, label, address_line, area, landmark, is_default)
            VALUES (p_customer_id, 'Home', left(v_addr, 200), left(NULLIF(trim(p->>'area'), ''), 80), left(NULLIF(trim(p->>'landmark'), ''), 120), TRUE);
        END IF;
    END IF;
    RETURN api.customer_profile(p_customer_id);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 50 applied.'
