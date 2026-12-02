-- @check: SELECT to_regclass('core.bill') IS NOT NULL
-- =====================================================================
-- 19_monthly_billing.sql   (migration - applied by update.bat)
--   Khata customers and monthly bills.
--   * Customers are "pay each time" or "monthly bill" (billing_mode)
--   * Sales can be put on khata (needs permission sales.credit); a monthly
--     customer with credit limit 0 has no limit
--   * Monthly bills: opening balance + the month's sales - payments = amount due.
--     A new bill carries forward any older unpaid bill.
--   * Payments are applied to open bills automatically (oldest first);
--     partial payments leave the bill "partly paid"; a manager can write off
--     what is left. Paid bills are settled.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- ---------------------------------------------------------------------
-- Permissions
-- ---------------------------------------------------------------------
INSERT INTO core.permission (sort_order, module, code, label, description) VALUES
 (25, 'Counter', 'sales.credit',       'Put sales on khata',          'Customer pays later (monthly bill or account)'),
 (46, 'Billing', 'billing.view',       'See bills',                   NULL),
 (47, 'Billing', 'billing.generate',   'Create and cancel monthly bills', NULL),
 (48, 'Billing', 'billing.writeoff',   'Write off what is left on a bill', NULL)
ON CONFLICT (code) DO NOTHING;

-- give them to the matching starting profiles (if they still exist)
INSERT INTO core.access_profile_permission (profile_id, code)
SELECT p.profile_id, c.code
  FROM core.access_profile p
  JOIN (VALUES ('manager', 'sales.credit'), ('manager', 'billing.view'), ('manager', 'billing.generate'),
               ('manager', 'billing.writeoff'), ('cashier', 'sales.credit'), ('cashier', 'billing.view'),
               ('rider', 'sales.credit')) AS c(profile, code)
    ON lower(p.name) = c.profile
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
-- Customers: billing mode
-- ---------------------------------------------------------------------
ALTER TABLE core.customer ADD COLUMN billing_mode TEXT NOT NULL DEFAULT 'PAY_NOW'
    CHECK (billing_mode IN ('PAY_NOW', 'MONTHLY'));



CREATE FUNCTION api.set_customer_billing(p_user_id INT, p_customer_id BIGINT, p_mode TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_branch, ARRAY['customers.edit', 'customers.create']);
    IF p_mode NOT IN ('PAY_NOW', 'MONTHLY') THEN RAISE EXCEPTION 'Unknown billing type' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.customer SET billing_mode = p_mode WHERE customer_id = p_customer_id;
END$$;

-- ---------------------------------------------------------------------
-- Bills
-- ---------------------------------------------------------------------
CREATE TABLE core.bill (
    bill_id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bill_no         TEXT NOT NULL UNIQUE,
    branch_id       INT NOT NULL REFERENCES core.branch,
    customer_id     BIGINT NOT NULL REFERENCES core.customer,
    period_from     DATE NOT NULL,
    period_to       DATE NOT NULL,
    opening_balance NUMERIC(12,2) NOT NULL,      -- account balance before the period (+ owed / - advance)
    charges         NUMERIC(12,2) NOT NULL,      -- sales (incl. deposits) in the period
    credits         NUMERIC(12,2) NOT NULL,      -- payments, refunds and voids in the period
    closing_balance NUMERIC(12,2) NOT NULL,      -- opening + charges - credits
    amount_due      NUMERIC(12,2) NOT NULL CHECK (amount_due >= 0),
    paid_amount     NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (paid_amount >= 0),
    written_off     NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (written_off >= 0),
    status          TEXT NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'PARTIAL', 'PAID', 'CARRIED', 'CANCELLED')),
    due_date        DATE NOT NULL,
    carried_into    BIGINT REFERENCES core.bill,
    snapshot        JSONB NOT NULL,               -- the bill as printed: sales and payments of the period
    notes           TEXT,
    created_by      INT NOT NULL REFERENCES core.app_user,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    cancelled_by    INT REFERENCES core.app_user,
    cancelled_at    TIMESTAMPTZ,
    cancel_reason   TEXT,
    CONSTRAINT ck_bill_period CHECK (period_to >= period_from),
    CONSTRAINT ck_bill_paid CHECK (paid_amount + written_off <= amount_due)
);
CREATE INDEX ix_bill_customer ON core.bill (customer_id, period_to);
CREATE INDEX ix_bill_branch_period ON core.bill (branch_id, period_to);
CREATE INDEX ix_bill_open ON core.bill (customer_id) WHERE status IN ('OPEN', 'PARTIAL');
CREATE TRIGGER trg_audit_bill AFTER UPDATE ON core.bill FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('bill_id');

