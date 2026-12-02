-- =====================================================================
-- 08_seed_demo.sql : bootstrap owner + demo data (DEV ONLY)
-- The very first OWNER is inserted directly (there is nobody yet to call
-- api.create_user). Everything after that goes through the api.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;

INSERT INTO core.app_user (username, full_name, password_hash, role)
VALUES ('owner', 'Business Owner', crypt('owner12345', gen_salt('bf', 10)), 'OWNER');

INSERT INTO core.price_list (name) VALUES ('Standard'), ('Corporate');
INSERT INTO core.product_category (name, sort_order) VALUES
    ('Refill', 1), ('Bottles', 2), ('Packs', 3), ('Materials', 9)
ON CONFLICT (name) DO NOTHING;

DO $$
DECLARE
    v_owner INT := (SELECT user_id FROM core.app_user WHERE username = 'owner');
    v_std   INT := (SELECT price_list_id FROM core.price_list WHERE name = 'Standard');
    v_corp  INT := (SELECT price_list_id FROM core.price_list WHERE name = 'Corporate');
    v_b1 INT; v_b2 INT;
    v_bottle INT; v_refill INT; v_cap INT; v_seal INT; v_pack INT;
BEGIN
    v_b1 := api.create_branch(v_owner, 'LHR1', 'Johar Town', 'Johar Town, Lahore', '04235000001', v_std);
    v_b2 := api.create_branch(v_owner, 'LHR2', 'DHA Phase 5', 'DHA Phase 5, Lahore', '04235000002', v_std);

    PERFORM api.create_user(v_owner, 'manager1', 'manager123', 'Ali Manager', 'MANAGER', ARRAY[v_b1]);
    PERFORM api.create_user(v_owner, 'cashier1', 'cashier123', 'Sara Cashier', 'CASHIER', ARRAY[v_b1]);
    PERFORM api.create_user(v_owner, 'rider1',   'rider1234',  'Usman Rider',  'RIDER',   ARRAY[v_b1]);

    -- 19L bottle (asset): sells outright for 800, deposit 500
    v_bottle := api.upsert_product(v_owner, 'BTL19', '19L Bottle', 'CONTAINER', 800,
                    (SELECT category_id FROM core.product_category WHERE name = 'Bottles'),
                    NULL, 500);
    -- 19L refill (water in that bottle): 150
    v_refill := api.upsert_product(v_owner, 'W19', '19L Water Refill', 'WATER_RETURNABLE', 150,
                    (SELECT category_id FROM core.product_category WHERE name = 'Refill'), v_bottle);
    v_cap  := api.upsert_product(v_owner, 'CAP19', '19L Cap',  'MATERIAL', 5,
                    (SELECT category_id FROM core.product_category WHERE name = 'Materials'));
    v_seal := api.upsert_product(v_owner, 'SEAL19', '19L Seal', 'MATERIAL', 2,
                    (SELECT category_id FROM core.product_category WHERE name = 'Materials'));
    v_pack := api.upsert_product(v_owner, 'P500X12', '500ml x 12 Pack', 'RETAIL', 360,
                    (SELECT category_id FROM core.product_category WHERE name = 'Packs'));

    INSERT INTO core.product_material VALUES (v_bottle, v_cap, 1), (v_bottle, v_seal, 1);

    -- bottle size label and minimum stock levels (columns added by migration 15)
    UPDATE core.product SET size_label = '19L', min_stock = 30 WHERE product_id = v_bottle;
    UPDATE core.product SET min_stock = 10 WHERE product_id = v_pack;
    UPDATE core.product SET min_stock = 200 WHERE product_id IN (v_cap, v_seal);

    -- corporate customers pay 130 per refill and a lower deposit
    PERFORM api.set_price(v_owner, v_corp, v_refill, 130);
    PERFORM api.set_price(v_owner, v_corp, v_bottle, 800, 300);

    -- opening stock in branch 1
    PERFORM api.receive_stock(v_owner, v_b1, jsonb_build_array(
        jsonb_build_object('product_id', v_bottle, 'qty', 200, 'state', 'EMPTY'),
        jsonb_build_object('product_id', v_cap,    'qty', 1000),
        jsonb_build_object('product_id', v_seal,   'qty', 1000),
        jsonb_build_object('product_id', v_pack,   'qty', 50)), 'Opening stock');
    PERFORM api.record_refill(v_owner, v_b1, v_bottle, 120, 'Morning batch');

    PERFORM api.create_customer(v_owner, v_b1, 'Ahmed Khan', '03001234567', 'HOME',
                                'House 12, Block G', 'Johar Town', NULL, 2000);
    PERFORM api.create_customer(v_owner, v_b1, 'Bright Software Pvt Ltd', '04235777777', 'CORPORATE',
                                'Office 3, Main Blvd', 'Johar Town', NULL, 20000, v_corp);
END$$;

-- company profile (table added by migration 21)
UPDATE core.company SET name = 'Pure Drop Water', tagline = 'Clean drinking water at your door',
       address = '12 Main Boulevard, Johar Town', city = 'Lahore', phone = '042-35000000',
       receipt_footer = 'Thank you! Please return empty bottles.';

RESET ROLE;
