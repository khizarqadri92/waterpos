-- @check: SELECT to_regprocedure('api.set_delivery_charges(integer,numeric,numeric,integer,boolean,text)') IS NOT NULL
-- =====================================================================
-- 30_new_bottle_delivery.sql   (migration - applied by update.bat)
--   Delivery charges when the customer buys a bottle:
--     CHARGE       - charged as usual
--     FREE_ORDER   - the whole delivery is free when a bottle is bought
--     FREE_BOTTLES - bought bottles are not charged per bottle
--                    (the per-round charge still applies)
--   A bottle is "bought" with a New bottle + water line, an empty bottle
--   line, or a refill whose bottle is sold (no empty back).
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

ALTER TABLE core.company ADD COLUMN delivery_new_bottle TEXT NOT NULL DEFAULT 'CHARGE'
    CHECK (delivery_new_bottle IN ('CHARGE', 'FREE_ORDER', 'FREE_BOTTLES'));

CREATE OR REPLACE FUNCTION core.delivery_fee_lines(p_branch_id INT, p_customer_id BIGINT, p_lines JSONB) RETURNS JSONB
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
DECLARE
    v_water   INT;     -- bottles of water delivered
    v_bought  INT;     -- bottles the customer bought (new bottle, empty bottle, or bottle sold with a refill)
    v_count   INT;     -- bottles charged per bottle
    v_free    INT := (SELECT delivery_free_from FROM core.company);
    v_rule    TEXT := (SELECT delivery_new_bottle FROM core.company);
    v_out     JSONB := '[]';
    f         core.product;
BEGIN
    SELECT COALESCE(sum((l->>'qty')::INT) FILTER (WHERE p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0),
           COALESCE(sum(CASE
                          WHEN p.kind IN ('WATER_NEW_BOTTLE', 'CONTAINER') THEN (l->>'qty')::INT
                          WHEN p.kind = 'WATER_RETURNABLE' AND l->>'issue_mode' = 'SOLD'
                               THEN GREATEST((l->>'qty')::INT - COALESCE((l->>'empties_returned')::INT, 0), 0)
                          ELSE 0 END), 0)
      INTO v_water, v_bought
      FROM jsonb_array_elements(COALESCE(p_lines, '[]')) l
      JOIN core.product p ON p.product_id = (l->>'product_id')::INT;

    IF v_free IS NOT NULL AND v_water >= v_free THEN RETURN '[]'; END IF;
    IF v_rule = 'FREE_ORDER' AND v_bought > 0 THEN RETURN '[]'; END IF;
    -- bought empty bottles are not water; only bought bottles of water reduce the per-bottle count
    v_count := CASE WHEN v_rule = 'FREE_BOTTLES'
                    THEN GREATEST(v_water - (SELECT COALESCE(sum(CASE
                              WHEN p.kind = 'WATER_NEW_BOTTLE' THEN (l->>'qty')::INT
                              WHEN p.kind = 'WATER_RETURNABLE' AND l->>'issue_mode' = 'SOLD'
                                   THEN GREATEST((l->>'qty')::INT - COALESCE((l->>'empties_returned')::INT, 0), 0)
                              ELSE 0 END), 0)
                            FROM jsonb_array_elements(COALESCE(p_lines, '[]')) l
                            JOIN core.product p ON p.product_id = (l->>'product_id')::INT), 0)
                    ELSE v_water END;

    SELECT * INTO f FROM core.product WHERE sku = 'DELIVERY';
    IF f.is_active AND (SELECT unit_price FROM core.resolve_price(f.product_id, p_branch_id, p_customer_id)) > 0 THEN
        v_out := v_out || jsonb_build_array(jsonb_build_object('product_id', f.product_id, 'qty', 1));
    END IF;
    SELECT * INTO f FROM core.product WHERE sku = 'DELIVERY_BOTTLE';
    IF f.is_active AND v_count > 0 AND (SELECT unit_price FROM core.resolve_price(f.product_id, p_branch_id, p_customer_id)) > 0 THEN
        v_out := v_out || jsonb_build_array(jsonb_build_object('product_id', f.product_id, 'qty', v_count));
    END IF;
    RETURN v_out;
END$$;

CREATE OR REPLACE FUNCTION api.delivery_charge(p_user_id INT, p_branch_id INT, p_customer_id BIGINT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    a core.product := (SELECT p FROM core.product p WHERE sku = 'DELIVERY');
    b core.product := (SELECT p FROM core.product p WHERE sku = 'DELIVERY_BOTTLE');
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);
    RETURN jsonb_build_object(
        'fixed', jsonb_build_object('product_id', a.product_id, 'active', a.is_active, 'base_price', a.base_price,
                                    'price', (SELECT unit_price FROM core.resolve_price(a.product_id, p_branch_id, p_customer_id))),
        'per_bottle', jsonb_build_object('product_id', b.product_id, 'active', b.is_active, 'base_price', b.base_price,
                                    'price', (SELECT unit_price FROM core.resolve_price(b.product_id, p_branch_id, p_customer_id))),
        'free_from', (SELECT delivery_free_from FROM core.company),
        'new_bottle', (SELECT delivery_new_bottle FROM core.company),
        'active', a.is_active OR b.is_active);
END$$;

DROP FUNCTION api.set_delivery_charges(INT, NUMERIC, NUMERIC, INT, BOOLEAN);
CREATE FUNCTION api.set_delivery_charges(p_user_id INT, p_fixed NUMERIC, p_per_bottle NUMERIC, p_free_from INT,
                                         p_active BOOLEAN, p_new_bottle TEXT DEFAULT 'CHARGE')
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF COALESCE(p_fixed, 0) < 0 OR COALESCE(p_per_bottle, 0) < 0 THEN
        RAISE EXCEPTION 'Charges cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF p_active AND COALESCE(p_fixed, 0) = 0 AND COALESCE(p_per_bottle, 0) = 0 THEN
        RAISE EXCEPTION 'Enter a charge per round or per bottle' USING ERRCODE = 'WP422';
    END IF;
    IF p_free_from IS NOT NULL AND p_free_from < 1 THEN RAISE EXCEPTION 'Free delivery needs at least 1 bottle' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_new_bottle, 'CHARGE') NOT IN ('CHARGE', 'FREE_ORDER', 'FREE_BOTTLES') THEN
        RAISE EXCEPTION 'Unknown choice for bought bottles' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.product SET base_price = COALESCE(p_fixed, 0), is_active = p_active AND COALESCE(p_fixed, 0) > 0 WHERE sku = 'DELIVERY';
    UPDATE core.product SET base_price = COALESCE(p_per_bottle, 0), is_active = p_active AND COALESCE(p_per_bottle, 0) > 0 WHERE sku = 'DELIVERY_BOTTLE';
    UPDATE core.company SET delivery_free_from = p_free_from, delivery_new_bottle = COALESCE(p_new_bottle, 'CHARGE'),
                            updated_by = p_user_id;
    RETURN api.delivery_charge(p_user_id, (SELECT min(branch_id) FROM core.branch WHERE is_active), NULL);
END$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 30 applied.'
