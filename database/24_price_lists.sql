-- @check: SELECT to_regprocedure('api.delete_price_list(integer,integer,integer)') IS NOT NULL
-- =====================================================================
-- 24_price_lists.sql   (migration - applied by update.bat)
--   Price lists: rename, delete (moving its customers first), see which
--   customers use a list, and attach / detach customers in bulk.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE VIEW api.v_price_list_customers AS
SELECT c.price_list_id, c.customer_id, c.code, c.full_name, c.phone, a.area, c.branch_id, b.name AS branch_name,
       c.customer_type, c.is_active
  FROM core.customer c
  JOIN core.branch b USING (branch_id)
  LEFT JOIN core.customer_address a ON a.customer_id = c.customer_id AND a.is_default
 WHERE c.price_list_id IS NOT NULL;

CREATE FUNCTION api.rename_price_list(p_user_id INT, p_price_list_id INT, p_name TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['prices.manage']);
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Enter a name' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.price_list SET name = trim(p_name) WHERE price_list_id = p_price_list_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Price list not found' USING ERRCODE = 'WP404'; END IF;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A price list called "%" already exists', trim(p_name) USING ERRCODE = 'WP409';
END$$;

-- Deletes a list and its prices. Its customers move to p_move_to (NULL = normal prices);
-- branches that used it as default go back to normal prices.
CREATE FUNCTION api.delete_price_list(p_user_id INT, p_price_list_id INT, p_move_to INT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_customers INT;
    v_branches  INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['prices.manage']);
    PERFORM 1 FROM core.price_list WHERE price_list_id = p_price_list_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Price list not found' USING ERRCODE = 'WP404'; END IF;
    IF p_move_to = p_price_list_id THEN RAISE EXCEPTION 'Choose another list to move the customers to' USING ERRCODE = 'WP422'; END IF;
    IF p_move_to IS NOT NULL AND NOT EXISTS (SELECT 1 FROM core.price_list WHERE price_list_id = p_move_to) THEN
        RAISE EXCEPTION 'The list to move customers to was not found' USING ERRCODE = 'WP404';
    END IF;

    UPDATE core.customer SET price_list_id = p_move_to WHERE price_list_id = p_price_list_id;
    GET DIAGNOSTICS v_customers = ROW_COUNT;
    UPDATE core.branch SET default_price_list_id = NULL WHERE default_price_list_id = p_price_list_id;
    GET DIAGNOSTICS v_branches = ROW_COUNT;
    DELETE FROM core.price_list WHERE price_list_id = p_price_list_id;     -- its prices go with it
    RETURN jsonb_build_object('customers_moved', v_customers, 'branches_cleared', v_branches);
END$$;

-- Attach customers to a list (or back to normal prices with NULL)
CREATE FUNCTION api.set_customers_price_list(p_user_id INT, p_price_list_id INT, p_customer_ids BIGINT[])
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_branch INT;
    n        INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['prices.manage', 'customers.credit']);
    IF p_price_list_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM core.price_list WHERE price_list_id = p_price_list_id) THEN
        RAISE EXCEPTION 'Price list not found' USING ERRCODE = 'WP404';
    END IF;
    -- only customers of branches this person works in
    FOR v_branch IN SELECT DISTINCT branch_id FROM core.customer WHERE customer_id = ANY (p_customer_ids) LOOP
        PERFORM core.authorize(p_user_id, v_branch);
    END LOOP;
    UPDATE core.customer SET price_list_id = p_price_list_id
     WHERE customer_id = ANY (p_customer_ids) AND price_list_id IS DISTINCT FROM p_price_list_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 24 applied.'
