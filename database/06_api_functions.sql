-- =====================================================================
-- 06_api_functions.sql : the only write path for the application
-- Every function:
--   * is SECURITY DEFINER (runs as water_owner, the app has no table rights)
--   * pins search_path (prevents search-path hijacking)
--   * takes p_user_id first and calls core.authorize()
--   * raises WPxxx SQLSTATEs (see 03_triggers.sql) for business errors
-- =====================================================================

-- =====================================================================
-- AUTH
-- =====================================================================
CREATE FUNCTION api.login(p_username TEXT, p_password TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_user core.app_user;
BEGIN
    SELECT * INTO v_user FROM core.app_user WHERE username = lower(trim(p_username));
    IF NOT FOUND OR NOT v_user.is_active
       OR v_user.password_hash <> crypt(p_password, v_user.password_hash) THEN
        RAISE EXCEPTION 'Invalid username or password' USING ERRCODE = 'WP401';
    END IF;

    RETURN jsonb_build_object(
        'user_id', v_user.user_id,
        'username', v_user.username,
        'full_name', v_user.full_name,
        'role', v_user.role,
        'default_branch_id', v_user.default_branch_id,
        'branches', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                              'branch_id', b.branch_id, 'code', b.code, 'name', b.name)
                              ORDER BY b.name), '[]')
                       FROM core.branch b
                      WHERE b.is_active
                        AND (v_user.role = 'OWNER' OR b.branch_id IN
                             (SELECT branch_id FROM core.user_branch WHERE user_id = v_user.user_id)))
    );
END$$;

