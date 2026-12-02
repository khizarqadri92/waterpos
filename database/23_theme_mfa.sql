-- @check: SELECT to_regclass('core.user_mfa') IS NOT NULL
-- =====================================================================
-- 23_theme_mfa.sql   (migration - applied by update.bat)
--   * Company theme colour (ocean, aqua, teal, ...).
--   * Two-step sign-in (MFA) with an authenticator app (TOTP, RFC 6238):
--     - the secret never leaves the database except once, while setting up
--     - codes are checked here with pgcrypto's HMAC-SHA1
--     - one-time recovery codes (stored as bcrypt hashes)
--     - "trust this computer for 30 days" tokens (stored as SHA-256 hashes)
--     - company policy: OFF / ADMINS / STAFF (all but riders) / ALL
--   api.login now returns either the signed-in user, or a challenge that
--   api.login_mfa completes.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- ---------------------------------------------------------------------
-- Theme and policy
-- ---------------------------------------------------------------------
ALTER TABLE core.company ADD COLUMN theme TEXT NOT NULL DEFAULT 'ocean'
    CHECK (theme IN ('ocean', 'aqua', 'teal', 'emerald', 'indigo', 'violet', 'rose', 'amber', 'slate'));
ALTER TABLE core.company ADD COLUMN mfa_policy TEXT NOT NULL DEFAULT 'OFF'
    CHECK (mfa_policy IN ('OFF', 'ADMINS', 'STAFF', 'ALL'));

CREATE OR REPLACE VIEW api.v_company AS
SELECT name, legal_name, tagline, address, city, phone, phone2, email, website, ntn, strn, receipt_footer,
       logo IS NOT NULL AS has_logo,
       COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0) AS logo_version,
       updated_at, theme, mfa_policy
  FROM core.company;

CREATE OR REPLACE FUNCTION api.company_public() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT jsonb_build_object('name', name, 'tagline', tagline, 'has_logo', logo IS NOT NULL,
                              'logo_version', COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0),
                              'theme', theme)
      FROM core.company;
$$;