CREATE TABLE core.bill_payment (
    bill_id    BIGINT NOT NULL REFERENCES core.bill,
    payment_id BIGINT NOT NULL REFERENCES core.payment,
    amount     NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (bill_id, payment_id)
);
CREATE INDEX ix_bill_payment_payment ON core.bill_payment (payment_id);

-- customers now show their billing type and what is open on bills (columns added at the end)
CREATE OR REPLACE VIEW api.v_customer_overview AS
SELECT c.customer_id, c.code, c.branch_id, c.full_name, c.phone, c.alt_phone,
       c.customer_type, c.credit_limit, c.route_id, r.name AS route_name, c.is_active,
       a.balance                               AS account_balance,
       GREATEST(c.credit_limit - a.balance, 0) AS credit_available,
       COALESCE(bb.bottles_held, 0)            AS bottles_held,
       COALESCE(bb.deposit_held, 0)            AS deposit_held,
       ad.address_line, ad.area,
       ls.last_sale_at,
       COALESCE(bb.bottles_owned, 0)           AS bottles_owned,
       ad.landmark, c.notes, c.price_list_id, pl.name AS price_list_name,
       c.billing_mode,
       (SELECT COALESCE(sum(b.amount_due - b.paid_amount - b.written_off), 0) FROM core.bill b
         WHERE b.customer_id = c.customer_id AND b.status IN ('OPEN', 'PARTIAL')) AS open_bills_amount
  FROM core.customer c
  JOIN core.customer_account a USING (customer_id)
  LEFT JOIN core.route r ON r.route_id = c.route_id
  LEFT JOIN core.price_list pl ON pl.price_list_id = c.price_list_id
  LEFT JOIN LATERAL (SELECT sum(qty_held) AS bottles_held, sum(deposit_held) AS deposit_held,
                            sum(owned_qty) AS bottles_owned
                       FROM core.customer_bottle_balance WHERE customer_id = c.customer_id) bb ON TRUE
  LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
  LEFT JOIN LATERAL (SELECT max(created_at) AS last_sale_at FROM core.sale
                      WHERE customer_id = c.customer_id AND status = 'COMPLETED') ls ON TRUE;

CREATE FUNCTION core.bill_status(p_bill core.bill) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_bill.status IN ('CARRIED', 'CANCELLED') THEN p_bill.status
                WHEN p_bill.paid_amount + p_bill.written_off >= p_bill.amount_due THEN 'PAID'
                WHEN p_bill.paid_amount + p_bill.written_off > 0 THEN 'PARTIAL'
                ELSE 'OPEN' END;
$$;

-- Apply (what is left of) a payment to the customer's open bills, oldest first
CREATE FUNCTION core.allocate_payment(p_payment_id BIGINT) RETURNS NUMERIC
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_pay  core.payment;
    v_left NUMERIC(12,2);
    v_bill core.bill;
    v_take NUMERIC(12,2);