-- =====================================================================
-- SETUP (owner / manager)
-- =====================================================================
CREATE FUNCTION api.create_branch(
    p_user_id INT, p_code TEXT, p_name TEXT,
    p_address TEXT DEFAULT NULL, p_phone TEXT DEFAULT NULL,
    p_default_price_list_id INT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    INSERT INTO core.branch (code, name, address, phone, default_price_list_id)
    VALUES (upper(trim(p_code)), trim(p_name), p_address, p_phone, p_default_price_list_id)
    RETURNING branch_id INTO v_id;
    RETURN v_id;
END$$;

CREATE FUNCTION api.create_user(
    p_user_id INT, p_username TEXT, p_password TEXT, p_full_name TEXT,
    p_role core.user_role, p_branch_ids INT[], p_phone TEXT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_actor core.app_user;
    v_id    INT;
    v_b     INT;
BEGIN
    v_actor := core.authorize(p_user_id, NULL, ARRAY['OWNER','MANAGER']::core.user_role[]);

    IF v_actor.role = 'MANAGER' AND p_role IN ('OWNER','MANAGER') THEN
        RAISE EXCEPTION 'Managers can only create cashiers and riders' USING ERRCODE = 'WP403';
    END IF;
    IF length(p_password) < 8 THEN
        RAISE EXCEPTION 'Password must be at least 8 characters' USING ERRCODE = 'WP422';
    END IF;
    IF p_role <> 'OWNER' AND COALESCE(cardinality(p_branch_ids), 0) = 0 THEN
        RAISE EXCEPTION 'At least one branch is required' USING ERRCODE = 'WP422';
    END IF;

    FOREACH v_b IN ARRAY COALESCE(p_branch_ids, '{}') LOOP
        PERFORM core.authorize(p_user_id, v_b);   -- manager may only assign own branches
    END LOOP;

    INSERT INTO core.app_user (username, full_name, phone, password_hash, role, default_branch_id)
    VALUES (lower(trim(p_username)), p_full_name, p_phone,
            crypt(p_password, gen_salt('bf', 10)), p_role, p_branch_ids[1])
    RETURNING user_id INTO v_id;

    INSERT INTO core.user_branch (user_id, branch_id)
    SELECT v_id, unnest(COALESCE(p_branch_ids, '{}'));

    -- riders get a vehicle stock location in their first branch
    IF p_role = 'RIDER' THEN
        INSERT INTO core.stock_location (branch_id, name, location_type, rider_user_id)
        VALUES (p_branch_ids[1], 'Vehicle - ' || p_full_name, 'VEHICLE', v_id);
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Username "%" is already taken', p_username USING ERRCODE = 'WP409';
END$$;

-- Insert or update a product by SKU
CREATE FUNCTION api.upsert_product(
    p_user_id INT, p_sku TEXT, p_name TEXT, p_kind core.product_kind,
    p_base_price NUMERIC, p_category_id INT DEFAULT NULL,
    p_container_product_id INT DEFAULT NULL, p_default_deposit NUMERIC DEFAULT 0,
    p_unit TEXT DEFAULT 'pcs', p_barcode TEXT DEFAULT NULL, p_is_active BOOLEAN DEFAULT TRUE
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);

    IF p_container_product_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM core.product WHERE product_id = p_container_product_id AND kind = 'CONTAINER') THEN
        RAISE EXCEPTION 'container_product_id must reference a CONTAINER product' USING ERRCODE = 'WP422';
    END IF;

    INSERT INTO core.product (sku, name, kind, base_price, category_id, container_product_id,
                              default_deposit, unit, barcode, is_active)
    VALUES (upper(trim(p_sku)), p_name, p_kind, p_base_price, p_category_id, p_container_product_id,
            COALESCE(p_default_deposit, 0), p_unit, p_barcode, p_is_active)
    ON CONFLICT (sku) DO UPDATE
       SET name = EXCLUDED.name, kind = EXCLUDED.kind, base_price = EXCLUDED.base_price,
           category_id = EXCLUDED.category_id, container_product_id = EXCLUDED.container_product_id,
           default_deposit = EXCLUDED.default_deposit, unit = EXCLUDED.unit,
           barcode = EXCLUDED.barcode, is_active = EXCLUDED.is_active
    RETURNING product_id INTO v_id;
    RETURN v_id;
END$$;

CREATE FUNCTION api.set_price(
    p_user_id INT, p_price_list_id INT, p_product_id INT,
    p_unit_price NUMERIC, p_deposit_amount NUMERIC DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    INSERT INTO core.price_list_item (price_list_id, product_id, unit_price, deposit_amount)
    VALUES (p_price_list_id, p_product_id, p_unit_price, p_deposit_amount)
    ON CONFLICT (price_list_id, product_id) DO UPDATE
       SET unit_price = EXCLUDED.unit_price, deposit_amount = EXCLUDED.deposit_amount;
END$$;

-- =====================================================================
-- CUSTOMERS
-- =====================================================================
CREATE FUNCTION api.create_customer(
    p_user_id INT, p_branch_id INT, p_full_name TEXT, p_phone TEXT,
    p_customer_type core.customer_type DEFAULT 'HOME',
    p_address_line TEXT DEFAULT NULL, p_area TEXT DEFAULT NULL, p_landmark TEXT DEFAULT NULL,
    p_credit_limit NUMERIC DEFAULT 0, p_price_list_id INT DEFAULT NULL,
    p_route_id INT DEFAULT NULL, p_alt_phone TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_id    BIGINT;
    v_code  TEXT;
    v_phone TEXT := regexp_replace(p_phone, '[^0-9+]', '', 'g');
BEGIN
    v_user := core.authorize(p_user_id, p_branch_id);

    IF p_credit_limit > 0 AND v_user.role NOT IN ('OWNER','MANAGER') THEN
        RAISE EXCEPTION 'Only managers can set a credit limit' USING ERRCODE = 'WP403';
    END IF;
    IF EXISTS (SELECT 1 FROM core.customer WHERE phone = v_phone AND is_active) THEN
        RAISE EXCEPTION 'A customer with phone % already exists', v_phone USING ERRCODE = 'WP409';
    END IF;

    v_code := core.next_doc_no(p_branch_id, 'C');
    INSERT INTO core.customer (code, branch_id, full_name, phone, alt_phone, customer_type,
                               price_list_id, credit_limit, route_id, notes, created_by)
    VALUES (v_code, p_branch_id, trim(p_full_name), v_phone,
            NULLIF(regexp_replace(COALESCE(p_alt_phone, ''), '[^0-9+]', '', 'g'), ''),
            p_customer_type, p_price_list_id, COALESCE(p_credit_limit, 0), p_route_id, p_notes, p_user_id)
    RETURNING customer_id INTO v_id;

    IF p_address_line IS NOT NULL THEN
        INSERT INTO core.customer_address (customer_id, address_line, area, landmark, is_default)
        VALUES (v_id, p_address_line, p_area, p_landmark, TRUE);
    END IF;

    RETURN jsonb_build_object('customer_id', v_id, 'code', v_code);
END$$;

-- Phone digits -> prefix / suffix match; text -> code or fuzzy name match
CREATE FUNCTION api.search_customers(
    p_user_id INT, p_branch_id INT, p_query TEXT, p_limit INT DEFAULT 20
) RETURNS SETOF api.v_customer_overview
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, api, public, pg_temp AS $$
DECLARE
    v_q TEXT := trim(p_query);
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    IF length(v_q) < 2 THEN
        RAISE EXCEPTION 'Type at least 2 characters' USING ERRCODE = 'WP422';
    END IF;

    IF v_q ~ '^[0-9+ -]+$' THEN
        v_q := regexp_replace(v_q, '[^0-9+]', '', 'g');
        RETURN QUERY
        SELECT * FROM api.v_customer_overview o
         WHERE o.is_active
           AND (o.phone LIKE v_q || '%' OR o.alt_phone LIKE v_q || '%'
                OR (length(v_q) >= 4 AND o.phone LIKE '%' || v_q))
         ORDER BY (o.branch_id = p_branch_id) DESC, o.full_name
         LIMIT p_limit;
    ELSE
        RETURN QUERY
        SELECT * FROM api.v_customer_overview o
         WHERE o.is_active
           AND (o.code = upper(v_q) OR o.full_name ILIKE '%' || v_q || '%'
                OR o.full_name % v_q OR o.area ILIKE '%' || v_q || '%')
         ORDER BY (o.code = upper(v_q)) DESC, (o.branch_id = p_branch_id) DESC,
                  similarity(o.full_name, v_q) DESC
         LIMIT p_limit;
    END IF;
END$$;

-- Migrating an existing register: opening money balance and bottles held
CREATE FUNCTION api.set_customer_opening(
    p_user_id INT, p_customer_id BIGINT, p_balance NUMERIC DEFAULT 0,
    p_container_product_id INT DEFAULT NULL, p_bottles_held INT DEFAULT 0,
    p_deposit_held NUMERIC DEFAULT 0
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_cust core.customer;
BEGIN
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize(p_user_id, v_cust.branch_id, ARRAY['OWNER','MANAGER']::core.user_role[]);

    IF EXISTS (SELECT 1 FROM core.customer_ledger WHERE customer_id = p_customer_id)
       OR EXISTS (SELECT 1 FROM core.customer_bottle_movement WHERE customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'Customer already has transactions; use an adjustment instead' USING ERRCODE = 'WP409';
    END IF;

    IF p_balance <> 0 THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, debit, credit, note, created_by)
        VALUES (p_customer_id, v_cust.branch_id, 'OPENING',
                GREATEST(p_balance, 0), GREATEST(-p_balance, 0), 'Opening balance', p_user_id);
    END IF;

    IF p_bottles_held > 0 OR p_deposit_held > 0 THEN
        IF p_container_product_id IS NULL THEN
            RAISE EXCEPTION 'container_product_id is required for opening bottles' USING ERRCODE = 'WP422';
        END IF;
        INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id,
                    movement_type, qty_change, deposit_change, note, created_by)
        VALUES (p_customer_id, v_cust.branch_id, p_container_product_id,
                'OPENING', p_bottles_held, p_deposit_held, 'Opening bottles', p_user_id);
    END IF;

    RETURN (SELECT to_jsonb(o) FROM api.v_customer_overview o WHERE o.customer_id = p_customer_id);
END$$;

-- =====================================================================
-- POS CATALOGUE (prices resolved for this branch / customer)
-- =====================================================================
CREATE FUNCTION api.get_pos_products(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT DEFAULT NULL
) RETURNS TABLE (
    product_id INT, sku TEXT, name TEXT, kind core.product_kind, category_name TEXT,
    unit_price NUMERIC, deposit_per_bottle NUMERIC, bottle_price NUMERIC, available_qty INT
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    v_loc := core.store_location(p_branch_id);

    RETURN QUERY
    SELECT p.product_id, p.sku, p.name, p.kind, pc.name,
           pr.unit_price,
           cp.deposit_amount,
           cp.unit_price,
           COALESCE((SELECT sb.qty FROM core.stock_balance sb
                      WHERE sb.location_id = v_loc
                        AND sb.product_id = COALESCE(p.container_product_id, p.product_id)
                        AND sb.stock_state = CASE p.kind
                                               WHEN 'WATER_RETURNABLE' THEN 'FILLED'::core.stock_state
                                               WHEN 'CONTAINER'        THEN 'EMPTY'::core.stock_state
                                               ELSE 'GOOD'::core.stock_state END), 0)
      FROM core.product p
      LEFT JOIN core.product_category pc USING (category_id)
      CROSS JOIN LATERAL core.resolve_price(p.product_id, p_branch_id, p_customer_id) pr
      LEFT JOIN LATERAL core.resolve_price(p.container_product_id, p_branch_id, p_customer_id) cp
             ON p.container_product_id IS NOT NULL
     WHERE p.is_active AND p.kind <> 'MATERIAL'
     ORDER BY pc.sort_order NULLS LAST, p.name;
END$$;

-- =====================================================================
-- SALE
-- p_lines   : [{"product_id":1, "qty":2, "empties_returned":1,
--               "issue_mode":"DEPOSIT", "discount":0, "unit_price":120}]
--             unit_price is an override (manager/owner only).
--             issue_mode applies to bottles going out without an empty back:
--               DEPOSIT (default with customer) | LOAN | SOLD (default walk-in)
-- p_payments: [{"method":"CASH","amount":500,"reference":null}]
-- Walk-in (no customer) must pay exactly the grand total.
-- Registered customers may pay partly (credit limit checked) or overpay
-- (the extra becomes advance).
-- =====================================================================
CREATE FUNCTION api.create_sale(
    p_user_id         INT,
    p_branch_id       INT,
    p_idempotency_key UUID,
    p_lines           JSONB,
    p_customer_id     BIGINT DEFAULT NULL,
    p_payments        JSONB DEFAULT '[]',
    p_discount        NUMERIC DEFAULT 0,
    p_channel         core.sale_channel DEFAULT 'COUNTER',
    p_location_id     INT DEFAULT NULL,
    p_notes           TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user       core.app_user;
    v_sale_id    BIGINT;
    v_inv        TEXT;
    v_cust       core.customer;
    v_balance    NUMERIC(12,2);
    v_loc        INT;
    v_line       JSONB;
    v_calc       JSONB := '[]';
    v_prod       core.product;
    v_qty        INT;
    v_empties    INT;
    v_issued     INT;
    v_mode       core.bottle_issue_mode;
    v_price      NUMERIC(12,2);
    v_dummy      NUMERIC(12,2);
    v_disc       NUMERIC(12,2);
    v_c_price    NUMERIC(12,2);
    v_c_dep      NUMERIC(12,2);
    v_dep_per    NUMERIC(12,2);
    v_bottle_prc NUMERIC(12,2);
    v_subtotal   NUMERIC(12,2) := 0;
    v_disc_total NUMERIC(12,2) := COALESCE(p_discount, 0);
    v_dep_total  NUMERIC(12,2) := 0;
    v_grand      NUMERIC(12,2);
    v_paid       NUMERIC(12,2) := 0;
    v_pay        JSONB;
    v_new_bal    NUMERIC(12,2);
    r            RECORD;
BEGIN
    v_user := core.authorize(p_user_id, p_branch_id);

    -- ---------- idempotent replay ----------
    SELECT sale_id INTO v_sale_id FROM core.sale WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN core.sale_receipt(v_sale_id) || '{"replayed": true}';
    END IF;

    -- ---------- header validation ----------
    IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
        RAISE EXCEPTION 'Sale must have at least one line' USING ERRCODE = 'WP422';
    END IF;
    IF jsonb_typeof(COALESCE(p_payments, '[]')) <> 'array' THEN
        RAISE EXCEPTION 'payments must be an array' USING ERRCODE = 'WP422';
    END IF;
    IF v_disc_total < 0 THEN
        RAISE EXCEPTION 'Discount cannot be negative' USING ERRCODE = 'WP422';
    END IF;

    IF p_location_id IS NULL THEN
        v_loc := core.store_location(p_branch_id);
    ELSE
        SELECT location_id INTO v_loc FROM core.stock_location
         WHERE location_id = p_location_id AND branch_id = p_branch_id AND is_active;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Location % does not belong to this branch', p_location_id USING ERRCODE = 'WP422';
        END IF;
    END IF;

    IF p_customer_id IS NOT NULL THEN
        SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
        IF NOT FOUND OR NOT v_cust.is_active THEN
            RAISE EXCEPTION 'Customer not found or inactive' USING ERRCODE = 'WP404';
        END IF;
        -- lock the account row: serialises concurrent credit checks for this customer
        SELECT balance INTO v_balance FROM core.customer_account
         WHERE customer_id = p_customer_id FOR UPDATE;
    END IF;

    -- ---------- pass 1: price & validate every line ----------
    FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
        SELECT * INTO v_prod FROM core.product
         WHERE product_id = (v_line->>'product_id')::INT AND is_active;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product % not found or inactive', v_line->>'product_id' USING ERRCODE = 'WP404';
        END IF;
        IF v_prod.kind = 'MATERIAL' THEN
            RAISE EXCEPTION '% is a material and cannot be sold', v_prod.name USING ERRCODE = 'WP422';
        END IF;

        v_qty     := COALESCE((v_line->>'qty')::INT, 0);
        v_empties := COALESCE((v_line->>'empties_returned')::INT, 0);
        v_disc    := COALESCE((v_line->>'discount')::NUMERIC, 0);
        IF v_qty <= 0 OR v_empties < 0 OR v_disc < 0 THEN
            RAISE EXCEPTION 'Invalid qty / empties / discount for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;

        SELECT unit_price INTO v_price FROM core.resolve_price(v_prod.product_id, p_branch_id, p_customer_id);
        IF v_line ? 'unit_price' AND (v_line->>'unit_price')::NUMERIC <> v_price THEN
            IF v_user.role NOT IN ('OWNER','MANAGER') THEN
                RAISE EXCEPTION 'Price override requires a manager' USING ERRCODE = 'WP403';
            END IF;
            v_price := (v_line->>'unit_price')::NUMERIC;
        END IF;
        IF v_qty * v_price - v_disc < 0 THEN
            RAISE EXCEPTION 'Discount larger than line value for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;

        v_issued := 0; v_mode := NULL; v_dep_per := 0; v_bottle_prc := 0;

        IF v_prod.kind = 'WATER_RETURNABLE' THEN
            v_issued := GREATEST(v_qty - v_empties, 0);
            IF v_empties > v_qty AND p_customer_id IS NULL THEN
                RAISE EXCEPTION 'Select the customer to return extra bottles' USING ERRCODE = 'WP422';
            END IF;
            IF v_issued > 0 THEN
                v_mode := COALESCE((v_line->>'issue_mode')::core.bottle_issue_mode,
                                   CASE WHEN p_customer_id IS NULL THEN 'SOLD' ELSE 'DEPOSIT' END::core.bottle_issue_mode);
                IF v_mode IN ('DEPOSIT','LOAN') AND p_customer_id IS NULL THEN
                    RAISE EXCEPTION 'Bottles on % need a registered customer', v_mode USING ERRCODE = 'WP422';
                END IF;
                SELECT unit_price, deposit_amount INTO v_c_price, v_c_dep
                  FROM core.resolve_price(v_prod.container_product_id, p_branch_id, p_customer_id);
                IF v_mode = 'DEPOSIT' THEN v_dep_per := v_c_dep;    END IF;
                IF v_mode = 'SOLD'    THEN v_bottle_prc := v_c_price; END IF;
            END IF;
        ELSIF v_empties > 0 THEN
            RAISE EXCEPTION 'Empties can only be returned on returnable water lines' USING ERRCODE = 'WP422';
        END IF;

        v_subtotal   := v_subtotal + v_qty * v_price + v_issued * v_bottle_prc;
        v_disc_total := v_disc_total + v_disc;
        v_dep_total  := v_dep_total + v_issued * v_dep_per;

        v_calc := v_calc || jsonb_build_object(
            'product_id', v_prod.product_id, 'kind', v_prod.kind,
            'container_id', v_prod.container_product_id,
            'qty', v_qty, 'unit_price', v_price, 'discount', v_disc,
            'empties', v_empties, 'issued', v_issued, 'mode', v_mode,
            'dep_per', v_dep_per, 'bottle_price', v_bottle_prc);
    END LOOP;

    IF v_subtotal - v_disc_total < 0 THEN
        RAISE EXCEPTION 'Discount exceeds sale value' USING ERRCODE = 'WP422';
    END IF;
    v_grand := v_subtotal - v_disc_total + v_dep_total;

    -- ---------- payments & credit ----------
    FOR v_pay IN SELECT value FROM jsonb_array_elements(COALESCE(p_payments, '[]')) LOOP
        IF COALESCE((v_pay->>'amount')::NUMERIC, 0) <= 0 THEN
            RAISE EXCEPTION 'Payment amount must be positive' USING ERRCODE = 'WP422';
        END IF;
        PERFORM (v_pay->>'method')::core.payment_method;   -- validates the method
        v_paid := v_paid + (v_pay->>'amount')::NUMERIC;
    END LOOP;

    IF p_customer_id IS NULL THEN
        IF v_paid <> v_grand THEN
            RAISE EXCEPTION 'Walk-in sale must be paid in full: total %, received %', v_grand, v_paid
                  USING ERRCODE = 'WP422';
        END IF;
    ELSE
        v_new_bal := v_balance + v_grand - v_paid;
        IF v_new_bal > v_cust.credit_limit AND v_new_bal > v_balance THEN
            RAISE EXCEPTION 'Credit limit exceeded: limit %, balance after sale would be %',
                  v_cust.credit_limit, v_new_bal USING ERRCODE = 'WP402';
        END IF;
    END IF;

    -- ---------- header (concurrent duplicate key -> return the winner) ----------
    BEGIN
        v_inv := core.next_doc_no(p_branch_id, 'INV');
        INSERT INTO core.sale (invoice_no, branch_id, location_id, channel, customer_id, cashier_id,
                               subtotal, discount_total, deposit_total, grand_total,
                               paid_amount, balance_due, idempotency_key, notes)
        VALUES (v_inv, p_branch_id, v_loc, p_channel, p_customer_id, p_user_id,
                v_subtotal, v_disc_total, v_dep_total, v_grand,
                v_paid, v_grand - v_paid, p_idempotency_key, p_notes)
        RETURNING sale_id INTO v_sale_id;
    EXCEPTION WHEN unique_violation THEN
        SELECT sale_id INTO v_sale_id FROM core.sale WHERE idempotency_key = p_idempotency_key;
        IF FOUND THEN
            RETURN core.sale_receipt(v_sale_id) || '{"replayed": true}';
        END IF;
        RAISE;
    END;

    -- ---------- pass 2: lines, stock, bottles ----------
    FOR r IN SELECT value AS l, ordinality AS n FROM jsonb_array_elements(v_calc) WITH ORDINALITY LOOP
        INSERT INTO core.sale_line (sale_id, line_no, product_id, qty, unit_price, line_discount, line_amount,
                                    empties_returned, bottles_issued, issue_mode,
                                    deposit_per_bottle, deposit_amount, bottle_price, bottle_amount)
        VALUES (v_sale_id, r.n, (r.l->>'product_id')::INT, (r.l->>'qty')::INT,
                (r.l->>'unit_price')::NUMERIC, (r.l->>'discount')::NUMERIC,
                (r.l->>'qty')::INT * (r.l->>'unit_price')::NUMERIC - (r.l->>'discount')::NUMERIC,
                (r.l->>'empties')::INT, (r.l->>'issued')::INT, (r.l->>'mode')::core.bottle_issue_mode,
                (r.l->>'dep_per')::NUMERIC, (r.l->>'issued')::INT * (r.l->>'dep_per')::NUMERIC,
                (r.l->>'bottle_price')::NUMERIC, (r.l->>'issued')::INT * (r.l->>'bottle_price')::NUMERIC);

        CASE r.l->>'kind'
        WHEN 'WATER_RETURNABLE' THEN
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'FILLED',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'EMPTY',
                                    (r.l->>'empties')::INT, 'EMPTY_RETURN', 'SALE', v_sale_id, v_inv, p_user_id);

            IF p_customer_id IS NOT NULL AND (r.l->>'qty')::INT <> (r.l->>'empties')::INT THEN
                INSERT INTO core.customer_bottle_movement
                       (customer_id, branch_id, container_product_id, movement_type,
                        qty_change, deposit_change, owned_change, ref_type, ref_id, ref_no, created_by)
                VALUES (p_customer_id, p_branch_id, (r.l->>'container_id')::INT,
                        CASE WHEN (r.l->>'issued')::INT > 0 THEN 'ISSUE' ELSE 'RETURN' END::core.bottle_move_type,
                        CASE WHEN r.l->>'mode' = 'SOLD' THEN 0
                             ELSE (r.l->>'qty')::INT - (r.l->>'empties')::INT END,
                        (r.l->>'issued')::INT * (r.l->>'dep_per')::NUMERIC,
                        CASE WHEN r.l->>'mode' = 'SOLD' THEN (r.l->>'issued')::INT ELSE 0 END,
                        'SALE', v_sale_id, v_inv, p_user_id);
            END IF;
        WHEN 'CONTAINER' THEN
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'product_id')::INT, 'EMPTY',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
            IF p_customer_id IS NOT NULL THEN
                INSERT INTO core.customer_bottle_movement
                       (customer_id, branch_id, container_product_id, movement_type, owned_change,
                        ref_type, ref_id, ref_no, created_by)
                VALUES (p_customer_id, p_branch_id, (r.l->>'product_id')::INT, 'ISSUE',
                        (r.l->>'qty')::INT, 'SALE', v_sale_id, v_inv, p_user_id);
            END IF;
        ELSE
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'product_id')::INT, 'GOOD',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
        END CASE;
    END LOOP;

    -- ---------- payments + customer ledger ----------
    IF p_customer_id IS NOT NULL AND v_grand > 0 THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, debit,
                                          ref_type, ref_id, ref_no, created_by)
        VALUES (p_customer_id, p_branch_id, 'SALE', v_grand, 'SALE', v_sale_id, v_inv, p_user_id);
    END IF;

    FOR v_pay IN SELECT value FROM jsonb_array_elements(COALESCE(p_payments, '[]')) LOOP
        WITH ins AS (
            INSERT INTO core.payment (branch_id, customer_id, sale_id, amount, method, reference, received_by)
            VALUES (p_branch_id, p_customer_id, v_sale_id, (v_pay->>'amount')::NUMERIC,
                    (v_pay->>'method')::core.payment_method, v_pay->>'reference', p_user_id)
            RETURNING payment_id, amount, method
        )
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit,
                                          ref_type, ref_id, ref_no, note, created_by)
        SELECT p_customer_id, p_branch_id, 'PAYMENT', ins.amount,
               'PAYMENT', ins.payment_id, v_inv, ins.method::TEXT, p_user_id
          FROM ins
         WHERE p_customer_id IS NOT NULL;
    END LOOP;

    RETURN core.sale_receipt(v_sale_id);
