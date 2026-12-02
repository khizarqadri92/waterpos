-- @check: SELECT pg_get_constraintdef(oid) LIKE '%RIDER%' FROM pg_constraint WHERE conname = 'app_download_kind_check'
-- =====================================================================
-- 51_rider_app_download.sql   (migration - applied by update.bat)
--   The rider app is now its own Android app: a third download
--   (/download/water-pos-rider.apk) beside the staff and customer apps.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.app_download DROP CONSTRAINT app_download_kind_check;
ALTER TABLE core.app_download ADD CONSTRAINT app_download_kind_check CHECK (kind IN ('STAFF', 'CUSTOMER', 'RIDER'));

CREATE OR REPLACE FUNCTION api.set_app_download(p_user_id INT, p_kind TEXT, p_filename TEXT, p_data BYTEA, p_version TEXT,
                                     p_package TEXT, p_fingerprints TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    IF p_kind NOT IN ('STAFF', 'CUSTOMER', 'RIDER') THEN RAISE EXCEPTION 'Unknown app' USING ERRCODE = 'WP422'; END IF;
    IF p_package IS NOT NULL AND p_package !~ '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$' THEN
        RAISE EXCEPTION 'The package name looks wrong (e.g. pk.waterpos.staff)' USING ERRCODE = 'WP422';
    END IF;
    IF p_data IS NULL THEN
        UPDATE core.app_download SET version = COALESCE(NULLIF(trim(p_version), ''), version),
               package_name = NULLIF(trim(p_package), ''), fingerprints = NULLIF(trim(p_fingerprints), ''),
               uploaded_by = p_user_id
         WHERE kind = p_kind;
        IF NOT FOUND THEN RAISE EXCEPTION 'Upload the .apk file first' USING ERRCODE = 'WP422'; END IF;
    ELSE
        INSERT INTO core.app_download (kind, filename, data, size_bytes, version, package_name, fingerprints, uploaded_by)
        VALUES (p_kind, p_filename, p_data, length(p_data), NULLIF(trim(p_version), ''), NULLIF(trim(p_package), ''),
                NULLIF(trim(p_fingerprints), ''), p_user_id)
        ON CONFLICT (kind) DO UPDATE SET filename = EXCLUDED.filename, data = EXCLUDED.data, size_bytes = EXCLUDED.size_bytes,
               version = EXCLUDED.version, package_name = COALESCE(EXCLUDED.package_name, core.app_download.package_name),
               fingerprints = COALESCE(EXCLUDED.fingerprints, core.app_download.fingerprints),
               uploaded_by = EXCLUDED.uploaded_by, uploaded_at = now();
    END IF;
    RETURN api.app_downloads();
END$$;

-- order on the download page: customers, riders, staff
CREATE OR REPLACE FUNCTION api.app_downloads() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', kind, 'version', version, 'size_bytes', size_bytes,
                                                 'uploaded_at', uploaded_at, 'package_name', package_name,
                                                 'has_fingerprint', fingerprints IS NOT NULL)
                              ORDER BY array_position(ARRAY['CUSTOMER', 'RIDER', 'STAFF'], kind)), '[]')
      FROM core.app_download;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 51 applied.'
