-- @check: SELECT to_regprocedure('api.customer_statement(integer,bigint,date,date)') IS NOT NULL
-- =====================================================================
-- 13_settings_customers.sql   (migration - applied by update.bat)
--   Settings: users (edit, deactivate, reset password), branches,
--   categories, price lists, refill materials.
--   Customers: edit, deactivate, printable statement.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- =====================================================================
-- USERS
-- =====================================================================
CREATE VIEW api.v_users AS
SELECT u.user_id, u.username, u.full_name, u.phone, u.role, u.is_active, u.default_branch_id,
       COALESCE(array_agg(ub.branch_id ORDER BY ub.branch_id) FILTER (WHERE ub.branch_id IS NOT NULL), '{}') AS branch_ids,
       COALESCE(string_agg(b.name, ', ' ORDER BY b.name), '') AS branch_names,
       EXISTS (SELECT 1 FROM core.stock_location l WHERE l.rider_user_id = u.user_id AND l.is_active) AS has_vehicle,
       u.created_at, u.updated_at
  FROM core.app_user u
  LEFT JOIN core.user_branch ub ON ub.user_id = u.user_id
  LEFT JOIN core.branch b ON b.branch_id = ub.branch_id
 GROUP BY u.user_id;

-- Can the actor manage this target user? Owners: anyone. Managers: cashiers/riders in their branches.
CREATE FUNCTION core.assert_can_manage(p_actor core.app_user, p_target core.app_user)
RETURNS VOID
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
BEGIN
    IF p_actor.role = 'OWNER' THEN RETURN; END IF;
    IF p_actor.role <> 'MANAGER' OR p_target.role NOT IN ('CASHIER','RIDER') THEN
        RAISE EXCEPTION 'Only the owner can change this user' USING ERRCODE = 'WP403';
    END IF;
    IF EXISTS (SELECT 1 FROM core.user_branch t WHERE t.user_id = p_target.user_id
                  AND NOT EXISTS (SELECT 1 FROM core.user_branch a
                                   WHERE a.user_id = p_actor.user_id AND a.branch_id = t.branch_id)) THEN
        RAISE EXCEPTION 'This user also works in a branch you do not manage' USING ERRCODE = 'WP403';
    END IF;
END$$;

