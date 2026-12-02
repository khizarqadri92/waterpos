-- @check: SELECT to_regclass('core.app_download') IS NOT NULL
-- =====================================================================
-- 49_app_downloads.sql   (migration - applied by update.bat)
--   Android apps (.apk) offered for download from the shop's own pages,
--   without the Play Store:
--     STAFF     Water POS: owner, manager, cashier, rider
--     CUSTOMER  My Water: the shop's customers
--   The owner uploads each .apk in Settings; anyone can download it from
--   /download/water-pos.apk and /download/my-water.apk . The package name and
--   signing fingerprint let the app open full screen (/.well-known/assetlinks.json).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE TABLE core.app_download (
    kind          TEXT PRIMARY KEY CHECK (kind IN ('STAFF', 'CUSTOMER')),
    filename      TEXT NOT NULL,
    data          BYTEA NOT NULL,
    size_bytes    INT NOT NULL,
    version       TEXT,
    package_name  TEXT,
    fingerprints  TEXT,
    uploaded_by   INT REFERENCES core.app_user,
    uploaded_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE FUNCTION api.set_app_download(p_user_id INT, p_kind TEXT, p_filename TEXT, p_data BYTEA, p_version TEXT,
                                     p_package TEXT, p_fingerprints TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    IF p_kind NOT IN ('STAFF', 'CUSTOMER') THEN RAISE EXCEPTION 'Unknown app' USING ERRCODE = 'WP422'; END IF;
    IF p_package IS NOT NULL AND p_package !~ '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$' THEN
        RAISE EXCEPTION 'The package name looks wrong (e.g. pk.waterpos.app)' USING ERRCODE = 'WP422';
    END IF;
    IF p_data IS NULL THEN
        -- only the details change (version, package, fingerprint)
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

CREATE FUNCTION api.remove_app_download(p_user_id INT, p_kind TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    DELETE FROM core.app_download WHERE kind = p_kind;
    RETURN api.app_downloads();
END$$;

-- public list (no sign-in): what can be downloaded
CREATE FUNCTION api.app_downloads() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('kind', kind, 'version', version, 'size_bytes', size_bytes,
                                                 'uploaded_at', uploaded_at, 'package_name', package_name,
                                                 'has_fingerprint', fingerprints IS NOT NULL) ORDER BY kind DESC), '[]')
      FROM core.app_download;
$$;

CREATE FUNCTION api.app_download_file(p_kind TEXT) RETURNS TABLE (filename TEXT, data BYTEA, size_bytes INT, uploaded_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT filename, data, size_bytes, uploaded_at FROM core.app_download WHERE kind = p_kind;
$$;

CREATE FUNCTION api.app_links() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('package', package_name, 'fingerprints', fingerprints)), '[]')
      FROM core.app_download WHERE package_name IS NOT NULL AND fingerprints IS NOT NULL;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 49 applied.'
