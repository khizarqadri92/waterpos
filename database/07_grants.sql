-- =====================================================================
-- 07_grants.sql : the application can ONLY execute api functions and
-- read api views. Nothing in core / audit is reachable directly.
-- =====================================================================
REVOKE ALL ON ALL TABLES    IN SCHEMA core  FROM PUBLIC, water_api;
REVOKE ALL ON ALL TABLES    IN SCHEMA audit FROM PUBLIC, water_api;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA core  FROM PUBLIC, water_api;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA audit FROM PUBLIC, water_api;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA api   FROM PUBLIC;

GRANT USAGE   ON SCHEMA api TO water_api;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT  ON ALL TABLES    IN SCHEMA api TO water_api;   -- views + materialized view