END$$;

-- =====================================================================
-- VOID SALE (manager / owner). Everything is reversed with new rows.
-- Payments taken with the sale are treated as refunded.
-- =====================================================================
CREATE FUNCTION api.void_sale(p_user_id INT, p_sale_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_sale core.sale;
    v_user core.app_user;
    r      RECORD;
BEGIN
    SELECT * INTO v_sale FROM core.sale WHERE sale_id = p_sale_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Sale not found' USING ERRCODE = 'WP404'; END IF;

    v_user := core.authorize(p_user_id, v_sale.branch_id, ARRAY['OWNER','MANAGER']::core.user_role[]);

    IF v_sale.status = 'VOID' THEN
        RAISE EXCEPTION 'Sale % is already void', v_sale.invoice_no USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'A reason is required to void a sale' USING ERRCODE = 'WP422';
    END IF;
    IF v_user.role = 'MANAGER' AND v_sale.business_date <> current_date THEN
        RAISE EXCEPTION 'Managers can only void same-day sales' USING ERRCODE = 'WP403';
    END IF;

    FOR r IN SELECT * FROM core.stock_movement WHERE ref_type = 'SALE' AND ref_id = p_sale_id LOOP
        PERFORM core.move_stock(r.branch_id, r.location_id, r.product_id, r.stock_state,
                                -r.qty_change, 'VOID_REVERSAL', 'SALE', p_sale_id, v_sale.invoice_no,
                                p_user_id, 'Void: ' || p_reason);
    END LOOP;

    INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id, movement_type,
                qty_change, deposit_change, owned_change, ref_type, ref_id, ref_no, note, created_by)
    SELECT customer_id, branch_id, container_product_id, 'VOID',
           -qty_change, -deposit_change, -owned_change, 'SALE', p_sale_id, v_sale.invoice_no,
           'Void: ' || p_reason, p_user_id
      FROM core.customer_bottle_movement
     WHERE ref_type = 'SALE' AND ref_id = p_sale_id;

    IF v_sale.customer_id IS NOT NULL THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit,
                                          ref_type, ref_id, ref_no, note, created_by)
        SELECT v_sale.customer_id, v_sale.branch_id, 'VOID', v_sale.grand_total,
               'SALE', p_sale_id, v_sale.invoice_no, 'Void: ' || p_reason, p_user_id
         WHERE v_sale.grand_total > 0;

        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, debit,
                                          ref_type, ref_id, ref_no, note, created_by)
        SELECT v_sale.customer_id, v_sale.branch_id, 'VOID', amount,
               'PAYMENT', payment_id, v_sale.invoice_no, 'Refund on void', p_user_id
          FROM core.payment WHERE sale_id = p_sale_id AND status = 'COMPLETED';
    END IF;

    UPDATE core.payment SET status = 'VOID' WHERE sale_id = p_sale_id AND status = 'COMPLETED';
    UPDATE core.sale SET status = 'VOID', void_reason = p_reason, voided_by = p_user_id, voided_at = now()
     WHERE sale_id = p_sale_id;

    RETURN core.sale_receipt(p_sale_id);
