-- @check: SELECT to_regprocedure('api.set_print_layout(integer,text,text)') IS NOT NULL
-- =====================================================================
-- 36_print_layout.sql   (migration - applied by update.bat)
--   Print size for sale receipts and for monthly bills / statements:
--     SMALL_80  small receipt printer (80 mm)
--     SMALL_58  small receipt printer (58 mm)
--     A4        full page
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.company ADD COLUMN receipt_print TEXT NOT NULL DEFAULT 'SMALL_80'
    CHECK (receipt_print IN ('SMALL_80', 'SMALL_58', 'A4'));
ALTER TABLE core.company ADD COLUMN bill_print TEXT NOT NULL DEFAULT 'A4'
    CHECK (bill_print IN ('SMALL_80', 'SMALL_58', 'A4'));

CREATE OR REPLACE FUNCTION api.company_public() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT jsonb_build_object('name', name, 'tagline', tagline, 'has_logo', logo IS NOT NULL,
                              'logo_version', COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0),
                              'theme', theme, 'receipt_print', receipt_print, 'bill_print', bill_print)
      FROM core.company;
$$;

CREATE FUNCTION api.set_print_layout(p_user_id INT, p_receipt TEXT, p_bill TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    UPDATE core.company SET receipt_print = p_receipt, bill_print = p_bill, updated_by = p_user_id;
    RETURN api.company_public();
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Unknown print size' USING ERRCODE = 'WP422';
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 36 applied.'
