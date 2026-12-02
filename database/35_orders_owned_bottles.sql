-- @check: SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'api' AND table_name = 'v_delivery_orders' AND column_name = 'bottles_owned')
-- =====================================================================
-- 35_orders_owned_bottles.sql   (migration - applied by update.bat)
--   Delivery orders also show the bottles the customer OWNS (bought), next to
--   the shop's bottles they hold, so the rider sees both separately.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE OR REPLACE VIEW api.v_delivery_orders AS
SELECT o.order_id, o.order_no, o.branch_id, o.requested_date, o.time_slot, o.status,
       o.customer_id, c.code AS customer_code, c.full_name AS customer_name, c.phone, c.alt_phone,
       a.address_line, a.area, a.landmark, a.latitude, a.longitude,
       o.rider_user_id, ru.full_name AS rider_name, o.assigned_at, o.delivered_at,
       o.failure_reason, o.notes, o.schedule_id,
       o.sale_id, s.invoice_no, s.grand_total, s.paid_amount,
       acc.balance AS customer_balance,
       (SELECT COALESCE(sum(qty_held), 0) FROM core.customer_bottle_balance WHERE customer_id = o.customer_id) AS bottles_held,
       (SELECT jsonb_agg(jsonb_build_object('product_id', l.product_id, 'product', p.name, 'kind', p.kind,
                                            'qty', l.qty, 'expected_empties', l.expected_empties) ORDER BY l.line_no)
          FROM core.delivery_order_line l JOIN core.product p USING (product_id)
         WHERE l.order_id = o.order_id) AS lines,
       o.created_at,
       o.paid_in_advance,
       o.payment_plan, o.fee_waived,
       o.pickup_first, o.empties_picked, o.picked_at,
       (SELECT COALESCE(sum(owned_qty), 0) FROM core.customer_bottle_balance WHERE customer_id = o.customer_id) AS bottles_owned
  FROM core.delivery_order o
  JOIN core.customer c ON c.customer_id = o.customer_id
  JOIN core.customer_account acc ON acc.customer_id = o.customer_id
  LEFT JOIN core.customer_address a ON a.address_id = o.address_id
  LEFT JOIN core.app_user ru ON ru.user_id = o.rider_user_id
  LEFT JOIN core.sale s ON s.sale_id = o.sale_id;

GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;
COMMIT;
RESET ROLE;
\echo 'Migration 35 applied.'