END$$;

-- =====================================================================
-- PAYMENT received against a customer's account (khata)
-- =====================================================================
CREATE FUNCTION api.receive_payment(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_amount NUMERIC,
    p_method core.payment_method, p_idempotency_key UUID,
    p_reference TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_pay_id BIGINT;
    v_no     TEXT;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);

    SELECT payment_id INTO v_pay_id FROM core.payment WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN jsonb_build_object('payment_id', v_pay_id, 'replayed', true,
               'balance', (SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id));
    END IF;

    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = 'WP422';
    END IF;
    PERFORM 1 FROM core.customer_account WHERE customer_id = p_customer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;

    v_no := core.next_doc_no(p_branch_id, 'RCP');
    INSERT INTO core.payment (branch_id, customer_id, amount, method, reference, received_by,
                              idempotency_key, notes)
    VALUES (p_branch_id, p_customer_id, p_amount, p_method, p_reference, p_user_id,
            p_idempotency_key, p_notes)
    RETURNING payment_id INTO v_pay_id;

    INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit,
                                      ref_type, ref_id, ref_no, note, created_by)
    VALUES (p_customer_id, p_branch_id, 'PAYMENT', p_amount, 'PAYMENT', v_pay_id, v_no,
            p_method::TEXT, p_user_id);

    RETURN jsonb_build_object('payment_id', v_pay_id, 'receipt_no', v_no, 'amount', p_amount,
           'balance', (SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id));
