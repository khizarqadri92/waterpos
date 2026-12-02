-- @check: SELECT to_regclass('core.company') IS NOT NULL
-- =====================================================================
-- 21_company_profile.sql   (migration - applied by update.bat)
--   * Company profile (one row): name, logo, contact and tax details,
--     receipt message. Name and logo show on the sign-in page, the menu,
--     receipts and bills. Changed by people with "company.manage".
--   * Branch details (name, address, phone, email, receipt message) can be
--     changed by a branch's manager ("branch.edit_own").
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

INSERT INTO core.permission (sort_order, module, code, label, description) VALUES
 (89, 'Settings', 'company.manage',  'Edit company profile and logo',     NULL),
 (94, 'Settings', 'branch.edit_own', 'Edit details of own branch',        'Name, address, phone and receipt message')
ON CONFLICT (code) DO NOTHING;

INSERT INTO core.access_profile_permission (profile_id, code)
SELECT profile_id, 'branch.edit_own' FROM core.access_profile WHERE lower(name) = 'manager'
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
CREATE TABLE core.company (
    company_id      INT PRIMARY KEY DEFAULT 1 CHECK (company_id = 1),   -- exactly one row
    name            TEXT NOT NULL,
    legal_name      TEXT,
    tagline         TEXT,
    address         TEXT,
    city            TEXT,
    phone           TEXT,
    phone2          TEXT,
    email           TEXT,
    website         TEXT,
    ntn             TEXT,          -- national tax number
    strn            TEXT,          -- sales tax registration number
    receipt_footer  TEXT,
    logo            BYTEA,
    logo_mime       TEXT CHECK (logo_mime IN ('image/png', 'image/jpeg', 'image/webp')),
    logo_updated_at TIMESTAMPTZ,
    updated_by      INT REFERENCES core.app_user,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_logo_size CHECK (logo IS NULL OR octet_length(logo) <= 1048576)
);
INSERT INTO core.company (name, receipt_footer) VALUES ('My Water Company', 'Thank you');

CREATE TRIGGER trg_company_updated_at BEFORE UPDATE ON core.company
    FOR EACH ROW EXECUTE FUNCTION core.tg_set_updated_at();

ALTER TABLE core.branch ADD COLUMN email TEXT;
ALTER TABLE core.branch ADD COLUMN receipt_footer TEXT;

CREATE VIEW api.v_company AS
SELECT name, legal_name, tagline, address, city, phone, phone2, email, website, ntn, strn, receipt_footer,
       logo IS NOT NULL AS has_logo,
       COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0) AS logo_version,
       updated_at
  FROM core.company;

-- For the sign-in page: no user needed, only what anyone may see
CREATE FUNCTION api.company_public() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT jsonb_build_object('name', name, 'tagline', tagline, 'has_logo', logo IS NOT NULL,
                              'logo_version', COALESCE(floor(extract(epoch FROM logo_updated_at))::BIGINT, 0))
      FROM core.company;
$$;

CREATE FUNCTION api.company_logo() RETURNS TABLE (mime TEXT, data BYTEA, updated_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
    SELECT logo_mime, logo, logo_updated_at FROM core.company WHERE logo IS NOT NULL;
$$;

CREATE FUNCTION api.update_company(p_user_id INT, p_data JSONB) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_name TEXT := trim(p_data->>'name');
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    IF COALESCE(v_name, '') = '' THEN RAISE EXCEPTION 'Enter the company name' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.company SET
        name = v_name,
        legal_name = NULLIF(trim(p_data->>'legal_name'), ''),
        tagline = NULLIF(trim(p_data->>'tagline'), ''),
        address = NULLIF(trim(p_data->>'address'), ''),
        city = NULLIF(trim(p_data->>'city'), ''),
        phone = NULLIF(trim(p_data->>'phone'), ''),
        phone2 = NULLIF(trim(p_data->>'phone2'), ''),
        email = NULLIF(trim(p_data->>'email'), ''),
        website = NULLIF(trim(p_data->>'website'), ''),
        ntn = NULLIF(trim(p_data->>'ntn'), ''),
        strn = NULLIF(trim(p_data->>'strn'), ''),
        receipt_footer = NULLIF(trim(p_data->>'receipt_footer'), ''),
        updated_by = p_user_id;
    RETURN (SELECT to_jsonb(v) FROM api.v_company v);
END$$;

-- p_logo NULL removes the logo
CREATE FUNCTION api.set_company_logo(p_user_id INT, p_logo BYTEA, p_mime TEXT) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['company.manage']);
    IF p_logo IS NOT NULL THEN
        IF p_mime NOT IN ('image/png', 'image/jpeg', 'image/webp') THEN
            RAISE EXCEPTION 'The logo must be a PNG, JPG or WebP picture' USING ERRCODE = 'WP422';
        END IF;
        IF octet_length(p_logo) > 1048576 THEN
            RAISE EXCEPTION 'The logo is too large (1 MB at most)' USING ERRCODE = 'WP422';
        END IF;
    END IF;
    UPDATE core.company SET logo = p_logo, logo_mime = CASE WHEN p_logo IS NULL THEN NULL ELSE p_mime END,
                            logo_updated_at = now(), updated_by = p_user_id;
    RETURN api.company_public();
END$$;

-- ---------------------------------------------------------------------
-- Branch details
-- ---------------------------------------------------------------------
CREATE VIEW api.v_branch_details AS
SELECT branch_id, code, name, address, phone, email, receipt_footer, is_active, updated_at FROM core.branch;

CREATE FUNCTION api.update_branch_details(
    p_user_id INT, p_branch_id INT, p_name TEXT, p_address TEXT, p_phone TEXT, p_email TEXT, p_receipt_footer TEXT
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['branch.edit_own', 'branches.manage']);
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Enter the branch name' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.branch
       SET name = trim(p_name), address = NULLIF(trim(p_address), ''), phone = NULLIF(trim(p_phone), ''),
           email = NULLIF(trim(p_email), ''), receipt_footer = NULLIF(trim(p_receipt_footer), '')
     WHERE branch_id = p_branch_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Branch not found' USING ERRCODE = 'WP404'; END IF;
    RETURN (SELECT to_jsonb(v) FROM api.v_branch_details v WHERE v.branch_id = p_branch_id);
END$$;

-- ---------------------------------------------------------------------
-- Receipts carry company and branch details
-- ---------------------------------------------------------------------
ALTER FUNCTION core.sale_receipt(BIGINT) RENAME TO sale_receipt_base;

CREATE FUNCTION core.sale_receipt(p_sale_id BIGINT) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT core.sale_receipt_base(p_sale_id) || jsonb_build_object(
        'company_name', co.name, 'company_has_logo', co.logo IS NOT NULL,
        'company_ntn', co.ntn, 'company_strn', co.strn,
        'branch_address', b.address, 'branch_phone', COALESCE(b.phone, co.phone),
        'receipt_footer', COALESCE(b.receipt_footer, co.receipt_footer))
      FROM core.sale s JOIN core.branch b USING (branch_id) CROSS JOIN core.company co
     WHERE s.sale_id = p_sale_id;
$$;

REVOKE ALL ON FUNCTION core.sale_receipt(BIGINT), core.sale_receipt_base(BIGINT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 21 applied.'