BEGIN
    SELECT * INTO v_pay FROM core.payment WHERE payment_id = p_payment_id;
    IF NOT FOUND OR v_pay.customer_id IS NULL OR v_pay.status <> 'COMPLETED' THEN RETURN 0; END IF;
    v_left := v_pay.amount - COALESCE((SELECT sum(amount) FROM core.bill_payment WHERE payment_id = p_payment_id), 0);

    FOR v_bill IN SELECT * FROM core.bill
                   WHERE customer_id = v_pay.customer_id AND status IN ('OPEN', 'PARTIAL')
                   ORDER BY period_to, bill_id FOR UPDATE
    LOOP
        EXIT WHEN v_left <= 0;
        v_take := LEAST(v_left, v_bill.amount_due - v_bill.paid_amount - v_bill.written_off);
        CONTINUE WHEN v_take <= 0;
        INSERT INTO core.bill_payment (bill_id, payment_id, amount) VALUES (v_bill.bill_id, p_payment_id, v_take)
        ON CONFLICT (bill_id, payment_id) DO UPDATE SET amount = core.bill_payment.amount + EXCLUDED.amount;
        v_bill.paid_amount := v_bill.paid_amount + v_take;
        UPDATE core.bill SET paid_amount = v_bill.paid_amount, status = core.bill_status(v_bill)
         WHERE bill_id = v_bill.bill_id;
        v_left := v_left - v_take;
    END LOOP;
    RETURN v_left;   -- not used by any bill (advance or pays the running month)
END$$;

-- What happened on the account between two dates
CREATE FUNCTION core.account_snapshot(p_customer_id BIGINT, p_from DATE, p_to DATE) RETURNS JSONB
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    WITH led AS (
        SELECT l.*, (l.created_at AT TIME ZONE 'Asia/Karachi')::DATE AS day FROM core.customer_ledger l
         WHERE l.customer_id = p_customer_id
    )
    SELECT jsonb_build_object(
        'opening', (SELECT COALESCE(sum(debit - credit), 0) FROM led WHERE day < p_from),
        'charges', (SELECT COALESCE(sum(debit), 0) FROM led WHERE day BETWEEN p_from AND p_to),
        'credits', (SELECT COALESCE(sum(credit), 0) FROM led WHERE day BETWEEN p_from AND p_to),
        'closing', (SELECT COALESCE(sum(debit - credit), 0) FROM led WHERE day <= p_to),
        'sales', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                     'date', s.business_date, 'invoice_no', s.invoice_no, 'channel', s.channel,
                     'items', (SELECT string_agg(sl.qty || ' × ' || p.name, ', ' ORDER BY sl.line_no)
                                 FROM core.sale_line sl JOIN core.product p USING (product_id) WHERE sl.sale_id = s.sale_id),
                     'deposit', s.deposit_total, 'amount', s.grand_total, 'paid_at_sale', LEAST(s.paid_amount, s.grand_total),
                     'status', s.status) ORDER BY s.created_at)
                   FROM core.sale s
                  WHERE s.customer_id = p_customer_id AND s.business_date BETWEEN p_from AND p_to), '[]'),
        'payments', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                     'date', l.day, 'type', l.entry_type, 'ref_no', l.ref_no, 'note', l.note, 'amount', l.credit) ORDER BY l.entry_id)
                   FROM led l WHERE l.day BETWEEN p_from AND p_to AND l.credit > 0), '[]'),
        'water', (SELECT jsonb_build_object(
                     'bottles_out', COALESCE(sum(sl.qty) FILTER (WHERE p.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0),
                     'empties_in', COALESCE(sum(sl.empties_returned), 0))
                    FROM core.sale s JOIN core.sale_line sl USING (sale_id) JOIN core.product p USING (product_id)
                   WHERE s.customer_id = p_customer_id AND s.status = 'COMPLETED' AND s.business_date BETWEEN p_from AND p_to),
        'bottles_held', (SELECT COALESCE(sum(qty_held), 0) FROM core.customer_bottle_balance WHERE customer_id = p_customer_id)
    );
$$;