END$$;

-- =====================================================================
-- BOTTLE RETURN without a purchase (customer stops service, etc.)
-- Deposit refunded proportionally: deposit_held * qty / qty_held
-- =====================================================================
CREATE FUNCTION api.return_bottles(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_container_product_id INT,
    p_qty INT, p_damaged_qty INT DEFAULT 0, p_refund_method core.refund_method DEFAULT 'NONE',
    p_idempotency_key UUID DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_bal    core.customer_bottle_balance;
    v_refund NUMERIC(12,2) := 0;
    v_no     TEXT;
    v_id     BIGINT;
    v_loc    INT := core.store_location(p_branch_id);
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);

    IF p_idempotency_key IS NOT NULL THEN
        SELECT return_id INTO v_id FROM core.bottle_return WHERE idempotency_key = p_idempotency_key;
        IF FOUND THEN RETURN jsonb_build_object('return_id', v_id, 'replayed', true); END IF;
    END IF;

    SELECT * INTO v_bal FROM core.customer_bottle_balance
     WHERE customer_id = p_customer_id AND container_product_id = p_container_product_id FOR UPDATE;
    IF NOT FOUND OR v_bal.qty_held < p_qty THEN
        RAISE EXCEPTION 'Customer holds only % bottle(s)', COALESCE(v_bal.qty_held, 0) USING ERRCODE = 'WP409';
    END IF;
    IF p_qty <= 0 OR p_damaged_qty < 0 OR p_damaged_qty > p_qty THEN
        RAISE EXCEPTION 'Invalid quantities' USING ERRCODE = 'WP422';
    END IF;

    IF p_refund_method <> 'NONE' THEN
        v_refund := round(v_bal.deposit_held * p_qty / v_bal.qty_held, 2);
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'RET');
    INSERT INTO core.bottle_return (return_no, branch_id, location_id, customer_id, container_product_id,
                qty, damaged_qty, deposit_refunded, refund_method, idempotency_key, notes, created_by)
    VALUES (v_no, p_branch_id, v_loc, p_customer_id, p_container_product_id,
            p_qty, p_damaged_qty, v_refund, p_refund_method, p_idempotency_key, p_notes, p_user_id)
    RETURNING return_id INTO v_id;

    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'EMPTY',
                            p_qty - p_damaged_qty, 'EMPTY_RETURN', 'RETURN', v_id, v_no, p_user_id);
    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'DAMAGED',
                            p_damaged_qty, 'EMPTY_RETURN', 'RETURN', v_id, v_no, p_user_id);

    INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id, movement_type,
                qty_change, deposit_change, ref_type, ref_id, ref_no, created_by)
    VALUES (p_customer_id, p_branch_id, p_container_product_id, 'RETURN',
            -p_qty, -v_refund, 'RETURN', v_id, v_no, p_user_id);

    IF p_refund_method = 'ACCOUNT' AND v_refund > 0 THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit,
                                          ref_type, ref_id, ref_no, created_by)
        VALUES (p_customer_id, p_branch_id, 'DEPOSIT_REFUND', v_refund, 'RETURN', v_id, v_no, p_user_id);
    END IF;

    RETURN jsonb_build_object('return_id', v_id, 'return_no', v_no,
                              'deposit_refunded', v_refund, 'refund_method', p_refund_method,
                              'bottles_still_held', v_bal.qty_held - p_qty);