CREATE FUNCTION api.set_company_theme(p_user_id INT, p_theme TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    UPDATE core.company SET theme = p_theme, updated_by = p_user_id;
    RETURN api.company_public();
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Unknown theme colour' USING ERRCODE = 'WP422';
END$$;

CREATE FUNCTION api.set_mfa_policy(p_user_id INT, p_policy TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.assert_superadmin(p_user_id);
    UPDATE core.company SET mfa_policy = p_policy, updated_by = p_user_id;
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Unknown policy' USING ERRCODE = 'WP422';
END$$;

-- ---------------------------------------------------------------------
-- Storage
-- ---------------------------------------------------------------------
CREATE TABLE core.user_mfa (
    user_id      INT PRIMARY KEY REFERENCES core.app_user ON DELETE CASCADE,
    secret       TEXT NOT NULL,                 -- base32; pending until enabled
    enabled      BOOLEAN NOT NULL DEFAULT FALSE,
    last_step    BIGINT NOT NULL DEFAULT 0,     -- last accepted 30-second step (no replays)
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    confirmed_at TIMESTAMPTZ
);

CREATE TABLE core.user_mfa_recovery (
    recovery_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     INT NOT NULL REFERENCES core.app_user ON DELETE CASCADE,
    code_hash   TEXT NOT NULL,
    used_at     TIMESTAMPTZ
);
CREATE INDEX ix_mfa_recovery_user ON core.user_mfa_recovery (user_id) WHERE used_at IS NULL;

CREATE TABLE core.mfa_challenge (
    challenge_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id      INT NOT NULL REFERENCES core.app_user ON DELETE CASCADE,
    purpose      TEXT NOT NULL CHECK (purpose IN ('VERIFY', 'SETUP')),
    attempts     INT NOT NULL DEFAULT 0,
    used         BOOLEAN NOT NULL DEFAULT FALSE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at   TIMESTAMPTZ NOT NULL
);
CREATE INDEX ix_mfa_challenge_expires ON core.mfa_challenge (expires_at);

CREATE TABLE core.trusted_device (
    device_id    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id      INT NOT NULL REFERENCES core.app_user ON DELETE CASCADE,
    token_hash   TEXT NOT NULL UNIQUE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_used_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at   TIMESTAMPTZ NOT NULL
);
CREATE INDEX ix_trusted_device_user ON core.trusted_device (user_id);

CREATE TRIGGER trg_audit_user_mfa AFTER INSERT OR UPDATE OR DELETE ON core.user_mfa
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('user_id');

-- ---------------------------------------------------------------------
-- TOTP helpers
-- ---------------------------------------------------------------------
CREATE FUNCTION core.base32_decode(p_text TEXT) RETURNS BYTEA
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    alphabet CONSTANT TEXT := 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    s     TEXT := upper(regexp_replace(p_text, '[\s=-]', '', 'g'));
    bits  BIGINT := 0;
    nbits INT := 0;
    res   BYTEA := '';
    v     INT;
BEGIN
    FOR i IN 1..length(s) LOOP
        v := strpos(alphabet, substr(s, i, 1)) - 1;
        IF v < 0 THEN RAISE EXCEPTION 'Not base32'; END IF;
        bits := (bits << 5) | v;
        nbits := nbits + 5;
        IF nbits >= 8 THEN
            res := res || set_byte('\x00'::BYTEA, 0, ((bits >> (nbits - 8)) & 255)::INT);
            nbits := nbits - 8;
            bits := bits & ((1::BIGINT << nbits) - 1);
        END IF;
    END LOOP;
    RETURN res;
END$$;

-- random text from an alphabet whose length divides 256 evenly (no bias)
CREATE FUNCTION core.random_code(p_len INT, p_alphabet TEXT) RETURNS TEXT
LANGUAGE sql VOLATILE SET search_path = public, pg_temp AS $$
    SELECT string_agg(substr(p_alphabet, (get_byte(b, i) % length(p_alphabet)) + 1, 1), '' ORDER BY i)
      FROM (SELECT gen_random_bytes(p_len) AS b) r, generate_series(0, p_len - 1) i;
$$;

CREATE FUNCTION core.totp(p_key BYTEA, p_step BIGINT) RETURNS TEXT
LANGUAGE plpgsql IMMUTABLE SET search_path = public, pg_temp AS $$
DECLARE
    h   BYTEA := hmac(int8send(p_step), p_key, 'sha1');
    o   INT := get_byte(h, 19) & 15;
    bin BIGINT;
BEGIN
    bin := ((get_byte(h, o) & 127)::BIGINT << 24) | (get_byte(h, o + 1)::BIGINT << 16)
         | (get_byte(h, o + 2)::BIGINT << 8) | get_byte(h, o + 3)::BIGINT;
    RETURN lpad((bin % 1000000)::TEXT, 6, '0');
END$$;

-- Accepts the current code and the ones just before / after (clock drift), each only once
CREATE FUNCTION core.totp_check(p_user_id INT, p_code TEXT) RETURNS BOOLEAN
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    m    core.user_mfa;
    now_step BIGINT := floor(extract(epoch FROM clock_timestamp()) / 30)::BIGINT;
    k    BYTEA;
BEGIN
    IF p_code !~ '^\d{6}$' THEN RETURN FALSE; END IF;
    SELECT * INTO m FROM core.user_mfa WHERE user_id = p_user_id FOR UPDATE;
    IF NOT FOUND THEN RETURN FALSE; END IF;
    k := core.base32_decode(m.secret);
    FOR d IN -1..1 LOOP
        IF now_step + d > m.last_step AND core.totp(k, now_step + d) = p_code THEN
            UPDATE core.user_mfa SET last_step = now_step + d WHERE user_id = p_user_id;
            RETURN TRUE;
        END IF;
    END LOOP;
    RETURN FALSE;
END$$;

CREATE FUNCTION core.recovery_check(p_user_id INT, p_code TEXT) RETURNS BOOLEAN
LANGUAGE plpgsql SET search_path = core, public, pg_temp AS $$
DECLARE
    c    TEXT := lower(regexp_replace(p_code, '[\s-]', '', 'g'));
    r    RECORD;
BEGIN
    IF length(c) <> 8 THEN RETURN FALSE; END IF;
    FOR r IN SELECT recovery_id, code_hash FROM core.user_mfa_recovery
              WHERE user_id = p_user_id AND used_at IS NULL FOR UPDATE
    LOOP
        IF crypt(c, r.code_hash) = r.code_hash THEN
            UPDATE core.user_mfa_recovery SET used_at = now() WHERE recovery_id = r.recovery_id;
            RETURN TRUE;
        END IF;
    END LOOP;
    RETURN FALSE;
END$$;

-- 8 new one-time codes like "k7pm-3xqa"; old ones stop working
CREATE FUNCTION core.new_recovery_codes(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql SET search_path = core, public, pg_temp AS $$
DECLARE
    codes JSONB := '[]';
    c     TEXT;
BEGIN
    DELETE FROM core.user_mfa_recovery WHERE user_id = p_user_id;
    FOR i IN 1..8 LOOP
        -- 32 letters and digits without look-alikes (no i, l, o, 1)
        c := core.random_code(8, 'abcdefghjkmnpqrstuvwxyz023456789');
        INSERT INTO core.user_mfa_recovery (user_id, code_hash) VALUES (p_user_id, crypt(c, gen_salt('bf', 6)));
        codes := codes || to_jsonb(substr(c, 1, 4) || '-' || substr(c, 5, 4));
    END LOOP;
    RETURN codes;
END$$;

CREATE FUNCTION core.url_encode(p TEXT) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT string_agg(CASE WHEN ch ~ '^[A-Za-z0-9._~-]$' THEN ch
                           ELSE (SELECT string_agg('%' || upper(lpad(to_hex(get_byte(convert_to(ch, 'UTF8'), j)), 2, '0')), '')
                                   FROM generate_series(0, octet_length(convert_to(ch, 'UTF8')) - 1) j) END, '' ORDER BY n)
      FROM regexp_split_to_table(p, '') WITH ORDINALITY AS t(ch, n);
$$;

-- New pending secret; returns what the authenticator app needs
CREATE FUNCTION core.mfa_new_secret(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_secret TEXT := core.random_code(32, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567');
    v_user   TEXT := (SELECT username FROM core.app_user WHERE user_id = p_user_id);
    v_issuer TEXT := (SELECT name FROM core.company);
BEGIN
    INSERT INTO core.user_mfa (user_id, secret, enabled) VALUES (p_user_id, v_secret, FALSE)
    ON CONFLICT (user_id) DO UPDATE SET secret = EXCLUDED.secret, enabled = FALSE, last_step = 0,
                                        created_at = now(), confirmed_at = NULL;
    RETURN jsonb_build_object(
        'secret', v_secret, 'account', v_user, 'issuer', v_issuer,
        'otpauth_uri', 'otpauth://totp/' || core.url_encode(v_issuer || ':' || v_user)
                       || '?secret=' || v_secret || '&issuer=' || core.url_encode(v_issuer)
                       || '&algorithm=SHA1&digits=6&period=30');
END$$;

CREATE FUNCTION core.mfa_enabled(p_user_id INT) RETURNS BOOLEAN
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM core.user_mfa WHERE user_id = p_user_id AND enabled);
$$;

-- Does the company policy require two-step sign-in for this person?
CREATE FUNCTION core.mfa_required(p_user_id INT) RETURNS BOOLEAN
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT CASE c.mfa_policy
             WHEN 'ALL' THEN TRUE
             WHEN 'STAFF' THEN u.role <> 'RIDER'
             WHEN 'ADMINS' THEN u.role = 'OWNER'
                  OR core.user_permissions(u.user_id) && ARRAY['users.manage', 'company.manage', 'branches.manage']
             ELSE FALSE END
      FROM core.app_user u CROSS JOIN core.company c
     WHERE u.user_id = p_user_id;
$$;

CREATE FUNCTION core.trust_device(p_user_id INT) RETURNS TEXT
LANGUAGE plpgsql SET search_path = core, public, pg_temp AS $$
DECLARE v_token TEXT := encode(gen_random_bytes(32), 'hex');
BEGIN
    DELETE FROM core.trusted_device WHERE user_id = p_user_id AND expires_at < now();
    INSERT INTO core.trusted_device (user_id, token_hash, expires_at)
    VALUES (p_user_id, encode(digest(v_token, 'sha256'), 'hex'), now() + INTERVAL '30 days');
    RETURN v_token;
END$$;

-- ---------------------------------------------------------------------
-- Sign-in
-- ---------------------------------------------------------------------
DROP FUNCTION api.login(TEXT, TEXT);

-- Returns the signed-in user, or {"mfa": "VERIFY"|"SETUP", "challenge": ...} when a code is needed.
CREATE FUNCTION api.login(p_username TEXT, p_password TEXT, p_device_token TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_user      core.app_user;
    v_challenge UUID;
BEGIN
    SELECT * INTO v_user FROM core.app_user WHERE username = lower(trim(p_username));
    IF NOT FOUND OR NOT v_user.is_active
       OR v_user.password_hash <> crypt(p_password, v_user.password_hash) THEN
        RAISE EXCEPTION 'Invalid username or password' USING ERRCODE = 'WP401';
    END IF;
    DELETE FROM core.mfa_challenge WHERE expires_at < now() - INTERVAL '1 day';

    IF core.mfa_enabled(v_user.user_id) THEN
        -- a computer trusted earlier skips the code for 30 days
        IF p_device_token IS NOT NULL AND length(p_device_token) = 64 THEN
            UPDATE core.trusted_device SET last_used_at = now()
             WHERE user_id = v_user.user_id AND expires_at > now()
               AND token_hash = encode(digest(p_device_token, 'sha256'), 'hex');
            IF FOUND THEN
                RETURN api.my_access(v_user.user_id)
                    || jsonb_build_object('username', v_user.username, 'default_branch_id', v_user.default_branch_id);
            END IF;
        END IF;
        INSERT INTO core.mfa_challenge (user_id, purpose, expires_at)
        VALUES (v_user.user_id, 'VERIFY', now() + INTERVAL '5 minutes') RETURNING challenge_id INTO v_challenge;
        RETURN jsonb_build_object('mfa', 'VERIFY', 'challenge', v_challenge, 'full_name', v_user.full_name);
    END IF;

    IF core.mfa_required(v_user.user_id) THEN
        INSERT INTO core.mfa_challenge (user_id, purpose, expires_at)
        VALUES (v_user.user_id, 'SETUP', now() + INTERVAL '15 minutes') RETURNING challenge_id INTO v_challenge;
        RETURN jsonb_build_object('mfa', 'SETUP', 'challenge', v_challenge, 'full_name', v_user.full_name)
            || core.mfa_new_secret(v_user.user_id);
    END IF;

    RETURN api.my_access(v_user.user_id)
        || jsonb_build_object('username', v_user.username, 'default_branch_id', v_user.default_branch_id);
END$$;

-- Second step. Returns the signed-in user, or {"error": ..., "attempts_left": n} for a wrong code
-- (an error result rather than an exception, so the attempt count is kept).
CREATE FUNCTION api.login_mfa(p_challenge UUID, p_code TEXT, p_trust_device BOOLEAN DEFAULT FALSE)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    ch     core.mfa_challenge;
    v_user core.app_user;
    v_ok   BOOLEAN := FALSE;
    v_codes JSONB;
    v_extra JSONB := '{}';
    v_code TEXT := trim(COALESCE(p_code, ''));
BEGIN
    SELECT * INTO ch FROM core.mfa_challenge WHERE challenge_id = p_challenge FOR UPDATE;
    IF NOT FOUND OR ch.used OR ch.expires_at < now() THEN
        RAISE EXCEPTION 'This sign-in has expired. Please sign in again.' USING ERRCODE = 'WP401';
    END IF;
    SELECT * INTO v_user FROM core.app_user WHERE user_id = ch.user_id;
    IF NOT v_user.is_active THEN RAISE EXCEPTION 'Invalid username or password' USING ERRCODE = 'WP401'; END IF;

    IF ch.purpose = 'VERIFY' THEN
        v_ok := core.totp_check(ch.user_id, v_code) OR core.recovery_check(ch.user_id, v_code);
        IF v_ok AND (SELECT count(*) FROM core.user_mfa_recovery WHERE user_id = ch.user_id AND used_at IS NULL) <= 2 THEN
            v_extra := jsonb_build_object('recovery_codes_low', TRUE);
        END IF;
    ELSE
        v_ok := core.totp_check(ch.user_id, v_code);
        IF v_ok THEN
            UPDATE core.user_mfa SET enabled = TRUE, confirmed_at = now() WHERE user_id = ch.user_id;
            v_codes := core.new_recovery_codes(ch.user_id);
            v_extra := jsonb_build_object('recovery_codes', v_codes);
        END IF;
    END IF;

    IF NOT v_ok THEN
        UPDATE core.mfa_challenge SET attempts = attempts + 1, used = attempts + 1 >= 5 WHERE challenge_id = p_challenge;
        RETURN jsonb_build_object('error', CASE WHEN ch.attempts + 1 >= 5 THEN 'TOO_MANY' ELSE 'WRONG_CODE' END,
                                  'attempts_left', GREATEST(4 - ch.attempts, 0));
    END IF;

    UPDATE core.mfa_challenge SET used = TRUE WHERE challenge_id = p_challenge;
    IF p_trust_device THEN v_extra := v_extra || jsonb_build_object('device_token', core.trust_device(ch.user_id)); END IF;
    RETURN api.my_access(ch.user_id)
        || jsonb_build_object('username', v_user.username, 'default_branch_id', v_user.default_branch_id)
        || v_extra;
END$$;

-- ---------------------------------------------------------------------
-- My two-step sign-in
-- ---------------------------------------------------------------------
CREATE FUNCTION api.mfa_status(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    RETURN jsonb_build_object(
        'enabled', core.mfa_enabled(p_user_id),
        'required', core.mfa_required(p_user_id),
        'confirmed_at', (SELECT confirmed_at FROM core.user_mfa WHERE user_id = p_user_id AND enabled),
        'recovery_left', (SELECT count(*) FROM core.user_mfa_recovery WHERE user_id = p_user_id AND used_at IS NULL),
        'trusted_devices', (SELECT count(*) FROM core.trusted_device WHERE user_id = p_user_id AND expires_at > now()));
END$$;

CREATE FUNCTION api.mfa_begin_setup(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF core.mfa_enabled(p_user_id) THEN
        RAISE EXCEPTION 'Two-step sign-in is already on' USING ERRCODE = 'WP409';
    END IF;
    RETURN core.mfa_new_secret(p_user_id);
END$$;

CREATE FUNCTION api.mfa_confirm_setup(p_user_id INT, p_code TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF core.mfa_enabled(p_user_id) THEN RAISE EXCEPTION 'Two-step sign-in is already on' USING ERRCODE = 'WP409'; END IF;
    IF NOT core.totp_check(p_user_id, trim(p_code)) THEN
        RAISE EXCEPTION 'That code is not right. Check the time on your phone and try the newest code.' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.user_mfa SET enabled = TRUE, confirmed_at = now() WHERE user_id = p_user_id;
    RETURN jsonb_build_object('recovery_codes', core.new_recovery_codes(p_user_id));
END$$;

CREATE FUNCTION api.mfa_disable(p_user_id INT, p_code TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF core.mfa_required(p_user_id) THEN
        RAISE EXCEPTION 'Two-step sign-in is required for your account by the company' USING ERRCODE = 'WP403';
    END IF;
    IF NOT (core.totp_check(p_user_id, trim(p_code)) OR core.recovery_check(p_user_id, p_code)) THEN
        RAISE EXCEPTION 'That code is not right' USING ERRCODE = 'WP422';
    END IF;
    DELETE FROM core.user_mfa WHERE user_id = p_user_id;
    DELETE FROM core.user_mfa_recovery WHERE user_id = p_user_id;
    DELETE FROM core.trusted_device WHERE user_id = p_user_id;
END$$;

CREATE FUNCTION api.mfa_new_recovery_codes(p_user_id INT, p_code TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF NOT core.mfa_enabled(p_user_id) THEN RAISE EXCEPTION 'Two-step sign-in is off' USING ERRCODE = 'WP409'; END IF;
    IF NOT core.totp_check(p_user_id, trim(p_code)) THEN RAISE EXCEPTION 'That code is not right' USING ERRCODE = 'WP422'; END IF;
    RETURN jsonb_build_object('recovery_codes', core.new_recovery_codes(p_user_id));
END$$;

CREATE FUNCTION api.mfa_forget_devices(p_user_id INT) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE n INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    DELETE FROM core.trusted_device WHERE user_id = p_user_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END$$;

-- Lost phone: someone who manages users turns it off; the person sets it up again at next sign-in
CREATE FUNCTION api.mfa_reset_user(p_user_id INT, p_target_id INT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_actor  core.app_user;
    v_target core.app_user;
BEGIN
    v_actor := core.authorize_perm(p_user_id, NULL, ARRAY['users.manage']);
    SELECT * INTO v_target FROM core.app_user WHERE user_id = p_target_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.assert_can_manage(v_actor, v_target);
    DELETE FROM core.user_mfa WHERE user_id = p_target_id;
    DELETE FROM core.user_mfa_recovery WHERE user_id = p_target_id;
    DELETE FROM core.trusted_device WHERE user_id = p_target_id;
END$$;

-- users list shows who has two-step sign-in on (column added at the end)
CREATE OR REPLACE VIEW api.v_users AS
SELECT u.user_id, u.username, u.full_name, u.phone, u.role, u.is_active, u.default_branch_id,
       COALESCE(array_agg(ub.branch_id ORDER BY ub.branch_id) FILTER (WHERE ub.branch_id IS NOT NULL), '{}') AS branch_ids,
       COALESCE(string_agg(b.name, ', ' ORDER BY b.name), '') AS branch_names,
       EXISTS (SELECT 1 FROM core.stock_location l WHERE l.rider_user_id = u.user_id AND l.is_active) AS has_vehicle,
       u.created_at, u.updated_at,
       CASE WHEN u.role = 'OWNER' THEN 'Super admin'
            ELSE (SELECT name FROM core.access_profile p WHERE p.profile_id = u.profile_id) END AS profile_name,
       EXISTS (SELECT 1 FROM core.user_mfa m WHERE m.user_id = u.user_id AND m.enabled) AS mfa_enabled
  FROM core.app_user u
  LEFT JOIN core.user_branch ub ON ub.user_id = u.user_id
  LEFT JOIN core.branch b ON b.branch_id = ub.branch_id
 GROUP BY u.user_id;

-- =====================================================================
REVOKE ALL ON FUNCTION core.base32_decode(TEXT), core.random_code(INT, TEXT), core.totp(BYTEA, BIGINT),
    core.totp_check(INT, TEXT), core.recovery_check(INT, TEXT), core.new_recovery_codes(INT), core.url_encode(TEXT),
    core.mfa_new_secret(INT), core.mfa_enabled(INT), core.mfa_required(INT), core.trust_device(INT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 23 applied.'
