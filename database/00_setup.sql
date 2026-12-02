-- =====================================================================
-- 00_setup.sql : extensions, schemas, roles
-- Run as a superuser on an empty database, e.g.
--   createdb water_pos
--   psql -d water_pos -f 00_setup.sql
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- gen_random_uuid(), crypt()
CREATE EXTENSION IF NOT EXISTS pg_trgm;    -- fuzzy search on names/addresses

-- ---------------------------------------------------------------------
-- Roles
--   water_owner : owns every object. NOLOGIN. Functions run as this role.
--   water_api   : what the application is allowed to touch (api schema only).
--   water_app   : the login the Python backend uses. Member of water_api.
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_owner') THEN
        CREATE ROLE water_owner NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_api') THEN
        CREATE ROLE water_api NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_app') THEN
        -- CHANGE THIS PASSWORD in every real environment
        CREATE ROLE water_app LOGIN PASSWORD 'change_me' IN ROLE water_api;
    END IF;
END$$;

-- ---------------------------------------------------------------------
-- Schemas
--   core  : tables + internal helpers (private)
--   api   : functions and views the app may call (public surface)
--   audit : change history
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS core  AUTHORIZATION water_owner;
CREATE SCHEMA IF NOT EXISTS api   AUTHORIZATION water_owner;
CREATE SCHEMA IF NOT EXISTS audit AUTHORIZATION water_owner;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON SCHEMA core, audit FROM PUBLIC;
REVOKE ALL ON SCHEMA api FROM PUBLIC;
GRANT USAGE ON SCHEMA api TO water_api;

-- Which migration files (10_*.sql and later) are already applied.
-- Used by update.ps1; the app has no access to it.
CREATE SCHEMA IF NOT EXISTS meta;
REVOKE ALL ON SCHEMA meta FROM PUBLIC;
CREATE TABLE IF NOT EXISTS meta.schema_migrations (
    filename   TEXT PRIMARY KEY,
    applied_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT USAGE ON SCHEMA public TO water_owner;   -- for pgcrypto / pg_trgm functions

-- New functions must not be executable by PUBLIC by default
ALTER DEFAULT PRIVILEGES FOR ROLE water_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE water_owner IN SCHEMA api GRANT EXECUTE ON FUNCTIONS TO water_api;
ALTER DEFAULT PRIVILEGES FOR ROLE water_owner IN SCHEMA api GRANT SELECT ON TABLES TO water_api;

DO $$
BEGIN
    EXECUTE format('ALTER DATABASE %I SET timezone TO %L', current_database(), 'Asia/Karachi');
END$$;