END$$;

-- =====================================================================
-- STOCK
-- =====================================================================

-- Refilling: EMPTY -> FILLED, consumes materials from the BOM
CREATE FUNCTION api.record_refill(
    p_user_id INT, p_branch_id INT, p_container_product_id INT, p_qty INT, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT := core.store_location(p_branch_id);
    v_id  BIGINT;
    v_no  TEXT;
    m     RECORD;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF p_qty IS NULL OR p_qty <= 0 THEN
        RAISE EXCEPTION 'Quantity must be positive' USING ERRCODE = 'WP422';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = p_container_product_id AND kind = 'CONTAINER') THEN
        RAISE EXCEPTION 'Product is not a returnable container' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'RF');
    INSERT INTO core.refill_batch (batch_no, branch_id, location_id, container_product_id, qty, notes, created_by)
    VALUES (v_no, p_branch_id, v_loc, p_container_product_id, p_qty, p_notes, p_user_id)
    RETURNING batch_id INTO v_id;

    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'EMPTY',  -p_qty,
                            'REFILL_CONSUME', 'REFILL', v_id, v_no, p_user_id);
    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'FILLED',  p_qty,
                            'REFILL_PRODUCE', 'REFILL', v_id, v_no, p_user_id);

    FOR m IN SELECT material_product_id, qty_per_unit FROM core.product_material
              WHERE container_product_id = p_container_product_id LOOP
        PERFORM core.move_stock(p_branch_id, v_loc, m.material_product_id, 'GOOD', -(p_qty * m.qty_per_unit),
                                'MATERIAL_CONSUME', 'REFILL', v_id, v_no, p_user_id);
    END LOOP;

    RETURN jsonb_build_object('batch_id', v_id, 'batch_no', v_no, 'qty', p_qty);