-- Create bills for one month (or any period).
-- p_scope: MONTHLY = monthly customers of the branch, ALL = every customer of the branch with
-- something owed or bought in the period, CUSTOMER = only p_customer_id.
CREATE FUNCTION api.generate_bills(
    p_user_id INT, p_branch_id INT, p_from DATE, p_to DATE,
    p_scope TEXT DEFAULT 'MONTHLY', p_customer_id BIGINT DEFAULT NULL, p_due_days INT DEFAULT 10
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    c        RECORD;
    v_snap   JSONB;
    v_id     BIGINT;
    v_no     TEXT;
    v_closing NUMERIC(12,2);
    v_created INT := 0;
    v_skipped INT := 0;
    v_nothing INT := 0;
    v_pay    RECORD;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['billing.generate']);
    IF p_to < p_from THEN RAISE EXCEPTION '"To" date is before "from" date' USING ERRCODE = 'WP422'; END IF;
    IF p_to > current_date THEN
        RAISE EXCEPTION 'Bills cannot cover future days' USING ERRCODE = 'WP422';
    END IF;
    IF p_scope NOT IN ('MONTHLY', 'ALL', 'CUSTOMER') OR (p_scope = 'CUSTOMER' AND p_customer_id IS NULL) THEN
        RAISE EXCEPTION 'Choose who to bill' USING ERRCODE = 'WP422';
    END IF;

    FOR c IN
        SELECT cu.customer_id FROM core.customer cu
         WHERE cu.branch_id = p_branch_id AND cu.is_active
           AND (p_scope <> 'MONTHLY' OR cu.billing_mode = 'MONTHLY')
           AND (p_scope <> 'CUSTOMER' OR cu.customer_id = p_customer_id)
         ORDER BY cu.full_name
         FOR UPDATE
    LOOP
        -- a bill already covers (part of) this period
        IF EXISTS (SELECT 1 FROM core.bill b WHERE b.customer_id = c.customer_id AND b.status <> 'CANCELLED'
                     AND b.period_from <= p_to AND b.period_to >= p_from) THEN
            v_skipped := v_skipped + 1;
            CONTINUE;
        END IF;

        v_snap := core.account_snapshot(c.customer_id, p_from, p_to);
        v_closing := (v_snap->>'closing')::NUMERIC;
        IF v_closing <= 0 AND (v_snap->>'charges')::NUMERIC = 0 THEN
            v_nothing := v_nothing + 1;      -- nothing bought and nothing owed
            CONTINUE;
        END IF;

        v_no := core.next_doc_no(p_branch_id, 'BILL');
        INSERT INTO core.bill (bill_no, branch_id, customer_id, period_from, period_to, opening_balance, charges, credits,
                               closing_balance, amount_due, status, due_date, snapshot, created_by)
        VALUES (v_no, p_branch_id, c.customer_id, p_from, p_to, (v_snap->>'opening')::NUMERIC, (v_snap->>'charges')::NUMERIC,
                (v_snap->>'credits')::NUMERIC, v_closing, GREATEST(v_closing, 0),
                CASE WHEN v_closing > 0 THEN 'OPEN' ELSE 'PAID' END,
                p_to + GREATEST(COALESCE(p_due_days, 10), 0), v_snap, p_user_id)
        RETURNING bill_id INTO v_id;

        -- older unpaid bills are included in this one's opening balance
        UPDATE core.bill SET status = 'CARRIED', carried_into = v_id
         WHERE customer_id = c.customer_id AND bill_id <> v_id AND status IN ('OPEN', 'PARTIAL');

        -- account payments made after the period but before this bill pay it first
        FOR v_pay IN SELECT y.payment_id FROM core.payment y
                      WHERE y.customer_id = c.customer_id AND y.sale_id IS NULL AND y.status = 'COMPLETED'
                        AND y.business_date > p_to
                        AND y.amount > COALESCE((SELECT sum(amount) FROM core.bill_payment bp WHERE bp.payment_id = y.payment_id), 0)
                      ORDER BY y.payment_id
        LOOP
            PERFORM core.allocate_payment(v_pay.payment_id);
        END LOOP;
        v_created := v_created + 1;
    END LOOP;

    RETURN jsonb_build_object('created', v_created, 'already_billed', v_skipped, 'nothing_due', v_nothing);
END$$;

