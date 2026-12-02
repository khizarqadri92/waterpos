-- =====================================================================
-- 04_core_helpers.sql : internal functions used by api.* (not exposed)
-- =====================================================================

-- ---------------------------------------------------------------------
-- Authorise the acting user for a branch and set app.user_id for audit.
-- OWNER: every branch. Others: branches listed in core.user_branch.
-- ---------------------------------------------------------------------
CREATE FUNCTION core.authorize(
    p_user_id   INT,
    p_branch_id INT,                         -- NULL = no branch check
    p_roles     core.user_role[] DEFAULT NULL -- NULL = any role
) RETURNS core.app_user
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_user core.app_user;
BEGIN
    SELECT * INTO v_user FROM core.app_user WHERE user_id = p_user_id;
    IF NOT FOUND OR NOT v_user.is_active THEN
        RAISE EXCEPTION 'User is not active' USING ERRCODE = 'WP401';
    END IF;

    IF p_roles IS NOT NULL AND NOT (v_user.role = ANY (p_roles)) THEN
        RAISE EXCEPTION 'Role % is not allowed to perform this action', v_user.role
              USING ERRCODE = 'WP403';
    END IF;

    IF p_branch_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM core.branch WHERE branch_id = p_branch_id AND is_active) THEN
            RAISE EXCEPTION 'Branch % not found or inactive', p_branch_id USING ERRCODE = 'WP404';
        END IF;
        IF v_user.role <> 'OWNER' AND NOT EXISTS (
               SELECT 1 FROM core.user_branch
                WHERE user_id = p_user_id AND branch_id = p_branch_id) THEN
            RAISE EXCEPTION 'No access to branch %', p_branch_id USING ERRCODE = 'WP403';
        END IF;
    END IF;

    PERFORM set_config('app.user_id', p_user_id::TEXT, true);  -- true = transaction-local
    RETURN v_user;
END$$;

-- ---------------------------------------------------------------------
-- Next document number per branch/type/year, e.g. INV-LHR1-26-000042.
-- Gap-free within a branch because the counter row is locked until commit.
-- ---------------------------------------------------------------------
CREATE FUNCTION core.next_doc_no(p_branch_id INT, p_doc_type TEXT)
RETURNS TEXT
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_period INT := EXTRACT(YEAR FROM current_date)::INT;
    v_no     INT;
    v_code   TEXT;
BEGIN
    INSERT INTO core.doc_counter AS c (branch_id, doc_type, period, last_no)
    VALUES (p_branch_id, p_doc_type, v_period, 1)
    ON CONFLICT (branch_id, doc_type, period)
    DO UPDATE SET last_no = c.last_no + 1
    RETURNING last_no INTO v_no;

    SELECT code INTO v_code FROM core.branch WHERE branch_id = p_branch_id;
    RETURN format('%s-%s-%s-%s', p_doc_type, v_code, v_period % 100, lpad(v_no::TEXT, 6, '0'));
END$$;

CREATE FUNCTION core.store_location(p_branch_id INT) RETURNS INT
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT location_id FROM core.stock_location
     WHERE branch_id = p_branch_id AND location_type = 'STORE';
$$;

-- ---------------------------------------------------------------------
-- Price resolution order:
--   customer's price list -> branch default price list -> product.base_price
-- Deposit (CONTAINER) order: price list override -> product.default_deposit
-- ---------------------------------------------------------------------
CREATE FUNCTION core.resolve_price(
    p_product_id  INT,
    p_branch_id   INT,
    p_customer_id BIGINT DEFAULT NULL,
    OUT unit_price NUMERIC(12,2),
    OUT deposit_amount NUMERIC(12,2)
)
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
DECLARE
    v_lists INT[];
BEGIN
    SELECT array_remove(ARRAY[
             (SELECT price_list_id FROM core.customer WHERE customer_id = p_customer_id),
             (SELECT default_price_list_id FROM core.branch WHERE branch_id = p_branch_id)
           ], NULL)
      INTO v_lists;

    SELECT COALESCE(
             (SELECT i.unit_price FROM core.price_list_item i
                JOIN core.price_list l USING (price_list_id)
               WHERE i.product_id = p_product_id AND l.is_active
                 AND i.price_list_id = ANY (v_lists)
               ORDER BY array_position(v_lists, i.price_list_id) LIMIT 1),
             p.base_price),
           COALESCE(
             (SELECT i.deposit_amount FROM core.price_list_item i
                JOIN core.price_list l USING (price_list_id)
               WHERE i.product_id = p_product_id AND l.is_active
                 AND i.deposit_amount IS NOT NULL
                 AND i.price_list_id = ANY (v_lists)
               ORDER BY array_position(v_lists, i.price_list_id) LIMIT 1),
             p.default_deposit)
      INTO unit_price, deposit_amount
      FROM core.product p
     WHERE p.product_id = p_product_id;
END$$;

-- Shorthand to post a stock movement
CREATE FUNCTION core.move_stock(
    p_branch_id INT, p_location_id INT, p_product_id INT, p_state core.stock_state,
    p_qty INT, p_type core.movement_type, p_ref_type TEXT, p_ref_id BIGINT,
    p_ref_no TEXT, p_user_id INT, p_note TEXT DEFAULT NULL
) RETURNS VOID
LANGUAGE sql SET search_path = core, pg_temp AS $$
    INSERT INTO core.stock_movement
           (branch_id, location_id, product_id, stock_state, qty_change, movement_type,
            ref_type, ref_id, ref_no, note, created_by)
    SELECT p_branch_id, p_location_id, p_product_id, p_state, p_qty, p_type,
           p_ref_type, p_ref_id, p_ref_no, p_note, p_user_id
     WHERE p_qty <> 0;
$$;

-- Builds the JSON receipt returned by create_sale (also used for idempotent replays)
CREATE FUNCTION core.sale_receipt(p_sale_id BIGINT) RETURNS JSONB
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
        'bottles_held', (SELECT COALESCE(sum(qty_held), 0) FROM core.customer_bottle_balance
                          WHERE customer_id = s.customer_id)
    )
    FROM core.sale s
    JOIN core.branch b USING (branch_id)
    LEFT JOIN core.customer c ON c.customer_id = s.customer_id
    LEFT JOIN core.customer_account a ON a.customer_id = s.customer_id
    WHERE s.sale_id = p_sale_id;
$$;