END$$;

-- Goods received (purchase of bottles, packs, caps)
-- p_items: [{"product_id":1, "qty":100, "state":"EMPTY"}]
CREATE FUNCTION api.receive_stock(
    p_user_id INT, p_branch_id INT, p_items JSONB,
    p_reference TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc   INT := core.store_location(p_branch_id);
    v_no    TEXT;
    v_item  JSONB;
    v_prod  core.product;
    v_state core.stock_state;
    v_qty   INT;
    v_n     INT := 0;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER']::core.user_role[]);
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'No items' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'GRN');
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
        SELECT * INTO v_prod FROM core.product WHERE product_id = (v_item->>'product_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Product % not found', v_item->>'product_id' USING ERRCODE = 'WP404'; END IF;
        IF v_prod.kind = 'WATER_RETURNABLE' THEN
            RAISE EXCEPTION 'Receive the container product, not the water product' USING ERRCODE = 'WP422';
        END IF;

        v_qty   := (v_item->>'qty')::INT;
        v_state := COALESCE((v_item->>'state')::core.stock_state,
                            CASE WHEN v_prod.kind = 'CONTAINER' THEN 'EMPTY' ELSE 'GOOD' END::core.stock_state);
        IF v_qty IS NULL OR v_qty <= 0 THEN
            RAISE EXCEPTION 'Quantity must be positive for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;
        IF (v_prod.kind = 'CONTAINER') <> (v_state IN ('FILLED','EMPTY','DAMAGED')) THEN
            RAISE EXCEPTION 'State % is not valid for %', v_state, v_prod.name USING ERRCODE = 'WP422';
        END IF;

        PERFORM core.move_stock(p_branch_id, v_loc, v_prod.product_id, v_state, v_qty,
                                'PURCHASE', 'GRN', NULL, v_no, p_user_id,
                                concat_ws(' | ', p_reference, p_notes));
        v_n := v_n + 1;
    END LOOP;

    RETURN jsonb_build_object('grn_no', v_no, 'lines', v_n);
END$$;

-- Manual correction: ADJUSTMENT / OPENING (signed qty) or DAMAGE (moves to DAMAGED)
CREATE FUNCTION api.adjust_stock(
    p_user_id INT, p_branch_id INT, p_product_id INT, p_state core.stock_state,
    p_qty INT, p_reason TEXT, p_type core.movement_type DEFAULT 'ADJUSTMENT'
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT := core.store_location(p_branch_id);
    v_no  TEXT;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER']::core.user_role[]);
    IF p_type NOT IN ('ADJUSTMENT','OPENING','DAMAGE') THEN
        RAISE EXCEPTION 'Type must be ADJUSTMENT, OPENING or DAMAGE' USING ERRCODE = 'WP422';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' OR COALESCE(p_qty, 0) = 0 THEN
        RAISE EXCEPTION 'Reason and non-zero quantity are required' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'ADJ');
    IF p_type = 'DAMAGE' THEN
        IF p_qty < 0 OR p_state = 'DAMAGED' THEN
            RAISE EXCEPTION 'DAMAGE needs a positive qty from a non-damaged state' USING ERRCODE = 'WP422';
        END IF;
        PERFORM core.move_stock(p_branch_id, v_loc, p_product_id, p_state, -p_qty,
                                'DAMAGE', 'ADJ', NULL, v_no, p_user_id, p_reason);
        PERFORM core.move_stock(p_branch_id, v_loc, p_product_id, 'DAMAGED', p_qty,
                                'DAMAGE', 'ADJ', NULL, v_no, p_user_id, p_reason);
    ELSE
        PERFORM core.move_stock(p_branch_id, v_loc, p_product_id, p_state, p_qty,
                                p_type, 'ADJ', NULL, v_no, p_user_id, p_reason);
    END IF;
    RETURN jsonb_build_object('adjustment_no', v_no);
END$$;

-- =====================================================================
-- REPORTS
-- =====================================================================
CREATE FUNCTION api.refresh_reports() RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = api, core, pg_temp AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY api.mv_monthly_branch_summary;
END$$;