-- Payment against a bill (partial or full). Any amount above what is due stays as advance.
CREATE FUNCTION api.receive_bill_payment(
    p_user_id INT, p_bill_id BIGINT, p_amount NUMERIC, p_method core.payment_method,
    p_idempotency_key UUID, p_reference TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_bill core.bill;
    v_res  JSONB;
BEGIN
    SELECT * INTO v_bill FROM core.bill WHERE bill_id = p_bill_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_bill.branch_id, ARRAY['payments.receive']);
    IF v_bill.status NOT IN ('OPEN', 'PARTIAL') AND NOT EXISTS (SELECT 1 FROM core.payment WHERE idempotency_key = p_idempotency_key) THEN
        RAISE EXCEPTION 'Bill % is %', v_bill.bill_no,
              CASE v_bill.status WHEN 'PAID' THEN 'already paid' WHEN 'CARRIED' THEN 'carried into a newer bill'
                   ELSE 'cancelled' END USING ERRCODE = 'WP409';
    END IF;
    v_res := api.receive_payment(p_user_id, v_bill.branch_id, v_bill.customer_id, p_amount, p_method,
                                 p_idempotency_key, p_reference, 'Bill ' || v_bill.bill_no);
    RETURN v_res || (SELECT jsonb_build_object('bill_no', b.bill_no, 'bill_status', b.status,
                                               'bill_remaining', b.amount_due - b.paid_amount - b.written_off)
                       FROM core.bill b WHERE b.bill_id = p_bill_id);
END$$;

-- Close a bill by writing off what is left (discount / bad debt). Reduces the account.
CREATE FUNCTION api.write_off_bill(p_user_id INT, p_bill_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_bill core.bill;
    v_left NUMERIC(12,2);
BEGIN
    SELECT * INTO v_bill FROM core.bill WHERE bill_id = p_bill_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_bill.branch_id, ARRAY['billing.writeoff']);
    IF v_bill.status NOT IN ('OPEN', 'PARTIAL') THEN RAISE EXCEPTION 'Only unpaid bills can be written off' USING ERRCODE = 'WP409'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422'; END IF;
    v_left := v_bill.amount_due - v_bill.paid_amount - v_bill.written_off;

    INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit, ref_type, ref_id, ref_no, note, created_by)
    VALUES (v_bill.customer_id, v_bill.branch_id, 'ADJUSTMENT', v_left, 'BILL', p_bill_id, v_bill.bill_no,
            'Written off: ' || p_reason, p_user_id);
    v_bill.written_off := v_bill.written_off + v_left;
    UPDATE core.bill SET written_off = v_bill.written_off, status = core.bill_status(v_bill),
                         notes = concat_ws(' | ', notes, 'Written off ' || v_left || ': ' || p_reason)
     WHERE bill_id = p_bill_id;
    RETURN jsonb_build_object('bill_id', p_bill_id, 'written_off', v_left, 'status', 'PAID');
END$$;

-- Cancel a bill nobody has paid yet (e.g. made by mistake); bills it carried become open again
CREATE FUNCTION api.cancel_bill(p_user_id INT, p_bill_id BIGINT, p_reason TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_bill core.bill;
BEGIN
    SELECT * INTO v_bill FROM core.bill WHERE bill_id = p_bill_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_bill.branch_id, ARRAY['billing.generate']);
    IF v_bill.status = 'CANCELLED' THEN RAISE EXCEPTION 'Already cancelled' USING ERRCODE = 'WP409'; END IF;
    IF v_bill.paid_amount > 0 OR v_bill.written_off > 0 THEN
        RAISE EXCEPTION 'Payments are recorded against this bill; it cannot be cancelled' USING ERRCODE = 'WP409';
    END IF;
    IF v_bill.status = 'CARRIED' THEN RAISE EXCEPTION 'Cancel the newer bill first' USING ERRCODE = 'WP409'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.bill SET status = 'CANCELLED', cancelled_by = p_user_id, cancelled_at = now(), cancel_reason = p_reason
     WHERE bill_id = p_bill_id;
    UPDATE core.bill SET carried_into = NULL, status = 'OPEN' WHERE carried_into = p_bill_id;
    UPDATE core.bill b SET status = core.bill_status(b) WHERE b.customer_id = v_bill.customer_id AND b.status = 'OPEN';
END$$;

