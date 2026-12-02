-- =====================================================================
-- 09_demo_scenarios.sql : smoke test, executed AS THE APP ROLE to prove
-- it works only through api.*.  Run after 08_seed_demo.sql.
-- =====================================================================
\set ON_ERROR_STOP on
\pset pager off
SET ROLE water_app;

\echo '--- 1. App role cannot read tables directly'
DO $$ BEGIN
    PERFORM 1 FROM core.sale;
    RAISE EXCEPTION 'SECURITY PROBLEM: table readable';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'OK: permission denied on core.sale';
END$$;

\echo '--- 2. Login'
SELECT (api.login('cashier1','cashier123')->>'user_id')::INT  AS cashier,
       (api.login('manager1','manager123')->>'user_id')::INT  AS manager,
       (api.login('cashier1','cashier123')->'branches'->0->>'branch_id')::INT AS branch \gset
SELECT customer_id AS ahmed FROM api.search_customers(:cashier, :branch, '0300123') \gset
SELECT customer_id AS corp  FROM api.search_customers(:cashier, :branch, 'bright')  \gset
SELECT product_id AS refill FROM api.v_products WHERE sku = 'W19'     \gset
SELECT product_id AS pack   FROM api.v_products WHERE sku = 'P500X12' \gset
SELECT product_id AS bottle FROM api.v_products WHERE sku = 'BTL19'   \gset

\echo '--- 3. POS catalogue (standard vs corporate pricing)'
SELECT name, unit_price, deposit_per_bottle, bottle_price, available_qty
  FROM api.get_pos_products(:cashier, :branch);
SELECT name, unit_price, deposit_per_bottle FROM api.get_pos_products(:cashier, :branch, :corp)
 WHERE kind = 'WATER_RETURNABLE';

\echo '--- 4. Walk-in: 2 refills (2 empties back) + 1 pack, cash 660'
SELECT api.create_sale(:cashier, :branch, 'a0000000-0000-0000-0000-000000000001',
       format('[{"product_id":%s,"qty":2,"empties_returned":2},{"product_id":%s,"qty":1}]', :refill, :pack)::jsonb,
       NULL, '[{"method":"CASH","amount":660}]') ->> 'invoice_no' AS walkin_invoice;

\echo '--- 5. Same request retried (network drop) -> replayed, no duplicate'
SELECT api.create_sale(:cashier, :branch, 'a0000000-0000-0000-0000-000000000001',
       format('[{"product_id":%s,"qty":2,"empties_returned":2},{"product_id":%s,"qty":1}]', :refill, :pack)::jsonb,
       NULL, '[{"method":"CASH","amount":660}]') ->> 'replayed' AS replayed;

\echo '--- 6. Ahmed: 3 refills, 1 empty back, 2 bottles on deposit. 450 + 1000 deposit = 1450, pays 1000'
SELECT r->>'invoice_no' AS invoice, r->>'grand_total' AS total, r->>'balance_due' AS due,
       r->>'customer_balance' AS khata, r->>'bottles_held' AS bottles
  FROM api.create_sale(:cashier, :branch, 'a0000000-0000-0000-0000-000000000002',
       format('[{"product_id":%s,"qty":3,"empties_returned":1,"issue_mode":"DEPOSIT"}]', :refill)::jsonb,
       :ahmed, '[{"method":"CASH","amount":1000}]') r;
SELECT sale_id AS ahmed_sale FROM api.v_sales WHERE customer_id = :ahmed ORDER BY sale_id DESC LIMIT 1 \gset

\echo '--- 7. Expected business errors'
\set ON_ERROR_STOP off
-- walk-in underpaying
SELECT api.create_sale(:cashier, :branch, gen_random_uuid(),
       format('[{"product_id":%s,"qty":1,"empties_returned":1}]', :refill)::jsonb, NULL,
       '[{"method":"CASH","amount":100}]');
-- Ahmed over his 2000 credit limit (balance 450 + 2 refills + 10 bottles deposit)
SELECT api.create_sale(:cashier, :branch, gen_random_uuid(),
       format('[{"product_id":%s,"qty":12,"empties_returned":0}]', :refill)::jsonb, :ahmed);
-- cashier trying a price override
SELECT api.create_sale(:cashier, :branch, gen_random_uuid(),
       format('[{"product_id":%s,"qty":1,"empties_returned":1,"unit_price":50}]', :refill)::jsonb, :ahmed);
-- more refills than filled stock
SELECT api.create_sale(:cashier, :branch, gen_random_uuid(),
       format('[{"product_id":%s,"qty":500,"empties_returned":500}]', :refill)::jsonb, NULL,
       '[{"method":"CASH","amount":75000}]');
-- cashier voiding a sale
SELECT api.void_sale(:cashier, :ahmed_sale, 'test');
\set ON_ERROR_STOP on

\echo '--- 8. Corporate: 10 refills, 10 empties back, on credit (corporate price 130)'
SELECT r->>'invoice_no' AS invoice, r->>'grand_total' AS total, r->>'customer_balance' AS khata
  FROM api.create_sale(:cashier, :branch, 'a0000000-0000-0000-0000-000000000003',
       format('[{"product_id":%s,"qty":10,"empties_returned":10}]', :refill)::jsonb, :corp) r;

\echo '--- 9. Ahmed pays his 450 by JazzCash'
SELECT api.receive_payment(:cashier, :branch, :ahmed, 450, 'JAZZCASH',
       'b0000000-0000-0000-0000-000000000001', 'TID-998877');

\echo '--- 10. Ahmed returns 1 bottle, deposit refunded in cash'
SELECT api.return_bottles(:cashier, :branch, :ahmed, :bottle, 1, 0, 'CASH');

\echo '--- 11. Manager voids the corporate sale'
SELECT sale_id AS corp_sale FROM api.v_sales WHERE customer_id = :corp LIMIT 1 \gset
SELECT r->>'status' AS status, r->>'customer_balance' AS khata_after_void
  FROM api.void_sale(:manager, :corp_sale, 'Entered on wrong customer') r;

\echo '--- 12. Reports'
SELECT product_name, filled, empty, damaged, good FROM api.v_branch_stock_summary
 WHERE branch_id = :branch ORDER BY product_name;
SELECT full_name, account_balance, credit_available, bottles_held, deposit_held
  FROM api.v_customer_overview ORDER BY customer_id;
SELECT full_name, container_name, qty_held, deposit_held, uncovered_value FROM api.v_bottles_outstanding;
SELECT entry_type, ref_no, debit, credit, running_balance FROM api.v_customer_statement
 WHERE customer_id = :ahmed ORDER BY entry_id;
SELECT channel, invoices, net_revenue, deposits_collected, paid_at_sale, sold_on_credit
  FROM api.v_daily_sales WHERE branch_id = :branch;
SELECT method, received_by_name, amount FROM api.v_daily_collections WHERE branch_id = :branch;
SELECT api.refresh_reports();
SELECT * FROM api.mv_monthly_branch_summary;

RESET ROLE;
