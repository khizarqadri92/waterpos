-- @check: SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'api' AND table_name = 'v_customer_overview' AND column_name = 'bottles_owned')
-- =====================================================================
-- 10_show_owned_bottles.sql   (migration - run once on an existing DB)
-- Shows bottles the customer BOUGHT (owns) next to OUR bottles they hold.
--   psql -U postgres -d water_pos -f 10_show_owned_bottles.sql
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- New column is added at the END (required by CREATE OR REPLACE VIEW)
CREATE OR REPLACE VIEW api.v_customer_overview AS
SELECT c.customer_id, c.code, c.branch_id, c.full_name, c.phone, c.alt_phone,
       c.customer_type, c.credit_limit, c.route_id, r.name AS route_name, c.is_active,
       a.balance                               AS account_balance,
       GREATEST(c.credit_limit - a.balance, 0) AS credit_available,
       COALESCE(bb.bottles_held, 0)            AS bottles_held,
       COALESCE(bb.deposit_held, 0)            AS deposit_held,
       ad.address_line, ad.area,
       ls.last_sale_at,
       COALESCE(bb.bottles_owned, 0)           AS bottles_owned
  FROM core.customer c
  JOIN core.customer_account a USING (customer_id)
  LEFT JOIN core.route r ON r.route_id = c.route_id
  LEFT JOIN LATERAL (SELECT sum(qty_held) AS bottles_held, sum(deposit_held) AS deposit_held,
                            sum(owned_qty) AS bottles_owned
                       FROM core.customer_bottle_balance WHERE customer_id = c.customer_id) bb ON TRUE
  LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
  LEFT JOIN LATERAL (SELECT max(created_at) AS last_sale_at FROM core.sale
                      WHERE customer_id = c.customer_id AND status = 'COMPLETED') ls ON TRUE;

-- Receipt JSON gets "bottles_owned" as well
CREATE OR REPLACE FUNCTION core.sale_receipt(p_sale_id BIGINT) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT jsonb_build_object(
        'sale_id',        s.sale_id,
        'invoice_no',     s.invoice_no,
        'status',         s.status,
        'branch',         b.name,
        'created_at',     s.created_at,
        'customer_id',    s.customer_id,
        'customer_name',  c.full_name,
        'subtotal',       s.subtotal,
        'discount_total', s.discount_total,
        'deposit_total',  s.deposit_total,
        'grand_total',    s.grand_total,
        'paid_amount',    s.paid_amount,
        'balance_due',    s.balance_due,
        'customer_balance', a.balance,
        'lines', (SELECT jsonb_agg(jsonb_build_object(
                        'line_no', l.line_no, 'product', p.name, 'qty', l.qty,
                        'unit_price', l.unit_price, 'line_discount', l.line_discount,
                        'line_amount', l.line_amount,
                        'empties_returned', l.empties_returned,
                        'bottles_issued', l.bottles_issued, 'issue_mode', l.issue_mode,
                        'deposit_amount', l.deposit_amount, 'bottle_amount', l.bottle_amount)
                        ORDER BY l.line_no)
                    FROM core.sale_line l JOIN core.product p USING (product_id)
                   WHERE l.sale_id = s.sale_id),
        'payments', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                        'method', y.method, 'amount', y.amount, 'reference', y.reference))
                    FROM core.payment y WHERE y.sale_id = s.sale_id AND y.status = 'COMPLETED'),
                    '[]'::jsonb),
        'bottles_held',  (SELECT COALESCE(sum(qty_held), 0)  FROM core.customer_bottle_balance
                           WHERE customer_id = s.customer_id),
        'bottles_owned', (SELECT COALESCE(sum(owned_qty), 0) FROM core.customer_bottle_balance
                           WHERE customer_id = s.customer_id)
    )
    FROM core.sale s
    JOIN core.branch b USING (branch_id)
    LEFT JOIN core.customer c ON c.customer_id = s.customer_id
    LEFT JOIN core.customer_account a ON a.customer_id = s.customer_id
    WHERE s.sale_id = p_sale_id;
$$;
REVOKE ALL ON FUNCTION core.sale_receipt(BIGINT) FROM PUBLIC;
GRANT SELECT ON api.v_customer_overview TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 10 applied.'
