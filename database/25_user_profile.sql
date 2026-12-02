-- @check: SELECT to_regprocedure('api.update_my_profile(integer,text,text,text)') IS NOT NULL
-- =====================================================================
-- 25_user_profile.sql   (migration - applied by update.bat)
--   Everyone can update their own profile: name, phone, email and photo.
--   Photos are served at /public/avatars/<random key> so the sign-in tiles
--   can show them; the key changes on every upload.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.app_user ADD COLUMN email TEXT;
ALTER TABLE core.app_user ADD COLUMN photo BYTEA CHECK (photo IS NULL OR octet_length(photo) <= 524288);
ALTER TABLE core.app_user ADD COLUMN photo_mime TEXT CHECK (photo_mime IN ('image/png', 'image/jpeg', 'image/webp'));
ALTER TABLE core.app_user ADD COLUMN photo_key TEXT UNIQUE;

CREATE OR REPLACE FUNCTION api.my_access(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_user core.app_user;
BEGIN
    v_user := core.authorize(p_user_id, NULL);
    RETURN jsonb_build_object(
        'user_id', v_user.user_id, 'full_name', v_user.full_name, 'role', v_user.role,
        'is_superadmin', v_user.role = 'OWNER',
        'profile_name', CASE WHEN v_user.role = 'OWNER' THEN 'Super admin'
                             ELSE (SELECT name FROM core.access_profile WHERE profile_id = v_user.profile_id) END,
        'permissions', to_jsonb(core.user_permissions(p_user_id)),
        'photo_key', v_user.photo_key, 'email', v_user.email, 'phone', v_user.phone,
        'branches', (SELECT COALESCE(jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'code', b.code, 'name', b.name)
                              ORDER BY b.name), '[]')
                       FROM core.branch b
                      WHERE b.is_active
                        AND (v_user.role = 'OWNER' OR b.branch_id IN
                             (SELECT branch_id FROM core.user_branch WHERE user_id = v_user.user_id))));
END$$;

CREATE OR REPLACE VIEW api.v_users AS
SELECT u.user_id, u.username, u.full_name, u.phone, u.role, u.is_active, u.default_branch_id,
       COALESCE(array_agg(ub.branch_id ORDER BY ub.branch_id) FILTER (WHERE ub.branch_id IS NOT NULL), '{}') AS branch_ids,
       COALESCE(string_agg(b.name, ', ' ORDER BY b.name), '') AS branch_names,
       EXISTS (SELECT 1 FROM core.stock_location l WHERE l.rider_user_id = u.user_id AND l.is_active) AS has_vehicle,
       u.created_at, u.updated_at,
       CASE WHEN u.role = 'OWNER' THEN 'Super admin'
            ELSE (SELECT name FROM core.access_profile p WHERE p.profile_id = u.profile_id) END AS profile_name,
       EXISTS (SELECT 1 FROM core.user_mfa m WHERE m.user_id = u.user_id AND m.enabled) AS mfa_enabled,
       u.photo_key, u.email
  FROM core.app_user u
  LEFT JOIN core.user_branch ub ON ub.user_id = u.user_id
  LEFT JOIN core.branch b ON b.branch_id = ub.branch_id
 GROUP BY u.user_id;

CREATE FUNCTION api.my_profile(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE u core.app_user;
BEGIN
    u := core.authorize(p_user_id, NULL);
    RETURN jsonb_build_object('user_id', u.user_id, 'username', u.username, 'full_name', u.full_name,
        'phone', u.phone, 'email', u.email, 'photo_key', u.photo_key, 'role', u.role, 'created_at', u.created_at,
        'profile_name', CASE WHEN u.role = 'OWNER' THEN 'Super admin'
                             ELSE (SELECT name FROM core.access_profile WHERE profile_id = u.profile_id) END,
        'branches', (SELECT COALESCE(string_agg(b.name, ', ' ORDER BY b.name), '') FROM core.branch b
                      WHERE u.role = 'OWNER' OR b.branch_id IN (SELECT branch_id FROM core.user_branch WHERE user_id = u.user_id)));
END$$;

CREATE FUNCTION api.update_my_profile(p_user_id INT, p_full_name TEXT, p_phone TEXT, p_email TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF length(trim(COALESCE(p_full_name, ''))) < 2 THEN RAISE EXCEPTION 'Enter your full name' USING ERRCODE = 'WP422'; END IF;
    IF NULLIF(trim(p_email), '') IS NOT NULL AND trim(p_email) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
        RAISE EXCEPTION 'That email address does not look right' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.app_user SET full_name = trim(p_full_name), phone = NULLIF(trim(p_phone), ''),
                             email = NULLIF(lower(trim(p_email)), '')
     WHERE user_id = p_user_id;
    RETURN api.my_profile(p_user_id);
END$$;

-- p_photo NULL removes the photo
CREATE FUNCTION api.set_my_photo(p_user_id INT, p_photo BYTEA, p_mime TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF p_photo IS NOT NULL THEN
        IF p_mime NOT IN ('image/png', 'image/jpeg', 'image/webp') THEN
            RAISE EXCEPTION 'The photo must be a PNG, JPG or WebP picture' USING ERRCODE = 'WP422';
        END IF;
        IF octet_length(p_photo) > 524288 THEN RAISE EXCEPTION 'The photo is too large' USING ERRCODE = 'WP422'; END IF;
    END IF;
    UPDATE core.app_user
       SET photo = p_photo, photo_mime = CASE WHEN p_photo IS NULL THEN NULL ELSE p_mime END,
           photo_key = CASE WHEN p_photo IS NULL THEN NULL ELSE encode(gen_random_bytes(16), 'hex') END
     WHERE user_id = p_user_id;
    RETURN api.my_profile(p_user_id);
END$$;

CREATE FUNCTION api.user_photo(p_key TEXT) RETURNS TABLE (mime TEXT, data BYTEA)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT photo_mime, photo FROM core.app_user WHERE photo_key = p_key AND photo IS NOT NULL AND is_active;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 25 applied.'
