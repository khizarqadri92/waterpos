-- @check: SELECT to_regprocedure('api.get_sale_receipt(integer,bigint)') IS NOT NULL
-- =====================================================================
-- 11_receipts_returns_cashup.sql   (migration - run once)
--   * api.get_sale_receipt : reprint any receipt (branch-checked)
--   * api.v_bottle_returns : bottle returns + deposit refunds (cash-up)
--   * api.void_sale        : clearer message when bottles were already returned
--   psql -U postgres -d water_pos -f 11_receipts_returns_cashup.sql
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

CREATE FUNCTION api.get_sale_receipt(p_user_id INT, p_sale_id BIGINT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.sale WHERE sale_id = p_sale_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Sale not found' USING ERRCODE = 'WP404';
    END IF;
    PERFORM core.authorize(p_user_id, v_branch);
    RETURN core.sale_receipt(p_sale_id);
END$$;

CREATE VIEW api.v_bottle_returns AS
SELECT br.return_id, br.return_no, br.branch_id, br.business_date, br.created_at,
       br.customer_id, c.full_name AS customer_name, c.phone,
       br.container_product_id, p.name AS container_name,
       br.qty, br.damaged_qty, br.deposit_refunded, br.refund_method,
       br.created_by, u.full_name AS created_by_name, br.notes
  FROM core.bottle_return br
  JOIN core.customer c ON c.customer_id = br.customer_id
  JOIN core.product p  ON p.product_id = br.container_product_id
  LEFT JOIN core.app_user u ON u.user_id = br.created_by;

-- Clearer message when a void can't reverse bottles the customer already returned
CREATE OR REPLACE FUNCTION api.void_sale(p_user_id INT, p_sale_id BIGINT, p_reason TEXT)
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

    BEGIN
        INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id, movement_type,
                    qty_change, deposit_change, owned_change, ref_type, ref_id, ref_no, note, created_by)
        SELECT customer_id, branch_id, container_product_id, 'VOID',
               -qty_change, -deposit_change, -owned_change, 'SALE', p_sale_id, v_sale.invoice_no,
               'Void: ' || p_reason, p_user_id
          FROM core.customer_bottle_movement
         WHERE ref_type = 'SALE' AND ref_id = p_sale_id;
    EXCEPTION WHEN SQLSTATE 'WP409' THEN
        RAISE EXCEPTION 'Cannot void %: the customer has already returned bottles from this sale. Correct it with a bottle return or stock adjustment instead.',
              v_sale.invoice_no USING ERRCODE = 'WP409';
    END;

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

REVOKE ALL ON FUNCTION api.get_sale_receipt(INT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.get_sale_receipt(INT, BIGINT) TO water_api;
GRANT SELECT ON api.v_bottle_returns TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 11 applied.'
