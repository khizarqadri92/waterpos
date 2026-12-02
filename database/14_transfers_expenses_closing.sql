-- @check: SELECT to_regprocedure('api.close_day(integer,integer,date,numeric,text,numeric)') IS NOT NULL
-- =====================================================================
-- 14_transfers_expenses_closing.sql   (migration - applied by update.bat)
--   * Stock transfers between branches (send -> in transit -> receive)
--   * Expenses (fuel, salaries, electricity...) incl. paid stock purchases
--   * Daily summary, day closing (drawer count) and daily profit
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- =====================================================================
-- TRANSFERS  (tables core.stock_transfer / _line already exist)
-- =====================================================================
CREATE FUNCTION api.send_transfer(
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

        IF v_prod.kind = 'WATER_RETURNABLE' THEN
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

-- p_items (optional): [{"product_id":1,"state":"FILLED","received_qty":18}] - default: everything sent
CREATE FUNCTION api.receive_transfer(p_user_id INT, p_transfer_id BIGINT, p_items JSONB DEFAULT NULL, p_notes TEXT DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v       core.stock_transfer;
    v_to_br INT;
    l       RECORD;
    v_recv  INT;
    v_short INT := 0;
BEGIN
    SELECT * INTO v FROM core.stock_transfer WHERE transfer_id = p_transfer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found' USING ERRCODE = 'WP404'; END IF;
    SELECT branch_id INTO v_to_br FROM core.stock_location WHERE location_id = v.to_location_id;
    PERFORM core.authorize(p_user_id, v_to_br, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF v.status <> 'DISPATCHED' THEN
        RAISE EXCEPTION 'Transfer % is %', v.transfer_no, lower(v.status::TEXT) USING ERRCODE = 'WP409';
    END IF;

    FOR l IN SELECT * FROM core.stock_transfer_line WHERE transfer_id = p_transfer_id LOOP
        v_recv := l.qty;
        IF p_items IS NOT NULL THEN
            SELECT (i->>'received_qty')::INT INTO v_recv
              FROM jsonb_array_elements(p_items) i
             WHERE (i->>'product_id')::INT = l.product_id
               AND COALESCE(i->>'state', l.stock_state::TEXT) = l.stock_state::TEXT
             LIMIT 1;
            v_recv := COALESCE(v_recv, l.qty);
        END IF;
        IF v_recv < 0 OR v_recv > l.qty THEN
            RAISE EXCEPTION 'Received quantity must be between 0 and %', l.qty USING ERRCODE = 'WP422';
        END IF;
        UPDATE core.stock_transfer_line SET received_qty = v_recv
         WHERE transfer_id = p_transfer_id AND product_id = l.product_id AND stock_state = l.stock_state;
        PERFORM core.move_stock(v_to_br, v.to_location_id, l.product_id, l.stock_state, v_recv, 'TRANSFER_IN',
                                'TRANSFER', p_transfer_id, v.transfer_no, p_user_id, p_notes);
        v_short := v_short + (l.qty - v_recv);
    END LOOP;

    UPDATE core.stock_transfer
       SET status = 'RECEIVED', received_by = p_user_id, received_at = now(),
           notes = concat_ws(' | ', notes, p_notes)
     WHERE transfer_id = p_transfer_id;

    RETURN jsonb_build_object('transfer_id', p_transfer_id, 'transfer_no', v.transfer_no, 'short', v_short);
END$$;

-- Not received yet: put everything back into the sending branch
CREATE FUNCTION api.cancel_transfer(p_user_id INT, p_transfer_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v         core.stock_transfer;
    v_from_br INT;
    l         RECORD;
BEGIN
    SELECT * INTO v FROM core.stock_transfer WHERE transfer_id = p_transfer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found' USING ERRCODE = 'WP404'; END IF;
    SELECT branch_id INTO v_from_br FROM core.stock_location WHERE location_id = v.from_location_id;
    PERFORM core.authorize(p_user_id, v_from_br, ARRAY['OWNER','MANAGER']::core.user_role[]);
    IF v.status <> 'DISPATCHED' THEN
        RAISE EXCEPTION 'Only transfers still on the way can be cancelled' USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422'; END IF;

    FOR l IN SELECT * FROM core.stock_transfer_line WHERE transfer_id = p_transfer_id LOOP
        PERFORM core.move_stock(v_from_br, v.from_location_id, l.product_id, l.stock_state, l.qty, 'VOID_REVERSAL',
                                'TRANSFER', p_transfer_id, v.transfer_no, p_user_id, 'Cancelled: ' || p_reason);
    END LOOP;
    UPDATE core.stock_transfer SET status = 'CANCELLED', notes = concat_ws(' | ', notes, 'Cancelled: ' || p_reason)
     WHERE transfer_id = p_transfer_id;
    RETURN jsonb_build_object('transfer_id', p_transfer_id, 'status', 'CANCELLED');
END$$;

CREATE VIEW api.v_transfers AS
SELECT t.transfer_id, t.transfer_no, t.status, t.notes,
       fl.branch_id AS from_branch_id, fb.name AS from_branch,
       tl.branch_id AS to_branch_id,   tb.name AS to_branch,
       t.created_at, cu.full_name AS sent_by, t.received_at, ru.full_name AS received_by,
       (SELECT jsonb_agg(jsonb_build_object('product_id', l.product_id, 'product', p.name, 'state', l.stock_state,
                                            'qty', l.qty, 'received_qty', l.received_qty) ORDER BY p.name)
          FROM core.stock_transfer_line l JOIN core.product p USING (product_id)
         WHERE l.transfer_id = t.transfer_id) AS lines
  FROM core.stock_transfer t
  JOIN core.stock_location fl ON fl.location_id = t.from_location_id
  JOIN core.stock_location tl ON tl.location_id = t.to_location_id
  JOIN core.branch fb ON fb.branch_id = fl.branch_id
  JOIN core.branch tb ON tb.branch_id = tl.branch_id
  LEFT JOIN core.app_user cu ON cu.user_id = t.created_by
  LEFT JOIN core.app_user ru ON ru.user_id = t.received_by;

-- Branch list any signed-in user may read (for "send to" pickers)
CREATE VIEW api.v_branch_names AS
SELECT branch_id, code, name FROM core.branch WHERE is_active;

-- =====================================================================
-- EXPENSES
-- =====================================================================
CREATE TYPE core.expense_source AS ENUM ('CASH_DRAWER', 'BANK', 'OWNER');

CREATE TABLE core.expense_category (
    category_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        TEXT NOT NULL UNIQUE,
    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order  INT NOT NULL DEFAULT 0
);
INSERT INTO core.expense_category (name, sort_order) VALUES
    ('Stock purchases', 1), ('Fuel', 2), ('Salaries and wages', 3), ('Electricity', 4), ('Rent', 5),
    ('Repairs and maintenance', 6), ('Filters and chemicals', 7), ('Food and tea', 8), ('Other', 99);

CREATE TABLE core.expense (
    expense_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    expense_no    TEXT NOT NULL UNIQUE,
    branch_id     INT NOT NULL REFERENCES core.branch,
    business_date DATE NOT NULL DEFAULT current_date,
    category_id   INT NOT NULL REFERENCES core.expense_category,
    amount        NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    paid_from     core.expense_source NOT NULL DEFAULT 'CASH_DRAWER',
    description   TEXT,
    ref_no        TEXT,                       -- e.g. the GRN number of a paid stock receipt
    status        core.doc_status NOT NULL DEFAULT 'COMPLETED',
    created_by    INT NOT NULL REFERENCES core.app_user,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    voided_by     INT REFERENCES core.app_user,
    voided_at     TIMESTAMPTZ,
    void_reason   TEXT
);
CREATE INDEX ix_expense_branch_date ON core.expense (branch_id, business_date);
CREATE TRIGGER trg_audit_expense AFTER UPDATE ON core.expense
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('expense_id');

CREATE FUNCTION api.add_expense(
    p_user_id INT, p_branch_id INT, p_category_id INT, p_amount NUMERIC,
    p_paid_from core.expense_source DEFAULT 'CASH_DRAWER', p_description TEXT DEFAULT NULL,
    p_business_date DATE DEFAULT current_date, p_ref_no TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user core.app_user;
    v_id   BIGINT;
    v_no   TEXT;
    v_date DATE := COALESCE(p_business_date, current_date);
BEGIN
    v_user := core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF COALESCE(p_amount, 0) <= 0 THEN RAISE EXCEPTION 'Amount must be more than zero' USING ERRCODE = 'WP422'; END IF;
    IF v_date > current_date THEN RAISE EXCEPTION 'Date cannot be in the future' USING ERRCODE = 'WP422'; END IF;
    IF v_date <> current_date AND v_user.role = 'CASHIER' THEN
        RAISE EXCEPTION 'Only a manager can record an expense for another day' USING ERRCODE = 'WP403';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.expense_category WHERE category_id = p_category_id AND is_active) THEN
        RAISE EXCEPTION 'Choose an expense type' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'EXP');
    INSERT INTO core.expense (expense_no, branch_id, business_date, category_id, amount, paid_from,
                              description, ref_no, created_by)
    VALUES (v_no, p_branch_id, v_date, p_category_id, p_amount, p_paid_from, p_description, p_ref_no, p_user_id)
    RETURNING expense_id INTO v_id;
    RETURN jsonb_build_object('expense_id', v_id, 'expense_no', v_no);
END$$;

CREATE FUNCTION api.void_expense(p_user_id INT, p_expense_id BIGINT, p_reason TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.expense;
BEGIN
    SELECT * INTO v FROM core.expense WHERE expense_id = p_expense_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize(p_user_id, v.branch_id, ARRAY['OWNER','MANAGER']::core.user_role[]);
    IF v.status = 'VOID' THEN RAISE EXCEPTION 'Already cancelled' USING ERRCODE = 'WP409'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.expense SET status = 'VOID', voided_by = p_user_id, voided_at = now(), void_reason = p_reason
     WHERE expense_id = p_expense_id;
END$$;

CREATE FUNCTION api.upsert_expense_category(p_user_id INT, p_category_id INT, p_name TEXT, p_is_active BOOLEAN DEFAULT TRUE)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER','MANAGER']::core.user_role[]);
    IF p_category_id IS NULL THEN
        INSERT INTO core.expense_category (name, sort_order) VALUES (trim(p_name), 50) RETURNING category_id INTO v_id;
    ELSE
        UPDATE core.expense_category SET name = trim(p_name), is_active = p_is_active
         WHERE category_id = p_category_id RETURNING category_id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'Expense type not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'An expense type called "%" already exists', p_name USING ERRCODE = 'WP409';
END$$;

-- Goods received AND paid for: stock + expense in one step
CREATE FUNCTION api.receive_stock_paid(
    p_user_id INT, p_branch_id INT, p_items JSONB, p_reference TEXT, p_notes TEXT,
    p_amount NUMERIC, p_paid_from core.expense_source DEFAULT 'CASH_DRAWER'
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_grn JSONB;
    v_exp JSONB;
BEGIN
    v_grn := api.receive_stock(p_user_id, p_branch_id, p_items, p_reference, p_notes);
    IF COALESCE(p_amount, 0) > 0 THEN
        v_exp := api.add_expense(p_user_id, p_branch_id,
                    (SELECT category_id FROM core.expense_category WHERE name = 'Stock purchases'),
                    p_amount, p_paid_from, concat_ws(' ', 'Stock received', p_reference), current_date, v_grn->>'grn_no');
        v_grn := v_grn || jsonb_build_object('expense_no', v_exp->>'expense_no');
    END IF;
    RETURN v_grn;
END$$;

CREATE VIEW api.v_expense_categories AS
SELECT category_id, name, is_active, sort_order FROM core.expense_category;

CREATE VIEW api.v_expenses AS
SELECT e.expense_id, e.expense_no, e.branch_id, e.business_date, e.category_id, c.name AS category,
       e.amount, e.paid_from, e.description, e.ref_no, e.status, e.created_at,
       e.created_by, u.full_name AS created_by_name, e.void_reason, e.voided_at
  FROM core.expense e
  JOIN core.expense_category c USING (category_id)
  JOIN core.app_user u ON u.user_id = e.created_by;

-- =====================================================================
-- DAILY SUMMARY, DAY CLOSING, PROFIT
-- =====================================================================
CREATE TABLE core.day_closing (
    branch_id      INT NOT NULL REFERENCES core.branch,
    business_date  DATE NOT NULL,
    cash_expected  NUMERIC(12,2) NOT NULL,
    cash_counted   NUMERIC(12,2) NOT NULL CHECK (cash_counted >= 0),
    difference     NUMERIC(12,2) NOT NULL,
    cash_left      NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (cash_left >= 0),  -- float kept for tomorrow
    summary        JSONB NOT NULL,
    notes          TEXT,
    closed_by      INT NOT NULL REFERENCES core.app_user,
    closed_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (branch_id, business_date)
);

CREATE FUNCTION api.daily_summary(p_user_id INT, p_branch_id INT, p_date DATE DEFAULT current_date)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_sales       JSONB;
    v_pay         JSONB;
    v_counter     NUMERIC(12,2);
    v_rider_cash  NUMERIC(12,2);
    v_handed      NUMERIC(12,2);
    v_settle_diff NUMERIC(12,2);
    v_refunds     NUMERIC(12,2);
    v_exp         JSONB;
    v_exp_total   NUMERIC(12,2);
    v_exp_drawer  NUMERIC(12,2);
    v_revenue     NUMERIC(12,2);
    v_expected    NUMERIC(12,2);
    v_opening     NUMERIC(12,2);
BEGIN
    PERFORM core.authorize(p_user_id, p_branch_id);

    -- cash left in the drawer at the last closing before this day
    SELECT COALESCE((SELECT cash_left FROM core.day_closing
                      WHERE branch_id = p_branch_id AND business_date < p_date
                      ORDER BY business_date DESC LIMIT 1), 0)
      INTO v_opening;

    SELECT jsonb_build_object(
             'invoices',      count(*) FILTER (WHERE status = 'COMPLETED'),
             'voided',        count(*) FILTER (WHERE status = 'VOID'),
             'counter_sales', count(*) FILTER (WHERE status = 'COMPLETED' AND channel = 'COUNTER'),
             'deliveries',    count(*) FILTER (WHERE status = 'COMPLETED' AND channel = 'DELIVERY'),
             'net_revenue',   COALESCE(sum(subtotal - discount_total) FILTER (WHERE status = 'COMPLETED'), 0),
             'discounts',     COALESCE(sum(discount_total) FILTER (WHERE status = 'COMPLETED'), 0),
             'deposits',      COALESCE(sum(deposit_total) FILTER (WHERE status = 'COMPLETED'), 0),
             'on_credit',     COALESCE(sum(GREATEST(balance_due, 0)) FILTER (WHERE status = 'COMPLETED'), 0)),
           COALESCE(sum(subtotal - discount_total) FILTER (WHERE status = 'COMPLETED'), 0)
      INTO v_sales, v_revenue
      FROM core.sale WHERE branch_id = p_branch_id AND business_date = p_date;

    SELECT COALESCE(jsonb_object_agg(method, amt), '{}'),
           COALESCE(sum(amt) FILTER (WHERE method = 'CASH'), 0)
      INTO v_pay, v_counter
      FROM (SELECT y.method::TEXT AS method, sum(y.amount) AS amt
              FROM core.payment y
             WHERE y.branch_id = p_branch_id AND y.business_date = p_date AND y.status = 'COMPLETED'
             GROUP BY y.method) m;

    SELECT COALESCE(sum(y.amount), 0) INTO v_rider_cash
      FROM core.payment y JOIN core.app_user u ON u.user_id = y.received_by
     WHERE y.branch_id = p_branch_id AND y.business_date = p_date AND y.status = 'COMPLETED'
       AND y.method = 'CASH' AND u.role = 'RIDER';
    v_counter := v_counter - v_rider_cash;

    SELECT COALESCE(sum(cash_counted), 0), COALESCE(sum(difference), 0) INTO v_handed, v_settle_diff
      FROM core.rider_settlement WHERE branch_id = p_branch_id AND business_date = p_date;

    SELECT COALESCE(sum(deposit_refunded), 0) INTO v_refunds
      FROM core.bottle_return WHERE branch_id = p_branch_id AND business_date = p_date AND refund_method = 'CASH';

    SELECT COALESCE(jsonb_agg(jsonb_build_object('category', category, 'amount', amt) ORDER BY amt DESC), '[]'),
           COALESCE(sum(amt), 0), COALESCE(sum(drawer), 0)
      INTO v_exp, v_exp_total, v_exp_drawer
      FROM (SELECT c.name AS category, sum(e.amount) AS amt,
                   sum(e.amount) FILTER (WHERE e.paid_from = 'CASH_DRAWER') AS drawer
              FROM core.expense e JOIN core.expense_category c USING (category_id)
             WHERE e.branch_id = p_branch_id AND e.business_date = p_date AND e.status = 'COMPLETED'
             GROUP BY c.name) x;

    v_expected := v_opening + v_counter + v_handed - v_refunds - v_exp_drawer;

    RETURN jsonb_build_object(
        'business_date', p_date,
        'opening_cash', v_opening,
        'sales', v_sales,
        'payments_by_method', v_pay,
        'counter_cash', v_counter,
        'rider_cash_collected', v_rider_cash,
        'rider_cash_handed_in', v_handed,
        'rider_settlement_difference', v_settle_diff,
        'deposit_refunds_cash', v_refunds,
        'expenses', v_exp,
        'expenses_total', v_exp_total,
        'expenses_from_drawer', v_exp_drawer,
        'expected_cash', v_expected,
        'profit', v_revenue - v_exp_total,
        'stock', (SELECT COALESCE(jsonb_agg(jsonb_build_object('product', product_name, 'filled', filled,
                                                               'empty', empty, 'good', good) ORDER BY product_name), '[]')
                    FROM api.v_branch_stock_summary WHERE branch_id = p_branch_id AND kind <> 'WATER_RETURNABLE'),
        'bottles_with_customers', (SELECT COALESCE(sum(bb.qty_held), 0) FROM core.customer_bottle_balance bb
                                     JOIN core.customer c USING (customer_id) WHERE c.branch_id = p_branch_id),
        'closing', (SELECT jsonb_build_object('cash_counted', d.cash_counted, 'cash_expected', d.cash_expected,
                                              'difference', d.difference, 'notes', d.notes, 'cash_left', d.cash_left,
                                              'closed_at', d.closed_at, 'closed_by', u.full_name)
                      FROM core.day_closing d JOIN core.app_user u ON u.user_id = d.closed_by
                     WHERE d.branch_id = p_branch_id AND d.business_date = p_date)
    );
END$$;

CREATE FUNCTION api.close_day(p_user_id INT, p_branch_id INT, p_date DATE, p_cash_counted NUMERIC,
                              p_notes TEXT DEFAULT NULL, p_cash_left NUMERIC DEFAULT 0)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user    core.app_user;
    v_summary JSONB;
    v_exp     NUMERIC(12,2);
BEGIN
    v_user := core.authorize(p_user_id, p_branch_id, ARRAY['OWNER','MANAGER','CASHIER']::core.user_role[]);
    IF p_date > current_date THEN RAISE EXCEPTION 'Cannot close a future day' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_cash_counted, -1) < 0 THEN RAISE EXCEPTION 'Enter the cash counted' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_cash_left, 0) < 0 OR COALESCE(p_cash_left, 0) > p_cash_counted THEN
        RAISE EXCEPTION 'Cash left in the drawer must be between 0 and the cash counted' USING ERRCODE = 'WP422';
    END IF;
    IF v_user.role = 'CASHIER' AND EXISTS (SELECT 1 FROM core.day_closing
                                            WHERE branch_id = p_branch_id AND business_date = p_date) THEN
        RAISE EXCEPTION 'This day is already closed. A manager can close it again.' USING ERRCODE = 'WP403';
    END IF;

    v_summary := api.daily_summary(p_user_id, p_branch_id, p_date) - 'closing';
    v_exp := (v_summary->>'expected_cash')::NUMERIC;

    INSERT INTO core.day_closing (branch_id, business_date, cash_expected, cash_counted, difference, cash_left,
                                  summary, notes, closed_by)
    VALUES (p_branch_id, p_date, v_exp, p_cash_counted, p_cash_counted - v_exp, COALESCE(p_cash_left, 0),
            v_summary, p_notes, p_user_id)
    ON CONFLICT (branch_id, business_date) DO UPDATE
       SET cash_expected = EXCLUDED.cash_expected, cash_counted = EXCLUDED.cash_counted,
           difference = EXCLUDED.difference, cash_left = EXCLUDED.cash_left,
           summary = EXCLUDED.summary, notes = EXCLUDED.notes,
           closed_by = EXCLUDED.closed_by, closed_at = now();

    RETURN jsonb_build_object('business_date', p_date, 'cash_expected', v_exp, 'cash_left', COALESCE(p_cash_left, 0),
                              'cash_counted', p_cash_counted, 'difference', p_cash_counted - v_exp);
END$$;

CREATE VIEW api.v_daily_profit AS
WITH s AS (
    SELECT branch_id, business_date, count(*) AS invoices,
           sum(subtotal - discount_total) AS revenue, sum(deposit_total) AS deposits
      FROM core.sale WHERE status = 'COMPLETED' GROUP BY 1, 2
), e AS (
    SELECT branch_id, business_date, sum(amount) AS expenses
      FROM core.expense WHERE status = 'COMPLETED' GROUP BY 1, 2
)
SELECT branch_id, business_date,
       COALESCE(s.invoices, 0) AS invoices, COALESCE(s.revenue, 0) AS revenue,
       COALESCE(s.deposits, 0) AS deposits, COALESCE(e.expenses, 0) AS expenses,
       COALESCE(s.revenue, 0) - COALESCE(e.expenses, 0) AS profit,
       d.cash_counted, d.difference AS cash_difference
  FROM s FULL JOIN e USING (branch_id, business_date)
  LEFT JOIN core.day_closing d USING (branch_id, business_date);

-- =====================================================================
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 14 applied.'