CREATE VIEW api.v_bills AS
SELECT b.bill_id, b.bill_no, b.branch_id, b.customer_id, c.code AS customer_code, c.full_name AS customer_name, c.phone,
       ad.address_line, ad.area, c.billing_mode,
       b.period_from, b.period_to, b.opening_balance, b.charges, b.credits, b.closing_balance,
       b.amount_due, b.paid_amount, b.written_off, b.amount_due - b.paid_amount - b.written_off AS remaining,
       b.status, b.due_date, (b.status IN ('OPEN', 'PARTIAL') AND b.due_date < current_date) AS overdue,
       b.carried_into, cb.bill_no AS carried_into_no, b.notes, b.created_at, u.full_name AS created_by_name,
       b.cancel_reason, b.cancelled_at, acc.balance AS account_balance
  FROM core.bill b
  JOIN core.customer c USING (customer_id)
  JOIN core.customer_account acc USING (customer_id)
  LEFT JOIN core.customer_address ad ON ad.customer_id = c.customer_id AND ad.is_default
  LEFT JOIN core.bill cb ON cb.bill_id = b.carried_into
  JOIN core.app_user u ON u.user_id = b.created_by;

CREATE FUNCTION api.get_bill(p_user_id INT, p_bill_id BIGINT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.bill WHERE bill_id = p_bill_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bill not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_branch, ARRAY['billing.view']);
    RETURN (SELECT to_jsonb(v) FROM api.v_bills v WHERE v.bill_id = p_bill_id)
        || jsonb_build_object(
            'snapshot', (SELECT snapshot FROM core.bill WHERE bill_id = p_bill_id),
            'branch', (SELECT jsonb_build_object('name', name, 'address', address, 'phone', phone) FROM core.branch WHERE branch_id = v_branch),
            'payments', COALESCE((SELECT jsonb_agg(jsonb_build_object('date', y.received_at, 'method', y.method, 'reference', y.reference,
                                                                     'amount', bp.amount, 'received_by', u.full_name) ORDER BY y.received_at)
                                    FROM core.bill_payment bp JOIN core.payment y USING (payment_id)
                                    JOIN core.app_user u ON u.user_id = y.received_by
                                   WHERE bp.bill_id = p_bill_id), '[]'));
END$$;


-- ---------------------------------------------------------------------
-- Sales: khata permission and monthly no-limit; account payments pay bills
-- ---------------------------------------------------------------------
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
    v_user := core.authorize_perm(p_user_id, p_branch_id, ARRAY['sales.create']);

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
    IF v_disc_total > 0 AND NOT core.has_perm(p_user_id, 'sales.discount') THEN
        RAISE EXCEPTION 'You do not have permission to give discounts' USING ERRCODE = 'WP403';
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
            IF NOT core.has_perm(p_user_id, 'sales.price_override') THEN
                RAISE EXCEPTION 'You do not have permission to change prices' USING ERRCODE = 'WP403';
            END IF;
            v_price := (v_line->>'unit_price')::NUMERIC;
        END IF;
        IF v_disc > 0 AND NOT core.has_perm(p_user_id, 'sales.discount') THEN
            RAISE EXCEPTION 'You do not have permission to give discounts' USING ERRCODE = 'WP403';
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
        IF v_grand - v_paid > 0 AND NOT core.has_perm(p_user_id, 'sales.credit') THEN
            RAISE EXCEPTION 'You do not have permission to put sales on khata' USING ERRCODE = 'WP403';
        END IF;
        -- monthly-bill customers with credit limit 0 have no limit
        IF v_new_bal > v_cust.credit_limit AND v_new_bal > v_balance
           AND NOT (v_cust.billing_mode = 'MONTHLY' AND v_cust.credit_limit = 0) THEN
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

CREATE OR REPLACE FUNCTION api.receive_payment(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_amount NUMERIC,
    p_method core.payment_method, p_idempotency_key UUID,
    p_reference TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_pay_id BIGINT;
    v_no     TEXT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['payments.receive']);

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

    PERFORM core.allocate_payment(v_pay_id);   -- pays open monthly bills, oldest first

    RETURN jsonb_build_object('payment_id', v_pay_id, 'receipt_no', v_no, 'amount', p_amount,
           'balance', (SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id));
END$$;

-- =====================================================================
REVOKE ALL ON FUNCTION core.bill_status(core.bill), core.allocate_payment(BIGINT),
                       core.account_snapshot(BIGINT, DATE, DATE) FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 19 applied.'