CREATE FUNCTION api.update_user(
    p_user_id INT, p_target_id INT, p_full_name TEXT, p_phone TEXT,
    p_role core.user_role, p_branch_ids INT[], p_is_active BOOLEAN
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_actor  core.app_user;
    v_target core.app_user;
    v_b      INT;
    v_van    core.stock_location;
    v_first  INT := p_branch_ids[1];
    v_keep_van BOOLEAN;
BEGIN
    v_actor := core.authorize(p_user_id, NULL, ARRAY['OWNER','MANAGER']::core.user_role[]);
    SELECT * INTO v_target FROM core.app_user WHERE user_id = p_target_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.assert_can_manage(v_actor, v_target);

    IF v_actor.role = 'MANAGER' AND p_role NOT IN ('CASHIER','RIDER') THEN
        RAISE EXCEPTION 'Managers can only set the cashier or rider role' USING ERRCODE = 'WP403';
    END IF;
    IF p_target_id = p_user_id AND (NOT p_is_active OR p_role <> v_actor.role) THEN
        RAISE EXCEPTION 'You cannot deactivate yourself or change your own role' USING ERRCODE = 'WP422';
    END IF;
    IF v_target.role = 'OWNER' AND (p_role <> 'OWNER' OR NOT p_is_active)
       AND NOT EXISTS (SELECT 1 FROM core.app_user WHERE role = 'OWNER' AND is_active AND user_id <> p_target_id) THEN
        RAISE EXCEPTION 'There must always be at least one active owner' USING ERRCODE = 'WP422';
    END IF;
    IF p_role <> 'OWNER' AND COALESCE(cardinality(p_branch_ids), 0) = 0 THEN
        RAISE EXCEPTION 'Choose at least one branch' USING ERRCODE = 'WP422';
    END IF;
    IF COALESCE(trim(p_full_name), '') = '' THEN
        RAISE EXCEPTION 'Name is required' USING ERRCODE = 'WP422';
    END IF;
    FOREACH v_b IN ARRAY COALESCE(p_branch_ids, '{}') LOOP
        PERFORM core.authorize(p_user_id, v_b);
    END LOOP;

    -- ---- rider vehicle bookkeeping ----
    SELECT * INTO v_van FROM core.stock_location WHERE rider_user_id = p_target_id AND is_active;
    v_keep_van := p_role = 'RIDER' AND p_is_active AND v_van.location_id IS NOT NULL
                  AND v_van.branch_id = ANY (p_branch_ids);

    IF v_van.location_id IS NOT NULL AND NOT v_keep_van THEN
        IF EXISTS (SELECT 1 FROM core.stock_balance WHERE location_id = v_van.location_id AND qty <> 0) THEN
            RAISE EXCEPTION 'Unload this rider''s vehicle first' USING ERRCODE = 'WP409';
        END IF;
        IF EXISTS (SELECT 1 FROM core.delivery_order WHERE rider_user_id = p_target_id AND status = 'ASSIGNED') THEN
            RAISE EXCEPTION 'Take back this rider''s open deliveries first' USING ERRCODE = 'WP409';
        END IF;
        UPDATE core.stock_location SET is_active = FALSE WHERE location_id = v_van.location_id;
    END IF;

    UPDATE core.app_user
       SET full_name = trim(p_full_name), phone = p_phone, role = p_role, is_active = p_is_active,
           default_branch_id = v_first
     WHERE user_id = p_target_id;

    DELETE FROM core.user_branch WHERE user_id = p_target_id;
    INSERT INTO core.user_branch (user_id, branch_id)
    SELECT p_target_id, unnest(COALESCE(p_branch_ids, '{}'));

    IF p_role = 'RIDER' AND p_is_active AND NOT v_keep_van THEN
        -- reuse this rider's old vehicle in that branch if there is one
        UPDATE core.stock_location SET is_active = TRUE
         WHERE location_id = (SELECT location_id FROM core.stock_location
                               WHERE rider_user_id = p_target_id AND branch_id = v_first AND NOT is_active
                               ORDER BY location_id DESC LIMIT 1);
        IF NOT FOUND THEN
            INSERT INTO core.stock_location (branch_id, name, location_type, rider_user_id)
            VALUES (v_first, 'Vehicle - ' || trim(p_full_name) || ' #' || p_target_id, 'VEHICLE', p_target_id);
        END IF;
    END IF;

    RETURN (SELECT to_jsonb(v) FROM api.v_users v WHERE v.user_id = p_target_id);
END$$;

CREATE FUNCTION api.reset_password(p_user_id INT, p_target_id INT, p_new_password TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_actor  core.app_user;
    v_target core.app_user;
BEGIN
    v_actor := core.authorize(p_user_id, NULL, ARRAY['OWNER','MANAGER']::core.user_role[]);
    SELECT * INTO v_target FROM core.app_user WHERE user_id = p_target_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.assert_can_manage(v_actor, v_target);
    IF length(COALESCE(p_new_password, '')) < 8 THEN
        RAISE EXCEPTION 'Password must be at least 8 characters' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.app_user SET password_hash = crypt(p_new_password, gen_salt('bf', 10)) WHERE user_id = p_target_id;
END$$;

CREATE FUNCTION api.change_own_password(p_user_id INT, p_old_password TEXT, p_new_password TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_user core.app_user;
BEGIN
    v_user := core.authorize(p_user_id, NULL);
    IF v_user.password_hash <> crypt(p_old_password, v_user.password_hash) THEN
        RAISE EXCEPTION 'Current password is not correct' USING ERRCODE = 'WP422';
    END IF;
    IF length(COALESCE(p_new_password, '')) < 8 THEN
        RAISE EXCEPTION 'New password must be at least 8 characters' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.app_user SET password_hash = crypt(p_new_password, gen_salt('bf', 10)) WHERE user_id = p_user_id;
END$$;

-- =====================================================================
-- BRANCHES
-- =====================================================================
CREATE VIEW api.v_branches AS
SELECT b.branch_id, b.code, b.name, b.address, b.phone, b.default_price_list_id,
       pl.name AS price_list_name, b.is_active, b.created_at
  FROM core.branch b
  LEFT JOIN core.price_list pl ON pl.price_list_id = b.default_price_list_id;

CREATE FUNCTION api.update_branch(
    p_user_id INT, p_branch_id INT, p_name TEXT, p_address TEXT, p_phone TEXT,
    p_default_price_list_id INT, p_is_active BOOLEAN
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    IF NOT p_is_active AND NOT EXISTS (SELECT 1 FROM core.branch WHERE is_active AND branch_id <> p_branch_id) THEN
        RAISE EXCEPTION 'At least one branch must stay active' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.branch
       SET name = trim(p_name), address = p_address, phone = p_phone,
           default_price_list_id = p_default_price_list_id, is_active = p_is_active
     WHERE branch_id = p_branch_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Branch not found' USING ERRCODE = 'WP404'; END IF;
END$$;

-- =====================================================================
-- CATEGORIES, PRICE LISTS, REFILL MATERIALS
-- =====================================================================
CREATE VIEW api.v_categories AS
SELECT c.category_id, c.name, c.sort_order,
       (SELECT count(*) FROM core.product p WHERE p.category_id = c.category_id) AS products
  FROM core.product_category c;

CREATE FUNCTION api.upsert_category(p_user_id INT, p_category_id INT, p_name TEXT, p_sort_order INT DEFAULT 0)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    IF p_category_id IS NULL THEN
        INSERT INTO core.product_category (name, sort_order) VALUES (trim(p_name), COALESCE(p_sort_order, 0))
        RETURNING category_id INTO v_id;
    ELSE
        UPDATE core.product_category SET name = trim(p_name), sort_order = COALESCE(p_sort_order, 0)
         WHERE category_id = p_category_id RETURNING category_id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'Category not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A category called "%" already exists', p_name USING ERRCODE = 'WP409';
END$$;

CREATE VIEW api.v_price_lists AS
SELECT pl.price_list_id, pl.name, pl.is_active,
       (SELECT count(*) FROM core.price_list_item i WHERE i.price_list_id = pl.price_list_id) AS items,
       (SELECT count(*) FROM core.customer c WHERE c.price_list_id = pl.price_list_id AND c.is_active) AS customers,
       (SELECT string_agg(b.name, ', ') FROM core.branch b WHERE b.default_price_list_id = pl.price_list_id) AS default_for
  FROM core.price_list pl;

CREATE VIEW api.v_price_list_items AS
SELECT i.price_list_id, i.product_id, p.name AS product_name, p.kind, i.unit_price, i.deposit_amount, i.updated_at
  FROM core.price_list_item i
  JOIN core.product p USING (product_id);

CREATE FUNCTION api.create_price_list(p_user_id INT, p_name TEXT)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    INSERT INTO core.price_list (name) VALUES (trim(p_name)) RETURNING price_list_id INTO v_id;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A price list called "%" already exists', p_name USING ERRCODE = 'WP409';
END$$;

-- Remove a product's special price from a list (falls back to the normal price)
CREATE FUNCTION api.remove_price(p_user_id INT, p_price_list_id INT, p_product_id INT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    DELETE FROM core.price_list_item WHERE price_list_id = p_price_list_id AND product_id = p_product_id;
END$$;

CREATE VIEW api.v_product_materials AS
SELECT m.container_product_id, c.name AS container_name, m.material_product_id, p.name AS material_name, m.qty_per_unit
  FROM core.product_material m
  JOIN core.product c ON c.product_id = m.container_product_id
  JOIN core.product p ON p.product_id = m.material_product_id;

-- p_items: [{"material_product_id": 3, "qty_per_unit": 1}] - replaces the whole list
CREATE FUNCTION api.set_product_materials(p_user_id INT, p_container_product_id INT, p_items JSONB)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_item JSONB;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = p_container_product_id AND kind = 'CONTAINER') THEN
        RAISE EXCEPTION 'Materials can only be set for a bottle (container)' USING ERRCODE = 'WP422';
    END IF;
    DELETE FROM core.product_material WHERE container_product_id = p_container_product_id;
    FOR v_item IN SELECT value FROM jsonb_array_elements(COALESCE(p_items, '[]')) LOOP
        IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = (v_item->>'material_product_id')::INT AND kind = 'MATERIAL') THEN
            RAISE EXCEPTION 'Only material items (caps, seals...) can be used' USING ERRCODE = 'WP422';
        END IF;
        INSERT INTO core.product_material (container_product_id, material_product_id, qty_per_unit)
        VALUES (p_container_product_id, (v_item->>'material_product_id')::INT, (v_item->>'qty_per_unit')::INT);
    END LOOP;
END$$;

-- =====================================================================
-- CUSTOMERS
-- =====================================================================
-- more columns for the edit form (added at the end, as CREATE OR REPLACE VIEW requires)
CREATE OR REPLACE VIEW api.v_customer_overview AS
SELECT c.customer_id, c.code, c.branch_id, c.full_name, c.phone, c.alt_phone,
       c.customer_type, c.credit_limit, c.route_id, r.name AS route_name, c.is_active,
       a.balance                               AS account_balance,
       GREATEST(c.credit_limit - a.balance, 0) AS credit_available,
       COALESCE(bb.bottles_held, 0)            AS bottles_held,
       COALESCE(bb.deposit_held, 0)            AS deposit_held,
       ad.address_line, ad.area,
       ls.last_sale_at,
       COALESCE(bb.bottles_owned, 0)           AS bottles_owned,
       ad.landmark, c.notes, c.price_list_id, pl.name AS price_list_name
  FROM core.customer c
  JOIN core.customer_account a USING (customer_id)
  LEFT JOIN core.route r ON r.route_id = c.route_id
  LEFT JOIN core.price_list pl ON pl.price_list_id = c.price_list_id
  LEFT JOIN LATERAL (SELECT sum(qty_held) AS bottles_held, sum(deposit_held) AS deposit_held,
                            sum(owned_qty) AS bottles_owned
                       FROM core.customer_bottle_balance WHERE customer_id = c.customer_id) bb ON TRUE
  LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
  LEFT JOIN LATERAL (SELECT max(created_at) AS last_sale_at FROM core.sale
                      WHERE customer_id = c.customer_id AND status = 'COMPLETED') ls ON TRUE;

CREATE FUNCTION api.update_customer(
    p_user_id INT, p_customer_id BIGINT, p_full_name TEXT, p_phone TEXT, p_alt_phone TEXT,
    p_customer_type core.customer_type, p_credit_limit NUMERIC, p_price_list_id INT,
    p_route_id INT, p_notes TEXT, p_is_active BOOLEAN,
    p_address_line TEXT, p_area TEXT, p_landmark TEXT
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_cust  core.customer;
    v_phone TEXT := regexp_replace(COALESCE(p_phone, ''), '[^0-9+]', '', 'g');
    v_addr  BIGINT;
BEGIN
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    v_user := core.authorize(p_user_id, v_cust.branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);

    IF v_user.role = 'CASHIER' AND (COALESCE(p_credit_limit, 0) <> v_cust.credit_limit
                                    OR p_price_list_id IS DISTINCT FROM v_cust.price_list_id) THEN
        RAISE EXCEPTION 'Only a manager can change the credit limit or price list' USING ERRCODE = 'WP403';
    END IF;
    IF v_phone <> v_cust.phone AND EXISTS (SELECT 1 FROM core.customer
                                            WHERE phone = v_phone AND is_active AND customer_id <> p_customer_id) THEN
        RAISE EXCEPTION 'Another customer already has phone %', v_phone USING ERRCODE = 'WP409';
    END IF;
    IF v_cust.is_active AND NOT p_is_active THEN
        IF (SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id) <> 0 THEN
            RAISE EXCEPTION 'Clear the account balance before deactivating' USING ERRCODE = 'WP409';
        END IF;
        IF EXISTS (SELECT 1 FROM core.customer_bottle_balance WHERE customer_id = p_customer_id AND qty_held > 0) THEN
            RAISE EXCEPTION 'Take back our bottles before deactivating' USING ERRCODE = 'WP409';
        END IF;
        UPDATE core.recurring_order SET is_active = FALSE WHERE customer_id = p_customer_id;
    END IF;

    UPDATE core.customer
       SET full_name = trim(p_full_name), phone = v_phone,
           alt_phone = NULLIF(regexp_replace(COALESCE(p_alt_phone, ''), '[^0-9+]', '', 'g'), ''),
           customer_type = p_customer_type, credit_limit = COALESCE(p_credit_limit, 0),
           price_list_id = p_price_list_id, route_id = p_route_id, notes = p_notes, is_active = p_is_active
     WHERE customer_id = p_customer_id;

    IF COALESCE(trim(p_address_line), '') <> '' THEN
        SELECT address_id INTO v_addr FROM core.customer_address WHERE customer_id = p_customer_id AND is_default;
        IF v_addr IS NULL THEN
            INSERT INTO core.customer_address (customer_id, address_line, area, landmark, is_default)
            VALUES (p_customer_id, trim(p_address_line), p_area, p_landmark, TRUE);
        ELSE
            UPDATE core.customer_address SET address_line = trim(p_address_line), area = p_area, landmark = p_landmark
             WHERE address_id = v_addr;
        END IF;
    END IF;

    RETURN (SELECT to_jsonb(o) FROM api.v_customer_overview o WHERE o.customer_id = p_customer_id);
END$$;

-- Printable statement: money (with opening / running / closing balance) and bottles
CREATE FUNCTION api.customer_statement(p_user_id INT, p_customer_id BIGINT, p_from DATE, p_to DATE)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_open      NUMERIC(12,2);
    v_open_btl  INT;
    v_entries   JSONB;
    v_bottles   JSONB;
BEGIN
    PERFORM core.authorize(p_user_id, NULL);
    IF NOT EXISTS (SELECT 1 FROM core.customer WHERE customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404';
    END IF;
    IF p_to < p_from THEN
        RAISE EXCEPTION '"To" date is before "from" date' USING ERRCODE = 'WP422';
    END IF;

    SELECT COALESCE(sum(debit - credit), 0) INTO v_open
      FROM core.customer_ledger
     WHERE customer_id = p_customer_id AND (created_at AT TIME ZONE 'Asia/Karachi')::DATE < p_from;

    SELECT COALESCE(sum(qty_change), 0) INTO v_open_btl
      FROM core.customer_bottle_movement
     WHERE customer_id = p_customer_id AND (created_at AT TIME ZONE 'Asia/Karachi')::DATE < p_from;

    SELECT COALESCE(jsonb_agg(e ORDER BY e.entry_id), '[]') INTO v_entries
      FROM (
        SELECT l.entry_id, l.created_at, l.entry_type, l.ref_no, l.debit, l.credit,
               CASE
                 WHEN l.ref_type = 'SALE' AND l.entry_type = 'SALE' THEN
                      (SELECT string_agg(sl.qty || ' × ' || p.name, ', ' ORDER BY sl.line_no)
                         FROM core.sale_line sl JOIN core.product p USING (product_id) WHERE sl.sale_id = l.ref_id)
                 ELSE l.note
               END AS details,
               v_open + sum(l.debit - l.credit) OVER (ORDER BY l.entry_id) AS balance
          FROM core.customer_ledger l
         WHERE l.customer_id = p_customer_id
           AND (l.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN p_from AND p_to
      ) e;

    SELECT COALESCE(jsonb_agg(b ORDER BY b.movement_id), '[]') INTO v_bottles
      FROM (
        SELECT m.movement_id, m.created_at, m.movement_type, m.ref_no, p.name AS container,
               m.qty_change, m.deposit_change, m.owned_change,
               v_open_btl + sum(m.qty_change) OVER (ORDER BY m.movement_id) AS held_after
          FROM core.customer_bottle_movement m
          JOIN core.product p ON p.product_id = m.container_product_id
         WHERE m.customer_id = p_customer_id
           AND (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN p_from AND p_to
      ) b;

    RETURN jsonb_build_object(
        'customer', (SELECT to_jsonb(o) FROM api.v_customer_overview o WHERE o.customer_id = p_customer_id),
        'branch', (SELECT jsonb_build_object('name', b.name, 'address', b.address, 'phone', b.phone)
                     FROM core.customer c JOIN core.branch b USING (branch_id) WHERE c.customer_id = p_customer_id),
        'date_from', p_from, 'date_to', p_to,
        'opening_balance', v_open,
        'total_debit',  (SELECT COALESCE(sum((e->>'debit')::NUMERIC), 0)  FROM jsonb_array_elements(v_entries) e),
        'total_credit', (SELECT COALESCE(sum((e->>'credit')::NUMERIC), 0) FROM jsonb_array_elements(v_entries) e),
        'closing_balance', v_open + (SELECT COALESCE(sum((e->>'debit')::NUMERIC - (e->>'credit')::NUMERIC), 0)
                                       FROM jsonb_array_elements(v_entries) e),
        'entries', v_entries,
        'opening_bottles', v_open_btl,
        'bottle_movements', v_bottles,
        'closing_bottles', v_open_btl + (SELECT COALESCE(sum((b->>'qty_change')::INT), 0)
                                           FROM jsonb_array_elements(v_bottles) b)
    );
END$$;

-- =====================================================================
-- Grants: everything in api is for the app, nothing for PUBLIC
-- =====================================================================
REVOKE ALL ON FUNCTION core.assert_can_manage(core.app_user, core.app_user) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 13 applied.'
