-- =====================================================================
-- 03_triggers.sql
-- Triggers are used ONLY for:
--   1. timestamps            (updated_at)
--   2. ledger -> balance     (stock, customer money, customer bottles)
--   3. invariants            (no negative stock / bottles, immutable ledgers)
--   4. audit trail
-- Business flow (making a sale etc.) lives in explicit api.* functions.
--
-- Custom SQLSTATEs raised across the system (map these to HTTP in Python):
--   WP401 not authenticated / inactive user      -> 401
--   WP403 no permission for role / branch        -> 403
--   WP404 record not found                       -> 404
--   WP409 conflict: insufficient stock, etc.     -> 409
--   WP402 credit limit exceeded                  -> 402
--   WP422 validation error                       -> 422
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. updated_at
-- ---------------------------------------------------------------------
CREATE FUNCTION core.tg_set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END$$;

DO $$
DECLARE t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['price_list','branch','app_user','product','price_list_item',
                             'customer','delivery_order','sale']
    LOOP
        EXECUTE format('CREATE TRIGGER trg_%s_updated_at BEFORE UPDATE ON core.%I
                        FOR EACH ROW EXECUTE FUNCTION core.tg_set_updated_at()', t, t);
    END LOOP;
END$$;

-- ---------------------------------------------------------------------
-- New branch -> create its STORE location automatically
-- ---------------------------------------------------------------------
CREATE FUNCTION core.tg_branch_create_store() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO core.stock_location (branch_id, name, location_type)
    VALUES (NEW.branch_id, 'Main Store', 'STORE');
    RETURN NEW;
END$$;

CREATE TRIGGER trg_branch_create_store AFTER INSERT ON core.branch
    FOR EACH ROW EXECUTE FUNCTION core.tg_branch_create_store();

-- New customer -> create zero money account
CREATE FUNCTION core.tg_customer_create_account() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO core.customer_account (customer_id) VALUES (NEW.customer_id);
    RETURN NEW;
END$$;

CREATE TRIGGER trg_customer_create_account AFTER INSERT ON core.customer
    FOR EACH ROW EXECUTE FUNCTION core.tg_customer_create_account();

-- ---------------------------------------------------------------------
-- 2a. stock_movement -> stock_balance (and block negative stock)
-- The ON CONFLICT DO UPDATE takes a row lock on the balance row, so two
-- cashiers selling the last bottle at the same moment are serialised.
-- ---------------------------------------------------------------------
CREATE FUNCTION core.tg_stock_movement_apply() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_new_qty INT;
    v_name    TEXT;
BEGIN
    INSERT INTO core.stock_balance AS b (location_id, product_id, stock_state, qty)
    VALUES (NEW.location_id, NEW.product_id, NEW.stock_state, NEW.qty_change)
    ON CONFLICT (location_id, product_id, stock_state)
    DO UPDATE SET qty = b.qty + EXCLUDED.qty, updated_at = now()
    RETURNING qty INTO v_new_qty;

    IF v_new_qty < 0 THEN
        SELECT name INTO v_name FROM core.product WHERE product_id = NEW.product_id;
        RAISE EXCEPTION 'Insufficient stock: % (%) short by %',
              v_name, NEW.stock_state, -v_new_qty
              USING ERRCODE = 'WP409';
    END IF;
    RETURN NULL;
END$$;

CREATE TRIGGER trg_stock_movement_apply AFTER INSERT ON core.stock_movement
    FOR EACH ROW EXECUTE FUNCTION core.tg_stock_movement_apply();

-- ---------------------------------------------------------------------
-- 2b. customer_ledger -> customer_account.balance
-- ---------------------------------------------------------------------
CREATE FUNCTION core.tg_customer_ledger_apply() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE core.customer_account
       SET balance = balance + NEW.debit - NEW.credit,
           updated_at = now()
     WHERE customer_id = NEW.customer_id;
    RETURN NULL;
END$$;

CREATE TRIGGER trg_customer_ledger_apply AFTER INSERT ON core.customer_ledger
    FOR EACH ROW EXECUTE FUNCTION core.tg_customer_ledger_apply();

-- ---------------------------------------------------------------------
-- 2c. customer_bottle_movement -> customer_bottle_balance
-- ---------------------------------------------------------------------
CREATE FUNCTION core.tg_bottle_movement_apply() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_bal core.customer_bottle_balance;
BEGIN
    INSERT INTO core.customer_bottle_balance AS b
           (customer_id, container_product_id, qty_held, deposit_held, owned_qty)
    VALUES (NEW.customer_id, NEW.container_product_id,
            NEW.qty_change, NEW.deposit_change, NEW.owned_change)
    ON CONFLICT (customer_id, container_product_id)
    DO UPDATE SET qty_held     = b.qty_held     + EXCLUDED.qty_held,
                  deposit_held = b.deposit_held + EXCLUDED.deposit_held,
                  owned_qty    = b.owned_qty    + EXCLUDED.owned_qty,
                  updated_at   = now()
    RETURNING * INTO v_bal;

    IF v_bal.qty_held < 0 THEN
        RAISE EXCEPTION 'Customer is returning % more bottle(s) than they hold', -v_bal.qty_held
              USING ERRCODE = 'WP409';
    END IF;
    IF v_bal.deposit_held < 0 THEN
        RAISE EXCEPTION 'Deposit refund exceeds deposit held' USING ERRCODE = 'WP409';
    END IF;
    IF v_bal.owned_qty < 0 THEN
        RAISE EXCEPTION 'Owned bottle count would go negative' USING ERRCODE = 'WP409';
    END IF;
    RETURN NULL;
END$$;

CREATE TRIGGER trg_bottle_movement_apply AFTER INSERT ON core.customer_bottle_movement
    FOR EACH ROW EXECUTE FUNCTION core.tg_bottle_movement_apply();

-- ---------------------------------------------------------------------
-- 3. Ledgers are append-only. Corrections are new reversing rows.
-- ---------------------------------------------------------------------
CREATE FUNCTION core.tg_block_ledger_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '% is append-only; post a reversing entry instead', TG_TABLE_NAME
          USING ERRCODE = 'WP422';
END$$;

CREATE TRIGGER trg_stock_movement_immutable BEFORE UPDATE OR DELETE ON core.stock_movement
    FOR EACH ROW EXECUTE FUNCTION core.tg_block_ledger_change();
CREATE TRIGGER trg_customer_ledger_immutable BEFORE UPDATE OR DELETE ON core.customer_ledger
    FOR EACH ROW EXECUTE FUNCTION core.tg_block_ledger_change();
CREATE TRIGGER trg_bottle_movement_immutable BEFORE UPDATE OR DELETE ON core.customer_bottle_movement
    FOR EACH ROW EXECUTE FUNCTION core.tg_block_ledger_change();

-- Sales can only change status to VOID (never edited, never deleted)
CREATE FUNCTION core.tg_sale_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Sales cannot be deleted; void them' USING ERRCODE = 'WP422';
    END IF;
    IF OLD.status = 'VOID' THEN
        RAISE EXCEPTION 'Sale % is already void', OLD.invoice_no USING ERRCODE = 'WP409';
    END IF;
    IF (NEW.grand_total, NEW.paid_amount, NEW.customer_id, NEW.branch_id)
       IS DISTINCT FROM (OLD.grand_total, OLD.paid_amount, OLD.customer_id, OLD.branch_id) THEN
        RAISE EXCEPTION 'Completed sales cannot be edited' USING ERRCODE = 'WP422';
    END IF;
    RETURN NEW;
END$$;

CREATE TRIGGER trg_sale_guard BEFORE UPDATE OR DELETE ON core.sale
    FOR EACH ROW EXECUTE FUNCTION core.tg_sale_guard();

-- ---------------------------------------------------------------------
-- 4. Audit. The api functions put the acting user in "app.user_id".
-- ---------------------------------------------------------------------
CREATE FUNCTION audit.tg_log_change() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_old JSONB := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
    v_new JSONB := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
BEGIN
    -- never store password hashes in the audit log
    v_old := v_old - 'password_hash';
    v_new := v_new - 'password_hash';

    INSERT INTO audit.change_log (table_name, operation, row_pk, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, TG_OP,
            COALESCE(v_new, v_old) ->> TG_ARGV[0],
            v_old, v_new,
            NULLIF(current_setting('app.user_id', true), '')::INT);
    RETURN NULL;
END$$;

CREATE TRIGGER trg_audit_branch     AFTER INSERT OR UPDATE OR DELETE ON core.branch
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('branch_id');
CREATE TRIGGER trg_audit_app_user   AFTER INSERT OR UPDATE OR DELETE ON core.app_user
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('user_id');
CREATE TRIGGER trg_audit_product    AFTER INSERT OR UPDATE OR DELETE ON core.product
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('product_id');
CREATE TRIGGER trg_audit_price_item AFTER INSERT OR UPDATE OR DELETE ON core.price_list_item
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('product_id');
CREATE TRIGGER trg_audit_customer   AFTER UPDATE OR DELETE ON core.customer
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('customer_id');
CREATE TRIGGER trg_audit_sale       AFTER UPDATE ON core.sale
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('sale_id');
CREATE TRIGGER trg_audit_payment    AFTER UPDATE ON core.payment
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('payment_id');
