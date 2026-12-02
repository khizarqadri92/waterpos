-- @check: SELECT to_regprocedure('api.vehicle_stock(integer,integer)') IS NOT NULL
-- =====================================================================
-- 43_vehicle_stock_view.sql   (migration - applied by update.bat)
--   Bottles on the riders' vehicles, for the counter and dashboard:
--   full bottles still out for delivery and empties collected but not yet
--   unloaded into the shop.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.vehicle_stock(p_user_id INT, p_branch_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    RETURN jsonb_build_object(
        'riders', COALESCE((SELECT jsonb_agg(x ORDER BY x.rider) FROM (
            SELECT l.rider_user_id, u.full_name AS rider,
                   COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'FILLED'), 0) AS filled,
                   COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'EMPTY'), 0) AS empty,
                   COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state NOT IN ('FILLED', 'EMPTY')), 0) AS other
              FROM core.stock_location l
              JOIN core.app_user u ON u.user_id = l.rider_user_id
              LEFT JOIN core.stock_balance sb ON sb.location_id = l.location_id
             WHERE l.branch_id = p_branch_id AND l.location_type = 'VEHICLE' AND l.is_active
             GROUP BY l.rider_user_id, u.full_name
            HAVING COALESCE(sum(sb.qty), 0) <> 0) x), '[]'),
        'items', COALESCE((SELECT jsonb_agg(jsonb_build_object('product_id', sb.product_id, 'state', sb.stock_state, 'qty', sum_qty))
                             FROM (SELECT sb.product_id, sb.stock_state, sum(sb.qty) AS sum_qty
                                     FROM core.stock_balance sb JOIN core.stock_location l USING (location_id)
                                    WHERE l.branch_id = p_branch_id AND l.location_type = 'VEHICLE'
                                    GROUP BY sb.product_id, sb.stock_state HAVING sum(sb.qty) <> 0) sb), '[]'));
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 43 applied.'
