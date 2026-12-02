-- @check: SELECT to_regprocedure('api.save_bottle_size(integer,integer,text,numeric,numeric,numeric,numeric,integer,boolean)') IS NOT NULL
-- =====================================================================
-- 15_water_products.sql   (migration - applied by update.bat)
--   Water products setup:
--   * Bottle sizes (19L, 20L, ...): one place for refill price, new bottle + water
--     price, empty bottle price, deposit and minimum stock. The linked products
--     (refill, new bottle + water, empty bottle) are created and kept in sync.
--   * Other products (small / large bottled water, accessories, materials) with
--     price, unit and minimum stock.
--   * New product type WATER_NEW_BOTTLE: a filled bottle the customer buys and keeps.
--   * Low-stock list.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;

-- An enum value must be committed before it can be used, so this runs on its own
ALTER TYPE core.product_kind ADD VALUE IF NOT EXISTS 'WATER_NEW_BOTTLE' BEFORE 'CONTAINER';

BEGIN;

ALTER TABLE core.product ADD COLUMN min_stock INT NOT NULL DEFAULT 0 CHECK (min_stock >= 0);
ALTER TABLE core.product ADD COLUMN size_label TEXT;   -- bottles: "19L", "20L"
ALTER TABLE core.product DROP CONSTRAINT ck_water_has_container;
ALTER TABLE core.product ADD CONSTRAINT ck_water_has_container CHECK (
    (kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')) = (container_product_id IS NOT NULL));

UPDATE core.product SET size_label = NULLIF(trim(regexp_replace(name, '\s*(empty\s*)?bottle\s*$', '', 'i')), '')
 WHERE kind = 'CONTAINER' AND size_label IS NULL;

INSERT INTO core.product_category (name, sort_order)
SELECT v.name, v.sort_order
  FROM (VALUES ('Refill', 1), ('Bottles', 2), ('Small bottled water', 3), ('Large bottled water', 4),
               ('Accessories', 6), ('Refill materials', 9)) AS v(name, sort_order)
 WHERE NOT EXISTS (SELECT 1 FROM core.product_category c WHERE lower(c.name) = lower(v.name));

-- ---------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------
CREATE FUNCTION core.category_id(p_name TEXT) RETURNS INT
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    IF COALESCE(trim(p_name), '') = '' THEN RETURN NULL; END IF;
    SELECT category_id INTO v_id FROM core.product_category WHERE lower(name) = lower(trim(p_name));
    IF v_id IS NULL THEN
        INSERT INTO core.product_category (name, sort_order) VALUES (trim(p_name), 50) RETURNING category_id INTO v_id;
    END IF;
    RETURN v_id;
END$$;

-- A free SKU built from a prefix and a label: W19L, W19L-2, ...
CREATE FUNCTION core.free_sku(p_prefix TEXT, p_label TEXT) RETURNS TEXT
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
DECLARE
    v_base TEXT := p_prefix || upper(regexp_replace(COALESCE(p_label, ''), '[^A-Za-z0-9]', '', 'g'));
    v_sku  TEXT := v_base;
    v_n    INT := 1;
BEGIN
    WHILE EXISTS (SELECT 1 FROM core.product WHERE sku = v_sku) LOOP
        v_n := v_n + 1;
        v_sku := v_base || '-' || v_n;
    END LOOP;
    RETURN v_sku;
END$$;

-- ---------------------------------------------------------------------
-- Bottle sizes
-- ---------------------------------------------------------------------
CREATE VIEW api.v_bottle_sizes AS
SELECT c.product_id AS container_product_id,
       COALESCE(c.size_label, c.name) AS size_label,
       c.name AS bottle_name, c.sku AS bottle_sku,
       c.base_price AS empty_bottle_price,
       c.default_deposit AS deposit,
       c.min_stock,
       c.is_active,
       r.product_id AS refill_product_id, r.name AS refill_name, r.base_price AS refill_price,
       n.product_id AS new_bottle_product_id, n.name AS new_bottle_name, n.base_price AS new_bottle_price,
       COALESCE(n.is_active, FALSE) AS new_bottle_active
  FROM core.product c
  LEFT JOIN LATERAL (SELECT * FROM core.product x WHERE x.container_product_id = c.product_id
                        AND x.kind = 'WATER_RETURNABLE' ORDER BY x.is_active DESC, x.product_id LIMIT 1) r ON TRUE
  LEFT JOIN LATERAL (SELECT * FROM core.product x WHERE x.container_product_id = c.product_id
                        AND x.kind = 'WATER_NEW_BOTTLE' ORDER BY x.is_active DESC, x.product_id LIMIT 1) n ON TRUE
 WHERE c.kind = 'CONTAINER';

-- Create or update a bottle size and its linked products.
-- p_new_bottle_price NULL = this size is not sold as "new bottle + water".
CREATE FUNCTION api.save_bottle_size(
    p_user_id INT, p_container_product_id INT, p_size_label TEXT,
    p_refill_price NUMERIC, p_deposit NUMERIC, p_empty_bottle_price NUMERIC, p_new_bottle_price NUMERIC,
    p_min_stock INT, p_is_active BOOLEAN
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_label  TEXT := trim(p_size_label);
    v_cont   INT := p_container_product_id;
    v_refill INT;
    v_new    INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    IF COALESCE(v_label, '') = '' THEN RAISE EXCEPTION 'Enter the bottle size, e.g. 19L' USING ERRCODE = 'WP422'; END IF;
    IF p_refill_price IS NULL OR p_refill_price < 0 OR COALESCE(p_deposit, 0) < 0
       OR COALESCE(p_empty_bottle_price, 0) < 0 OR COALESCE(p_new_bottle_price, 0) < 0 OR COALESCE(p_min_stock, 0) < 0 THEN
        RAISE EXCEPTION 'Prices and minimum stock cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF EXISTS (SELECT 1 FROM core.product WHERE kind = 'CONTAINER' AND lower(size_label) = lower(v_label)
                  AND product_id IS DISTINCT FROM v_cont) THEN
        RAISE EXCEPTION 'There is already a % bottle', v_label USING ERRCODE = 'WP409';
    END IF;

    -- the bottle itself (empty bottle for sale + deposit + stock)
    IF v_cont IS NULL THEN
        INSERT INTO core.product (sku, name, category_id, kind, base_price, default_deposit, min_stock, size_label, is_active)
        VALUES (core.free_sku('BTL', v_label), v_label || ' Empty Bottle', core.category_id('Bottles'), 'CONTAINER',
                COALESCE(p_empty_bottle_price, 0), COALESCE(p_deposit, 0), COALESCE(p_min_stock, 0), v_label, p_is_active)
        RETURNING product_id INTO v_cont;
    ELSE
        UPDATE core.product
           SET name = v_label || ' Empty Bottle', size_label = v_label, base_price = COALESCE(p_empty_bottle_price, 0),
               default_deposit = COALESCE(p_deposit, 0), min_stock = COALESCE(p_min_stock, 0), is_active = p_is_active
         WHERE product_id = v_cont AND kind = 'CONTAINER';
        IF NOT FOUND THEN RAISE EXCEPTION 'Bottle size not found' USING ERRCODE = 'WP404'; END IF;
    END IF;

    -- refill (customer brings an empty)
    SELECT product_id INTO v_refill FROM core.product
     WHERE container_product_id = v_cont AND kind = 'WATER_RETURNABLE' ORDER BY is_active DESC, product_id LIMIT 1;
    IF v_refill IS NULL THEN
        INSERT INTO core.product (sku, name, category_id, kind, container_product_id, base_price, is_active)
        VALUES (core.free_sku('W', v_label), v_label || ' Refill', core.category_id('Refill'), 'WATER_RETURNABLE',
                v_cont, p_refill_price, p_is_active)
        RETURNING product_id INTO v_refill;
    ELSE
        UPDATE core.product SET name = v_label || ' Refill', base_price = p_refill_price, is_active = p_is_active
         WHERE product_id = v_refill;
    END IF;

    -- new bottle + water (customer buys a filled bottle and keeps it)
    SELECT product_id INTO v_new FROM core.product
     WHERE container_product_id = v_cont AND kind = 'WATER_NEW_BOTTLE' ORDER BY is_active DESC, product_id LIMIT 1;
    IF p_new_bottle_price IS NOT NULL THEN
        IF v_new IS NULL THEN
            INSERT INTO core.product (sku, name, category_id, kind, container_product_id, base_price, is_active)
            VALUES (core.free_sku('NW', v_label), v_label || ' New Bottle + Water', core.category_id('Refill'),
                    'WATER_NEW_BOTTLE', v_cont, p_new_bottle_price, p_is_active)
            RETURNING product_id INTO v_new;
        ELSE
            UPDATE core.product SET name = v_label || ' New Bottle + Water', base_price = p_new_bottle_price,
                   is_active = p_is_active
             WHERE product_id = v_new;
        END IF;
    ELSIF v_new IS NOT NULL THEN
        UPDATE core.product SET is_active = FALSE WHERE product_id = v_new;
    END IF;

    RETURN jsonb_build_object('container_product_id', v_cont, 'refill_product_id', v_refill, 'new_bottle_product_id', v_new);
END$$;

-- ---------------------------------------------------------------------
-- Other products (bottled water, accessories, refill materials)
-- ---------------------------------------------------------------------
CREATE FUNCTION api.save_product(
    p_user_id INT, p_product_id INT, p_name TEXT, p_kind core.product_kind, p_category TEXT,
    p_price NUMERIC, p_unit TEXT, p_min_stock INT, p_is_active BOOLEAN, p_barcode TEXT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT := p_product_id;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
    IF p_kind NOT IN ('RETAIL', 'MATERIAL') THEN
        RAISE EXCEPTION 'Use bottle sizes for refills and returnable bottles' USING ERRCODE = 'WP422';
    END IF;
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Enter a name' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_price, -1) < 0 OR COALESCE(p_min_stock, 0) < 0 THEN
        RAISE EXCEPTION 'Price and minimum stock cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF EXISTS (SELECT 1 FROM core.product WHERE lower(name) = lower(trim(p_name)) AND product_id IS DISTINCT FROM v_id) THEN
        RAISE EXCEPTION 'A product called "%" already exists', trim(p_name) USING ERRCODE = 'WP409';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO core.product (sku, name, category_id, kind, base_price, unit, min_stock, barcode, is_active)
        VALUES (core.free_sku('P', left(trim(p_name), 12)), trim(p_name), core.category_id(p_category), p_kind,
                p_price, COALESCE(NULLIF(trim(p_unit), ''), 'pcs'), COALESCE(p_min_stock, 0), NULLIF(trim(p_barcode), ''), p_is_active)
        RETURNING product_id INTO v_id;
    ELSE
        UPDATE core.product
           SET name = trim(p_name), category_id = core.category_id(p_category), base_price = p_price,
               unit = COALESCE(NULLIF(trim(p_unit), ''), 'pcs'), min_stock = COALESCE(p_min_stock, 0),
               barcode = NULLIF(trim(p_barcode), ''), is_active = p_is_active
         WHERE product_id = v_id AND kind IN ('RETAIL', 'MATERIAL');
        IF NOT FOUND THEN RAISE EXCEPTION 'Product not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'That barcode is already used by another product' USING ERRCODE = 'WP409';
END$$;

-- more columns for the catalogue (added at the end)
CREATE OR REPLACE VIEW api.v_products AS
SELECT p.product_id, p.sku, p.name, p.kind, p.unit, p.barcode,
       p.category_id, pc.name AS category_name, pc.sort_order,
       p.container_product_id, p.base_price, p.default_deposit, p.is_active,
       p.min_stock, p.size_label
  FROM core.product p
  LEFT JOIN core.product_category pc USING (category_id);

-- Items at or below their minimum, per branch (store only)
CREATE VIEW api.v_low_stock AS
SELECT l.branch_id, p.product_id, p.name AS product_name, p.kind,
       CASE WHEN p.kind = 'CONTAINER' THEN 'FILLED' ELSE 'GOOD' END AS stock_state,
       COALESCE(sb.qty, 0) AS qty, p.min_stock
  FROM core.product p
  JOIN core.stock_location l ON l.location_type = 'STORE' AND l.is_active
  LEFT JOIN core.stock_balance sb ON sb.location_id = l.location_id AND sb.product_id = p.product_id
        AND sb.stock_state = CASE WHEN p.kind = 'CONTAINER' THEN 'FILLED'::core.stock_state ELSE 'GOOD'::core.stock_state END
 WHERE p.is_active AND p.min_stock > 0 AND p.kind IN ('CONTAINER', 'RETAIL', 'MATERIAL')
   AND COALESCE(sb.qty, 0) <= p.min_stock;

-- ---------------------------------------------------------------------
-- Existing functions taught about WATER_NEW_BOTTLE
-- ---------------------------------------------------------------------
DROP FUNCTION api.get_pos_products(INT, INT, BIGINT);
CREATE FUNCTION api.get_pos_products(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT DEFAULT NULL
) RETURNS TABLE (
    product_id INT, sku TEXT, name TEXT, kind core.product_kind, category_name TEXT,
    unit_price NUMERIC, deposit_per_bottle NUMERIC, bottle_price NUMERIC, available_qty INT, min_stock INT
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
                                               WHEN 'WATER_NEW_BOTTLE' THEN 'FILLED'::core.stock_state
                                               WHEN 'CONTAINER'        THEN 'EMPTY'::core.stock_state
                                               ELSE 'GOOD'::core.stock_state END), 0),
           COALESCE((SELECT c.min_stock FROM core.product c WHERE c.product_id = p.container_product_id), p.min_stock)
      FROM core.product p
      LEFT JOIN core.product_category pc USING (category_id)
      CROSS JOIN LATERAL core.resolve_price(p.product_id, p_branch_id, p_customer_id) pr
      LEFT JOIN LATERAL core.resolve_price(p.container_product_id, p_branch_id, p_customer_id) cp
             ON p.container_product_id IS NOT NULL
     WHERE p.is_active AND p.kind <> 'MATERIAL'
     ORDER BY pc.sort_order NULLS LAST, p.name;
END$$;

CREATE OR REPLACE FUNCTION api.create_sale(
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
        WHEN 'WATER_NEW_BOTTLE' THEN
            -- a filled bottle leaves for good: the customer now owns it
            PERFORM core.move_stock(p_branch_id, v_loc, (r.l->>'container_id')::INT, 'FILLED',
                                    -(r.l->>'qty')::INT, 'SALE', 'SALE', v_sale_id, v_inv, p_user_id);
            IF p_customer_id IS NOT NULL THEN
                INSERT INTO core.customer_bottle_movement
                       (customer_id, branch_id, container_product_id, movement_type, owned_change,
                        ref_type, ref_id, ref_no, created_by)
                VALUES (p_customer_id, p_branch_id, (r.l->>'container_id')::INT, 'ISSUE',
                        (r.l->>'qty')::INT, 'SALE', v_sale_id, v_inv, p_user_id);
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

CREATE OR REPLACE FUNCTION api.receive_stock(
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
        IF v_prod.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE') THEN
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

CREATE OR REPLACE FUNCTION api.move_vehicle_stock(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_direction TEXT, p_items JSONB, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_store INT := core.store_location(p_branch_id);
    v_van   INT;
    v_from  INT;
    v_to    INT;
    v_type  core.movement_type;
    v_no    TEXT;
    v_item  JSONB;
    v_prod  core.product;
    v_pid   INT;
    v_state core.stock_state;
    v_qty   INT;
    v_n     INT := 0;
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    v_van := core.rider_location(p_rider_user_id, p_branch_id);
    IF p_direction = 'LOAD' THEN
        v_from := v_store; v_to := v_van; v_type := 'LOAD'; v_no := core.next_doc_no(p_branch_id, 'LD');
    ELSIF p_direction = 'UNLOAD' THEN
        v_from := v_van; v_to := v_store; v_type := 'UNLOAD'; v_no := core.next_doc_no(p_branch_id, 'UL');
    ELSE
        RAISE EXCEPTION 'Direction must be LOAD or UNLOAD' USING ERRCODE = 'WP422';
    END IF;
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'No items' USING ERRCODE = 'WP422';
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
        v_qty := COALESCE((v_item->>'qty')::INT, 0);
        CONTINUE WHEN v_qty = 0;
        IF v_qty < 0 THEN RAISE EXCEPTION 'Quantities must be positive' USING ERRCODE = 'WP422'; END IF;

        SELECT * INTO v_prod FROM core.product WHERE product_id = (v_item->>'product_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Product % not found', v_item->>'product_id' USING ERRCODE = 'WP404'; END IF;

        IF v_prod.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE') THEN
            v_pid := v_prod.container_product_id; v_state := 'FILLED';
        ELSIF v_prod.kind = 'CONTAINER' THEN
            v_pid := v_prod.product_id;
            v_state := COALESCE((v_item->>'state')::core.stock_state, 'FILLED');
        ELSE
            v_pid := v_prod.product_id; v_state := 'GOOD';
        END IF;

        PERFORM core.move_stock(p_branch_id, v_from, v_pid, v_state, -v_qty, v_type, p_direction, NULL, v_no, p_user_id, p_notes);
        PERFORM core.move_stock(p_branch_id, v_to,   v_pid, v_state,  v_qty, v_type, p_direction, NULL, v_no, p_user_id, p_notes);
        v_n := v_n + 1;
    END LOOP;
    IF v_n = 0 THEN RAISE EXCEPTION 'Enter at least one quantity' USING ERRCODE = 'WP422'; END IF;

    RETURN jsonb_build_object('doc_no', v_no, 'lines', v_n);
END$$;

CREATE OR REPLACE FUNCTION api.send_transfer(
    p_user_id INT, p_from_branch_id INT, p_to_branch_id INT, p_items JSONB, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_from  INT := core.store_location(p_from_branch_id);
    v_to    INT;
    v_id    BIGINT;
    v_no    TEXT;
    v_item  JSONB;
    v_prod  core.product;
    v_pid   INT;
    v_state core.stock_state;
    v_qty   INT;
    v_n     INT := 0;
BEGIN
    PERFORM core.authorize(p_user_id, p_from_branch_id, ARRAY['OWNER','MANAGER']::core.user_role[]);
    IF p_from_branch_id = p_to_branch_id THEN
        RAISE EXCEPTION 'Choose a different branch to send to' USING ERRCODE = 'WP422';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.branch WHERE branch_id = p_to_branch_id AND is_active) THEN
        RAISE EXCEPTION 'Destination branch not found or closed' USING ERRCODE = 'WP404';
    END IF;
    v_to := core.store_location(p_to_branch_id);

    v_no := core.next_doc_no(p_from_branch_id, 'TRF');
    INSERT INTO core.stock_transfer (transfer_no, from_location_id, to_location_id, status, notes,
                                     created_by, dispatched_by, dispatched_at)
    VALUES (v_no, v_from, v_to, 'DISPATCHED', p_notes, p_user_id, p_user_id, now())
    RETURNING transfer_id INTO v_id;

    FOR v_item IN SELECT value FROM jsonb_array_elements(COALESCE(p_items, '[]')) LOOP
        v_qty := COALESCE((v_item->>'qty')::INT, 0);
        CONTINUE WHEN v_qty = 0;
        IF v_qty < 0 THEN RAISE EXCEPTION 'Quantities must be positive' USING ERRCODE = 'WP422'; END IF;
        SELECT * INTO v_prod FROM core.product WHERE product_id = (v_item->>'product_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Product % not found', v_item->>'product_id' USING ERRCODE = 'WP404'; END IF;

        IF v_prod.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE') THEN
            v_pid := v_prod.container_product_id; v_state := 'FILLED';
        ELSIF v_prod.kind = 'CONTAINER' THEN
            v_pid := v_prod.product_id; v_state := COALESCE((v_item->>'state')::core.stock_state, 'FILLED');
        ELSE
            v_pid := v_prod.product_id; v_state := 'GOOD';
        END IF;

        INSERT INTO core.stock_transfer_line (transfer_id, product_id, stock_state, qty)
        VALUES (v_id, v_pid, v_state, v_qty)
        ON CONFLICT (transfer_id, product_id, stock_state) DO UPDATE SET qty = core.stock_transfer_line.qty + EXCLUDED.qty;

        PERFORM core.move_stock(p_from_branch_id, v_from, v_pid, v_state, -v_qty, 'TRANSFER_OUT',
                                'TRANSFER', v_id, v_no, p_user_id, p_notes);
        v_n := v_n + 1;
    END LOOP;
    IF v_n = 0 THEN RAISE EXCEPTION 'Enter at least one quantity' USING ERRCODE = 'WP422'; END IF;

    RETURN jsonb_build_object('transfer_id', v_id, 'transfer_no', v_no);
END$$;

-- =====================================================================
REVOKE ALL ON FUNCTION core.category_id(TEXT), core.free_sku(TEXT, TEXT) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 15 applied.'
