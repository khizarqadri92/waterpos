-- @check: SELECT to_regprocedure('api.my_branches_today(integer)') IS NOT NULL
-- =====================================================================
-- 22_branch_picker.sql   (migration - applied by update.bat)
--   The branches a person can open, with today's figures for the
--   "choose a branch" screen. Figures only for people who may see them.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.my_branches_today(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_sales BOOLEAN;
    v_deliv BOOLEAN;
BEGIN
    v_user := core.authorize(p_user_id, NULL);
    v_sales := core.has_perm(p_user_id, 'dashboard.view');
    v_deliv := core.has_perm(p_user_id, 'deliveries.view') OR v_sales;
    RETURN COALESCE((SELECT jsonb_agg(t ORDER BY t.name) FROM (
        SELECT b.branch_id, b.code, b.name, b.address, b.phone,
               CASE WHEN v_sales THEN COALESCE((SELECT sum(subtotal - discount_total) FROM core.sale s
                     WHERE s.branch_id = b.branch_id AND s.status = 'COMPLETED' AND s.business_date = current_date), 0) END AS sales_today,
               CASE WHEN v_sales THEN (SELECT count(*) FROM core.sale s
                     WHERE s.branch_id = b.branch_id AND s.status = 'COMPLETED' AND s.business_date = current_date) END AS invoices_today,
               CASE WHEN v_deliv THEN (SELECT count(*) FROM core.delivery_order o
                     WHERE o.branch_id = b.branch_id AND o.requested_date <= current_date
                       AND o.status IN ('PENDING', 'ASSIGNED')) END AS deliveries_open
          FROM core.branch b
         WHERE b.is_active
           AND (v_user.role = 'OWNER' OR EXISTS (SELECT 1 FROM core.user_branch ub
                                                  WHERE ub.user_id = p_user_id AND ub.branch_id = b.branch_id))
    ) t), '[]');
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 22 applied.'
