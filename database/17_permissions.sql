-- @check: SELECT to_regclass('core.permission') IS NOT NULL
-- =====================================================================
-- 17_permissions.sql   (migration - applied by update.bat)
--   Permission-based access.
--   * core.permission         : every action in the system, grouped by screen
--   * core.access_profile     : named sets of permissions (Manager, Cashier, Rider ...)
--                               that the super admin edits freely
--   * each user has one profile plus individual extra / removed permissions
--   * the super admin (role OWNER) always has everything and is the only one
--     who can change profiles and anyone's access
--   Every api function now checks a permission instead of a role.
-- =====================================================================
\set ON_ERROR_STOP on
SET ROLE water_owner;
BEGIN;

-- ---------------------------------------------------------------------
-- Catalogue
-- ---------------------------------------------------------------------
CREATE TABLE core.permission (
    code        TEXT PRIMARY KEY,
    module      TEXT NOT NULL,          -- the screen it belongs to
    label       TEXT NOT NULL,
    description TEXT,
    sort_order  INT NOT NULL
);

INSERT INTO core.permission (sort_order, module, code, label, description) VALUES
 (10, 'Dashboard', 'dashboard.view',        'See the dashboard',                 'Sales, deliveries, bottles and stock charts'),
 (11, 'Dashboard', 'dashboard.money',       'See money figures on the dashboard', 'Expenses, profit, money owed, top customers'),
 (12, 'Dashboard', 'dashboard.branches',    'Compare branches',                  NULL),
 (20, 'Counter',   'sales.create',          'Make sales at the counter',         'Includes the product list and customer search'),
 (21, 'Counter',   'sales.discount',        'Give discounts',                    NULL),
 (22, 'Counter',   'sales.price_override',  'Change a price during a sale',      NULL),
 (23, 'Counter',   'payments.receive',      'Receive account payments',          'Customer pays against what they owe'),
 (24, 'Counter',   'bottles.return',        'Take back bottles / refund deposit', NULL),
 (30, 'Sales',     'sales.view',            'See sales and reprint receipts',    NULL),
 (31, 'Sales',     'sales.void',            'Void sales made today',             NULL),
 (32, 'Sales',     'sales.void_old',        'Void sales from earlier days',      NULL),
 (40, 'Customers', 'customers.view',        'See customers',                     NULL),
 (41, 'Customers', 'customers.create',      'Add customers',                     NULL),
 (42, 'Customers', 'customers.edit',        'Edit and deactivate customers',     NULL),
 (43, 'Customers', 'customers.credit',      'Set credit limits and price lists', NULL),
 (44, 'Customers', 'customers.statement',   'See and print statements',          NULL),
 (45, 'Customers', 'customers.opening',     'Enter opening balances',            'When moving from a paper register'),
 (50, 'Deliveries','deliveries.view',       'See delivery orders',               NULL),
 (51, 'Deliveries','deliveries.manage',     'Create, assign and cancel deliveries', NULL),
 (52, 'Deliveries','deliveries.recurring',  'Set up regular deliveries',         NULL),
 (53, 'Deliveries','riders.vehicle',        'Load and unload rider vehicles',    NULL),
 (54, 'Deliveries','riders.settle',         'Settle rider cash',                 NULL),
 (60, 'Expenses',  'expenses.view',         'See expenses',                      NULL),
 (61, 'Expenses',  'expenses.create',       'Record expenses',                   NULL),
 (62, 'Expenses',  'expenses.backdate',     'Record expenses for earlier days',  NULL),
 (63, 'Expenses',  'expenses.void',         'Cancel expenses',                   NULL),
 (64, 'Expenses',  'expenses.categories',   'Add expense types',                 NULL),
 (70, 'Stock',     'stock.view',            'See stock',                         NULL),
 (71, 'Stock',     'stock.refill',          'Record refills',                    NULL),
 (72, 'Stock',     'stock.receive',         'Receive stock from suppliers',      NULL),
 (73, 'Stock',     'stock.adjust',          'Correct stock and mark damaged',    NULL),
 (74, 'Stock',     'stock.transfer_send',   'Send stock to other branches',      NULL),
 (75, 'Stock',     'stock.transfer_receive','Receive stock from other branches', NULL),
 (80, 'Reports',   'reports.view',          'See reports',                       'Daily sales, collections, bottles out'),
 (81, 'Reports',   'reports.money',         'See money reports',                 'Profit, customers who owe'),
 (82, 'Reports',   'day.close',             'Close the day (count the drawer)',  NULL),
 (83, 'Reports',   'day.reclose',           'Close a day again',                 NULL),
 (90, 'Settings',  'products.manage',       'Manage water products',             NULL),
 (91, 'Settings',  'prices.manage',         'Manage price lists',                NULL),
 (92, 'Settings',  'users.manage',          'Add and edit users',                'Not their permissions: only the super admin grants access'),
 (93, 'Settings',  'branches.manage',       'Manage branches',                   NULL);

-- ---------------------------------------------------------------------
-- Profiles and per-user changes
-- ---------------------------------------------------------------------
CREATE TABLE core.access_profile (
    profile_id  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        TEXT NOT NULL,
    description TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uq_access_profile_name ON core.access_profile (lower(name));

CREATE TABLE core.access_profile_permission (
    profile_id INT  NOT NULL REFERENCES core.access_profile ON DELETE CASCADE,
    code       TEXT NOT NULL REFERENCES core.permission,
    PRIMARY KEY (profile_id, code)
);

-- granted = TRUE: extra permission for this user; FALSE: removed from their profile
CREATE TABLE core.user_permission (
    user_id INT  NOT NULL REFERENCES core.app_user ON DELETE CASCADE,
    code    TEXT NOT NULL REFERENCES core.permission,
    granted BOOLEAN NOT NULL,
    PRIMARY KEY (user_id, code)
);

ALTER TABLE core.app_user ADD COLUMN profile_id INT REFERENCES core.access_profile;

CREATE TRIGGER trg_access_profile_updated_at BEFORE UPDATE ON core.access_profile
    FOR EACH ROW EXECUTE FUNCTION core.tg_set_updated_at();
CREATE TRIGGER trg_audit_access_profile AFTER INSERT OR UPDATE OR DELETE ON core.access_profile
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('profile_id');
CREATE TRIGGER trg_audit_user_permission AFTER INSERT OR UPDATE OR DELETE ON core.user_permission
    FOR EACH ROW EXECUTE FUNCTION audit.tg_log_change('user_id');

-- Starting profiles that match how the system behaved until now
INSERT INTO core.access_profile (name, description) VALUES
 ('Manager', 'Runs a branch: everything except products, prices, branches and access'),
 ('Cashier', 'Counter, customers, deliveries, expenses and closing the day'),
 ('Rider',   'Delivers orders and collects payments on the phone screen');

INSERT INTO core.access_profile_permission (profile_id, code)
SELECT (SELECT profile_id FROM core.access_profile WHERE name = 'Manager'), code
  FROM core.permission WHERE code NOT IN ('products.manage', 'prices.manage', 'branches.manage');

INSERT INTO core.access_profile_permission (profile_id, code)
SELECT (SELECT profile_id FROM core.access_profile WHERE name = 'Cashier'), code
  FROM core.permission WHERE code IN (
    'dashboard.view', 'sales.create', 'sales.discount', 'payments.receive', 'bottles.return', 'sales.view',
    'customers.view', 'customers.create', 'customers.edit', 'customers.statement',
    'deliveries.view', 'deliveries.manage', 'deliveries.recurring', 'riders.vehicle', 'riders.settle',
    'expenses.view', 'expenses.create', 'stock.view', 'stock.refill', 'stock.transfer_receive',
    'reports.view', 'day.close');

INSERT INTO core.access_profile_permission (profile_id, code)
SELECT (SELECT profile_id FROM core.access_profile WHERE name = 'Rider'), code
  FROM core.permission WHERE code IN ('sales.create', 'payments.receive');

UPDATE core.app_user u SET profile_id = p.profile_id
  FROM core.access_profile p
 WHERE u.profile_id IS NULL AND u.role <> 'OWNER'
   AND p.name = CASE u.role WHEN 'MANAGER' THEN 'Manager' WHEN 'CASHIER' THEN 'Cashier' WHEN 'RIDER' THEN 'Rider' END;

-- New users get the profile named after their type until the super admin changes it
CREATE FUNCTION core.tg_user_default_profile() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.profile_id IS NULL AND NEW.role <> 'OWNER' THEN
        SELECT profile_id INTO NEW.profile_id FROM core.access_profile
         WHERE lower(name) = CASE NEW.role WHEN 'MANAGER' THEN 'manager' WHEN 'CASHIER' THEN 'cashier' ELSE 'rider' END;
    END IF;
    RETURN NEW;
END$$;
CREATE TRIGGER trg_user_default_profile BEFORE INSERT ON core.app_user
    FOR EACH ROW EXECUTE FUNCTION core.tg_user_default_profile();

-- ---------------------------------------------------------------------
-- Checks
-- ---------------------------------------------------------------------
CREATE FUNCTION core.user_permissions(p_user_id INT) RETURNS TEXT[]
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT CASE
             WHEN u.role = 'OWNER' THEN (SELECT array_agg(code ORDER BY sort_order) FROM core.permission)
             ELSE COALESCE((
                 SELECT array_agg(code ORDER BY sort_order) FROM core.permission p
                  WHERE (EXISTS (SELECT 1 FROM core.access_profile_permission ap
                                  WHERE ap.profile_id = u.profile_id AND ap.code = p.code)
                         OR EXISTS (SELECT 1 FROM core.user_permission up
                                     WHERE up.user_id = u.user_id AND up.code = p.code AND up.granted))
                    AND NOT EXISTS (SELECT 1 FROM core.user_permission up
                                     WHERE up.user_id = u.user_id AND up.code = p.code AND NOT up.granted)), '{}')
           END
      FROM core.app_user u WHERE u.user_id = p_user_id AND u.is_active;
$$;

CREATE FUNCTION core.has_perm(p_user_id INT, p_code TEXT) RETURNS BOOLEAN
LANGUAGE sql STABLE SET search_path = core, pg_temp AS $$
    SELECT COALESCE(p_code = ANY (core.user_permissions(p_user_id)), FALSE);
$$;

-- Active user + branch access (core.authorize) + at least one of the permissions
CREATE FUNCTION core.authorize_perm(p_user_id INT, p_branch_id INT, p_any TEXT[])
RETURNS core.app_user
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
DECLARE
    v_user core.app_user;
    v_label TEXT;
BEGIN
    v_user := core.authorize(p_user_id, p_branch_id);
    IF v_user.role = 'OWNER' OR core.user_permissions(p_user_id) && p_any THEN
        RETURN v_user;
    END IF;
    SELECT label INTO v_label FROM core.permission WHERE code = p_any[1];
    RAISE EXCEPTION 'You do not have permission: %', lower(COALESCE(v_label, p_any[1])) USING ERRCODE = 'WP403';
END$$;

-- Managing another user: needs users.manage, never a super admin, only people in your own branches
CREATE OR REPLACE FUNCTION core.assert_can_manage(p_actor core.app_user, p_target core.app_user)
RETURNS VOID
LANGUAGE plpgsql STABLE SET search_path = core, pg_temp AS $$
BEGIN
    IF p_actor.role = 'OWNER' THEN RETURN; END IF;
    IF NOT core.has_perm(p_actor.user_id, 'users.manage') THEN
        RAISE EXCEPTION 'You do not have permission to manage users' USING ERRCODE = 'WP403';
    END IF;
    IF p_target.role = 'OWNER' THEN
        RAISE EXCEPTION 'Only a super admin can change a super admin' USING ERRCODE = 'WP403';
    END IF;
    IF EXISTS (SELECT 1 FROM core.user_branch t WHERE t.user_id = p_target.user_id
                  AND NOT EXISTS (SELECT 1 FROM core.user_branch a
                                   WHERE a.user_id = p_actor.user_id AND a.branch_id = t.branch_id)) THEN
        RAISE EXCEPTION 'This user also works in a branch you do not manage' USING ERRCODE = 'WP403';
    END IF;
END$$;

-- ---------------------------------------------------------------------
-- Sign-in and "who am I" now include permissions
-- ---------------------------------------------------------------------
CREATE FUNCTION api.my_access(p_user_id INT) RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_user core.app_user;
BEGIN
    v_user := core.authorize(p_user_id, NULL);
    RETURN jsonb_build_object(
        'user_id', v_user.user_id, 'full_name', v_user.full_name, 'role', v_user.role,
        'is_superadmin', v_user.role = 'OWNER',
        'profile_name', CASE WHEN v_user.role = 'OWNER' THEN 'Super admin'
                             ELSE (SELECT name FROM core.access_profile WHERE profile_id = v_user.profile_id) END,
        'permissions', to_jsonb(core.user_permissions(p_user_id)),
        'branches', (SELECT COALESCE(jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'code', b.code, 'name', b.name)
                              ORDER BY b.name), '[]')
                       FROM core.branch b
                      WHERE b.is_active
                        AND (v_user.role = 'OWNER' OR b.branch_id IN
                             (SELECT branch_id FROM core.user_branch WHERE user_id = v_user.user_id))));
END$$;

CREATE OR REPLACE FUNCTION api.login(p_username TEXT, p_password TEXT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_user core.app_user;
BEGIN
    SELECT * INTO v_user FROM core.app_user WHERE username = lower(trim(p_username));
    IF NOT FOUND OR NOT v_user.is_active
       OR v_user.password_hash <> crypt(p_password, v_user.password_hash) THEN
        RAISE EXCEPTION 'Invalid username or password' USING ERRCODE = 'WP401';
    END IF;
    RETURN api.my_access(v_user.user_id)
        || jsonb_build_object('username', v_user.username, 'default_branch_id', v_user.default_branch_id);
END$$;

-- ---------------------------------------------------------------------
-- Managing access (super admin only)
-- ---------------------------------------------------------------------
CREATE FUNCTION core.assert_superadmin(p_user_id INT) RETURNS VOID
LANGUAGE plpgsql SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize(p_user_id, NULL, ARRAY['OWNER']::core.user_role[]);
EXCEPTION WHEN SQLSTATE 'WP403' THEN
    RAISE EXCEPTION 'Only the super admin can change access' USING ERRCODE = 'WP403';
END$$;

CREATE VIEW api.v_permissions AS
SELECT code, module, label, description, sort_order FROM core.permission;

CREATE VIEW api.v_access_profiles AS
SELECT p.profile_id, p.name, p.description,
       COALESCE((SELECT array_agg(ap.code ORDER BY pm.sort_order) FROM core.access_profile_permission ap
                   JOIN core.permission pm USING (code) WHERE ap.profile_id = p.profile_id), '{}') AS permissions,
       (SELECT count(*) FROM core.app_user u WHERE u.profile_id = p.profile_id AND u.is_active AND u.role <> 'OWNER') AS users,
       p.updated_at
  FROM core.access_profile p;

CREATE VIEW api.v_user_access AS
SELECT u.user_id, u.username, u.full_name, u.role, u.is_active,
       u.role = 'OWNER' AS is_superadmin,
       u.profile_id, p.name AS profile_name,
       COALESCE((SELECT array_agg(code) FROM core.user_permission up WHERE up.user_id = u.user_id AND up.granted), '{}') AS extra,
       COALESCE((SELECT array_agg(code) FROM core.user_permission up WHERE up.user_id = u.user_id AND NOT up.granted), '{}') AS removed,
       CASE WHEN u.role = 'OWNER' THEN (SELECT array_agg(code ORDER BY sort_order) FROM core.permission)
            ELSE COALESCE((
                SELECT array_agg(pm.code ORDER BY pm.sort_order) FROM core.permission pm
                 WHERE (EXISTS (SELECT 1 FROM core.access_profile_permission ap
                                 WHERE ap.profile_id = u.profile_id AND ap.code = pm.code)
                        OR EXISTS (SELECT 1 FROM core.user_permission up
                                    WHERE up.user_id = u.user_id AND up.code = pm.code AND up.granted))
                   AND NOT EXISTS (SELECT 1 FROM core.user_permission up
                                    WHERE up.user_id = u.user_id AND up.code = pm.code AND NOT up.granted)), '{}')
       END AS effective   -- same rule as core.user_permissions (views cannot call core functions)
  FROM core.app_user u
  LEFT JOIN core.access_profile p ON p.profile_id = u.profile_id;

CREATE FUNCTION api.save_access_profile(p_user_id INT, p_profile_id INT, p_name TEXT, p_description TEXT, p_permissions TEXT[])
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_id  INT := p_profile_id;
    v_bad TEXT;
BEGIN
    PERFORM core.assert_superadmin(p_user_id);
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Give the profile a name' USING ERRCODE = 'WP422'; END IF;
    SELECT string_agg(c, ', ') INTO v_bad FROM unnest(COALESCE(p_permissions, '{}')) c
     WHERE NOT EXISTS (SELECT 1 FROM core.permission WHERE code = c);
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'Unknown permission: %', v_bad USING ERRCODE = 'WP422'; END IF;

    IF v_id IS NULL THEN
        INSERT INTO core.access_profile (name, description) VALUES (trim(p_name), p_description) RETURNING profile_id INTO v_id;
    ELSE
        UPDATE core.access_profile SET name = trim(p_name), description = p_description WHERE profile_id = v_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'WP404'; END IF;
        DELETE FROM core.access_profile_permission WHERE profile_id = v_id;
    END IF;
    INSERT INTO core.access_profile_permission (profile_id, code)
    SELECT DISTINCT v_id, c FROM unnest(COALESCE(p_permissions, '{}')) c;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A profile called "%" already exists', trim(p_name) USING ERRCODE = 'WP409';
END$$;

CREATE FUNCTION api.delete_access_profile(p_user_id INT, p_profile_id INT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.assert_superadmin(p_user_id);
    IF EXISTS (SELECT 1 FROM core.app_user WHERE profile_id = p_profile_id) THEN
        RAISE EXCEPTION 'Move the users of this profile to another profile first' USING ERRCODE = 'WP409';
    END IF;
    DELETE FROM core.access_profile WHERE profile_id = p_profile_id;
END$$;

-- Profile + individual changes for one user. p_extra / p_removed: permission codes.
CREATE FUNCTION api.set_user_access(p_user_id INT, p_target_id INT, p_profile_id INT, p_extra TEXT[], p_removed TEXT[])
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_target core.app_user;
BEGIN
    PERFORM core.assert_superadmin(p_user_id);
    SELECT * INTO v_target FROM core.app_user WHERE user_id = p_target_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'WP404'; END IF;
    IF v_target.role = 'OWNER' THEN
        RAISE EXCEPTION 'A super admin always has full access' USING ERRCODE = 'WP422';
    END IF;
    IF p_profile_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM core.access_profile WHERE profile_id = p_profile_id) THEN
        RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'WP404';
    END IF;
    IF COALESCE(p_extra, '{}') && COALESCE(p_removed, '{}') THEN
        RAISE EXCEPTION 'A permission cannot be both added and removed' USING ERRCODE = 'WP422';
    END IF;

    UPDATE core.app_user SET profile_id = p_profile_id WHERE user_id = p_target_id;
    DELETE FROM core.user_permission WHERE user_id = p_target_id;
    INSERT INTO core.user_permission (user_id, code, granted)
    SELECT p_target_id, c, TRUE FROM unnest(COALESCE(p_extra, '{}')) c
    UNION
    SELECT p_target_id, c, FALSE FROM unnest(COALESCE(p_removed, '{}')) c;

    RETURN (SELECT to_jsonb(v) FROM api.v_user_access v WHERE v.user_id = p_target_id);
END$$;

-- users list shows each person's access profile (column added at the end)
CREATE OR REPLACE VIEW api.v_users AS
SELECT u.user_id, u.username, u.full_name, u.phone, u.role, u.is_active, u.default_branch_id,
       COALESCE(array_agg(ub.branch_id ORDER BY ub.branch_id) FILTER (WHERE ub.branch_id IS NOT NULL), '{}') AS branch_ids,
       COALESCE(string_agg(b.name, ', ' ORDER BY b.name), '') AS branch_names,
       EXISTS (SELECT 1 FROM core.stock_location l WHERE l.rider_user_id = u.user_id AND l.is_active) AS has_vehicle,
       u.created_at, u.updated_at,
       CASE WHEN u.role = 'OWNER' THEN 'Super admin'
            ELSE (SELECT name FROM core.access_profile p WHERE p.profile_id = u.profile_id) END AS profile_name
  FROM core.app_user u
  LEFT JOIN core.user_branch ub ON ub.user_id = u.user_id
  LEFT JOIN core.branch b ON b.branch_id = ub.branch_id
 GROUP BY u.user_id;

-- ---------------------------------------------------------------------
-- Every api function: role checks replaced by permission checks
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION api.add_expense(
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
    v_user := core.authorize_perm(p_user_id, p_branch_id, ARRAY['expenses.create']);
    IF COALESCE(p_amount, 0) <= 0 THEN RAISE EXCEPTION 'Amount must be more than zero' USING ERRCODE = 'WP422'; END IF;
    IF v_date > current_date THEN RAISE EXCEPTION 'Date cannot be in the future' USING ERRCODE = 'WP422'; END IF;
    IF v_date <> current_date AND NOT core.has_perm(p_user_id, 'expenses.backdate') THEN
        RAISE EXCEPTION 'You do not have permission to record an expense for another day' USING ERRCODE = 'WP403';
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

CREATE OR REPLACE FUNCTION api.adjust_stock(
    p_user_id INT, p_branch_id INT, p_product_id INT, p_state core.stock_state,
    p_qty INT, p_reason TEXT, p_type core.movement_type DEFAULT 'ADJUSTMENT'
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT := core.store_location(p_branch_id);
    v_no  TEXT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['stock.adjust']);
    IF p_type NOT IN ('ADJUSTMENT','OPENING','DAMAGE') THEN
        RAISE EXCEPTION 'Type must be ADJUSTMENT, OPENING or DAMAGE' USING ERRCODE = 'WP422';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' OR COALESCE(p_qty, 0) = 0 THEN
        RAISE EXCEPTION 'Reason and non-zero quantity are required' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'ADJ');
    IF p_type = 'DAMAGE' THEN
        IF p_qty < 0 OR p_state = 'DAMAGED' THEN
            RAISE EXCEPTION 'DAMAGE needs a positive qty from a non-damaged state' USING ERRCODE = 'WP422';
        END IF;
        PERFORM core.move_stock(p_branch_id, v_loc, p_product_id, p_state, -p_qty,
                                'DAMAGE', 'ADJ', NULL, v_no, p_user_id, p_reason);
        PERFORM core.move_stock(p_branch_id, v_loc, p_product_id, 'DAMAGED', p_qty,
                                'DAMAGE', 'ADJ', NULL, v_no, p_user_id, p_reason);
    ELSE
        PERFORM core.move_stock(p_branch_id, v_loc, p_product_id, p_state, p_qty,
                                p_type, 'ADJ', NULL, v_no, p_user_id, p_reason);
    END IF;
    RETURN jsonb_build_object('adjustment_no', v_no);
END$$;

CREATE OR REPLACE FUNCTION api.assign_deliveries(p_user_id INT, p_branch_id INT, p_order_ids BIGINT[], p_rider_user_id INT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_n   INT;
    v_bad TEXT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.manage']);
    IF p_rider_user_id IS NOT NULL THEN
        PERFORM core.rider_location(p_rider_user_id, p_branch_id);
    END IF;

    SELECT string_agg(order_no || ' (' || status || ')', ', ') INTO v_bad
      FROM core.delivery_order
     WHERE order_id = ANY (p_order_ids) AND (branch_id <> p_branch_id OR status NOT IN ('PENDING','ASSIGNED'));
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'These orders cannot be assigned: %', v_bad USING ERRCODE = 'WP409';
    END IF;

    UPDATE core.delivery_order
       SET rider_user_id = p_rider_user_id,
           status = CASE WHEN p_rider_user_id IS NULL THEN 'PENDING' ELSE 'ASSIGNED' END::core.delivery_status,
           assigned_at = CASE WHEN p_rider_user_id IS NULL THEN NULL ELSE now() END
     WHERE order_id = ANY (p_order_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN jsonb_build_object('updated', v_n);
END$$;

CREATE OR REPLACE FUNCTION api.branch_comparison(p_user_id INT, p_days INT DEFAULT 30)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user core.app_user;
    v_from DATE := current_date - (LEAST(GREATEST(COALESCE(p_days, 30), 1), 366) - 1);
BEGIN
    v_user := core.authorize_perm(p_user_id, NULL, ARRAY['dashboard.branches']);
    RETURN COALESCE((SELECT jsonb_agg(t ORDER BY t.sales DESC) FROM (
        SELECT b.branch_id, b.name,
               COALESCE((SELECT sum(subtotal - discount_total) FROM core.sale s
                          WHERE s.branch_id = b.branch_id AND s.status = 'COMPLETED' AND s.business_date >= v_from), 0) AS sales,
               COALESCE((SELECT sum(amount) FROM core.expense e
                          WHERE e.branch_id = b.branch_id AND e.status = 'COMPLETED' AND e.business_date >= v_from), 0) AS expenses,
               (SELECT count(*) FROM core.sale s
                 WHERE s.branch_id = b.branch_id AND s.status = 'COMPLETED' AND s.business_date >= v_from) AS invoices,
               COALESCE((SELECT sum(bb.qty_held) FROM core.customer_bottle_balance bb
                          JOIN core.customer c USING (customer_id) WHERE c.branch_id = b.branch_id), 0) AS bottles_out
          FROM core.branch b
         WHERE b.is_active
           AND (v_user.role = 'OWNER' OR EXISTS (SELECT 1 FROM core.user_branch ub
                                                  WHERE ub.user_id = p_user_id AND ub.branch_id = b.branch_id))
    ) t), '[]');
END$$;

CREATE OR REPLACE FUNCTION api.cancel_delivery(p_user_id INT, p_order_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    v := core.lock_order(p_order_id);
    PERFORM core.authorize_perm(p_user_id, v.branch_id, ARRAY['deliveries.manage']);
    IF v.status IN ('DELIVERED','CANCELLED') THEN
        RAISE EXCEPTION 'Order % is already %', v.order_no, lower(v.status::TEXT) USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order SET status = 'CANCELLED', failure_reason = p_reason WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_id', p_order_id, 'status', 'CANCELLED');
END$$;

CREATE OR REPLACE FUNCTION api.cancel_transfer(p_user_id INT, p_transfer_id BIGINT, p_reason TEXT)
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
    PERFORM core.authorize_perm(p_user_id, v_from_br, ARRAY['stock.transfer_send']);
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

CREATE OR REPLACE FUNCTION api.close_day(p_user_id INT, p_branch_id INT, p_date DATE, p_cash_counted NUMERIC,
                              p_notes TEXT DEFAULT NULL, p_cash_left NUMERIC DEFAULT 0)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user    core.app_user;
    v_summary JSONB;
    v_exp     NUMERIC(12,2);
BEGIN
    v_user := core.authorize_perm(p_user_id, p_branch_id, ARRAY['day.close']);
    IF p_date > current_date THEN RAISE EXCEPTION 'Cannot close a future day' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_cash_counted, -1) < 0 THEN RAISE EXCEPTION 'Enter the cash counted' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_cash_left, 0) < 0 OR COALESCE(p_cash_left, 0) > p_cash_counted THEN
        RAISE EXCEPTION 'Cash left in the drawer must be between 0 and the cash counted' USING ERRCODE = 'WP422';
    END IF;
    IF NOT core.has_perm(p_user_id, 'day.reclose') AND EXISTS (SELECT 1 FROM core.day_closing
                                            WHERE branch_id = p_branch_id AND business_date = p_date) THEN
        RAISE EXCEPTION 'This day is already closed. Someone with permission to re-close can close it again.' USING ERRCODE = 'WP403';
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

CREATE OR REPLACE FUNCTION api.create_branch(
    p_user_id INT, p_code TEXT, p_name TEXT,
    p_address TEXT DEFAULT NULL, p_phone TEXT DEFAULT NULL,
    p_default_price_list_id INT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['branches.manage']);
    INSERT INTO core.branch (code, name, address, phone, default_price_list_id)
    VALUES (upper(trim(p_code)), trim(p_name), p_address, p_phone, p_default_price_list_id)
    RETURNING branch_id INTO v_id;
    RETURN v_id;
END$$;

CREATE OR REPLACE FUNCTION api.create_customer(
    p_user_id INT, p_branch_id INT, p_full_name TEXT, p_phone TEXT,
    p_customer_type core.customer_type DEFAULT 'HOME',
    p_address_line TEXT DEFAULT NULL, p_area TEXT DEFAULT NULL, p_landmark TEXT DEFAULT NULL,
    p_credit_limit NUMERIC DEFAULT 0, p_price_list_id INT DEFAULT NULL,
    p_route_id INT DEFAULT NULL, p_alt_phone TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_id    BIGINT;
    v_code  TEXT;
    v_phone TEXT := regexp_replace(p_phone, '[^0-9+]', '', 'g');
BEGIN
    v_user := core.authorize_perm(p_user_id, p_branch_id, ARRAY['customers.create']);

    IF (p_credit_limit > 0 OR p_price_list_id IS NOT NULL) AND NOT core.has_perm(p_user_id, 'customers.credit') THEN
        RAISE EXCEPTION 'You do not have permission to set a credit limit or price list' USING ERRCODE = 'WP403';
    END IF;
    IF EXISTS (SELECT 1 FROM core.customer WHERE phone = v_phone AND is_active) THEN
        RAISE EXCEPTION 'A customer with phone % already exists', v_phone USING ERRCODE = 'WP409';
    END IF;

    v_code := core.next_doc_no(p_branch_id, 'C');
    INSERT INTO core.customer (code, branch_id, full_name, phone, alt_phone, customer_type,
                               price_list_id, credit_limit, route_id, notes, created_by)
    VALUES (v_code, p_branch_id, trim(p_full_name), v_phone,
            NULLIF(regexp_replace(COALESCE(p_alt_phone, ''), '[^0-9+]', '', 'g'), ''),
            p_customer_type, p_price_list_id, COALESCE(p_credit_limit, 0), p_route_id, p_notes, p_user_id)
    RETURNING customer_id INTO v_id;

    IF p_address_line IS NOT NULL THEN
        INSERT INTO core.customer_address (customer_id, address_line, area, landmark, is_default)
        VALUES (v_id, p_address_line, p_area, p_landmark, TRUE);
    END IF;

    RETURN jsonb_build_object('customer_id', v_id, 'code', v_code);
END$$;

CREATE OR REPLACE FUNCTION api.create_delivery_order(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_lines JSONB,
    p_requested_date DATE DEFAULT current_date, p_time_slot TEXT DEFAULT NULL,
    p_address_id BIGINT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_id   BIGINT;
    v_no   TEXT;
    v_addr BIGINT := p_address_id;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.manage']);
    IF NOT EXISTS (SELECT 1 FROM core.customer WHERE customer_id = p_customer_id AND is_active) THEN
        RAISE EXCEPTION 'Customer not found or inactive' USING ERRCODE = 'WP404';
    END IF;
    IF p_requested_date < current_date THEN
        RAISE EXCEPTION 'Delivery date cannot be in the past' USING ERRCODE = 'WP422';
    END IF;
    IF v_addr IS NULL THEN
        SELECT address_id INTO v_addr FROM core.customer_address
         WHERE customer_id = p_customer_id AND is_default;
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'ORD');
    INSERT INTO core.delivery_order (order_no, branch_id, customer_id, address_id, requested_date,
                                     time_slot, notes, created_by)
    VALUES (v_no, p_branch_id, p_customer_id, v_addr, p_requested_date, p_time_slot, p_notes, p_user_id)
    RETURNING order_id INTO v_id;
    PERFORM core.write_delivery_lines(v_id, p_lines);

    RETURN jsonb_build_object('order_id', v_id, 'order_no', v_no);
END$$;

CREATE OR REPLACE FUNCTION api.create_price_list(p_user_id INT, p_name TEXT)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['prices.manage']);
    INSERT INTO core.price_list (name) VALUES (trim(p_name)) RETURNING price_list_id INTO v_id;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A price list called "%" already exists', p_name USING ERRCODE = 'WP409';
END$$;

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
        IF v_new_bal > v_cust.credit_limit AND v_new_bal > v_balance THEN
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

CREATE OR REPLACE FUNCTION api.create_user(
    p_user_id INT, p_username TEXT, p_password TEXT, p_full_name TEXT,
    p_role core.user_role, p_branch_ids INT[], p_phone TEXT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_actor core.app_user;
    v_id    INT;
    v_b     INT;
BEGIN
    v_actor := core.authorize_perm(p_user_id, NULL, ARRAY['users.manage']);

    IF v_actor.role <> 'OWNER' AND p_role = 'OWNER' THEN
        RAISE EXCEPTION 'Only a super admin can create another super admin' USING ERRCODE = 'WP403';
    END IF;
    IF length(p_password) < 8 THEN
        RAISE EXCEPTION 'Password must be at least 8 characters' USING ERRCODE = 'WP422';
    END IF;
    IF p_role <> 'OWNER' AND COALESCE(cardinality(p_branch_ids), 0) = 0 THEN
        RAISE EXCEPTION 'At least one branch is required' USING ERRCODE = 'WP422';
    END IF;

    FOREACH v_b IN ARRAY COALESCE(p_branch_ids, '{}') LOOP
        PERFORM core.authorize(p_user_id, v_b);   -- manager may only assign own branches
    END LOOP;

    INSERT INTO core.app_user (username, full_name, phone, password_hash, role, default_branch_id)
    VALUES (lower(trim(p_username)), p_full_name, p_phone,
            crypt(p_password, gen_salt('bf', 10)), p_role, p_branch_ids[1])
    RETURNING user_id INTO v_id;

    INSERT INTO core.user_branch (user_id, branch_id)
    SELECT v_id, unnest(COALESCE(p_branch_ids, '{}'));

    -- riders get a vehicle stock location in their first branch
    IF p_role = 'RIDER' THEN
        INSERT INTO core.stock_location (branch_id, name, location_type, rider_user_id)
        VALUES (p_branch_ids[1], 'Vehicle - ' || p_full_name, 'VEHICLE', v_id);
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Username "%" is already taken', p_username USING ERRCODE = 'WP409';
END$$;

CREATE OR REPLACE FUNCTION api.customer_statement(p_user_id INT, p_customer_id BIGINT, p_from DATE, p_to DATE)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_open      NUMERIC(12,2);
    v_open_btl  INT;
    v_entries   JSONB;
    v_bottles   JSONB;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['customers.statement']);
    IF NOT EXISTS (SELECT 1 FROM core.customer WHERE customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404';
    END IF;
    IF p_to < p_from THEN
        RAISE EXCEPTION '"To" date is before "from" date' USING ERRCODE = 'WP422';
    END IF;

    SELECT COALESCE(sum(debit - credit), 0) INTO v_open
      FROM core.customer_ledger
     WHERE customer_id = p_customer_id AND (created_at AT TIME ZONE 'Asia/Karachi')::DATE < p_from;

    SELECT COALESCE(sum(qty_change), 0) INTO v_open_btl
      FROM core.customer_bottle_movement
     WHERE customer_id = p_customer_id AND (created_at AT TIME ZONE 'Asia/Karachi')::DATE < p_from;

    SELECT COALESCE(jsonb_agg(e ORDER BY e.entry_id), '[]') INTO v_entries
      FROM (
        SELECT l.entry_id, l.created_at, l.entry_type, l.ref_no, l.debit, l.credit,
               CASE
                 WHEN l.ref_type = 'SALE' AND l.entry_type = 'SALE' THEN
                      (SELECT string_agg(sl.qty || ' × ' || p.name, ', ' ORDER BY sl.line_no)
                         FROM core.sale_line sl JOIN core.product p USING (product_id) WHERE sl.sale_id = l.ref_id)
                 ELSE l.note
               END AS details,
               v_open + sum(l.debit - l.credit) OVER (ORDER BY l.entry_id) AS balance
          FROM core.customer_ledger l
         WHERE l.customer_id = p_customer_id
           AND (l.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN p_from AND p_to
      ) e;

    SELECT COALESCE(jsonb_agg(b ORDER BY b.movement_id), '[]') INTO v_bottles
      FROM (
        SELECT m.movement_id, m.created_at, m.movement_type, m.ref_no, p.name AS container,
               m.qty_change, m.deposit_change, m.owned_change,
               v_open_btl + sum(m.qty_change) OVER (ORDER BY m.movement_id) AS held_after
          FROM core.customer_bottle_movement m
          JOIN core.product p ON p.product_id = m.container_product_id
         WHERE m.customer_id = p_customer_id
           AND (m.created_at AT TIME ZONE 'Asia/Karachi')::DATE BETWEEN p_from AND p_to
      ) b;

    RETURN jsonb_build_object(
        'customer', (SELECT to_jsonb(o) FROM api.v_customer_overview o WHERE o.customer_id = p_customer_id),
        'branch', (SELECT jsonb_build_object('name', b.name, 'address', b.address, 'phone', b.phone)
                     FROM core.customer c JOIN core.branch b USING (branch_id) WHERE c.customer_id = p_customer_id),
        'date_from', p_from, 'date_to', p_to,
        'opening_balance', v_open,
        'total_debit',  (SELECT COALESCE(sum((e->>'debit')::NUMERIC), 0)  FROM jsonb_array_elements(v_entries) e),
        'total_credit', (SELECT COALESCE(sum((e->>'credit')::NUMERIC), 0) FROM jsonb_array_elements(v_entries) e),
        'closing_balance', v_open + (SELECT COALESCE(sum((e->>'debit')::NUMERIC - (e->>'credit')::NUMERIC), 0)
                                       FROM jsonb_array_elements(v_entries) e),
        'entries', v_entries,
        'opening_bottles', v_open_btl,
        'bottle_movements', v_bottles,
        'closing_bottles', v_open_btl + (SELECT COALESCE(sum((b->>'qty_change')::INT), 0)
                                           FROM jsonb_array_elements(v_bottles) b)
    );
END$$;

CREATE OR REPLACE FUNCTION api.daily_summary(p_user_id INT, p_branch_id INT, p_date DATE DEFAULT current_date)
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
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['reports.view', 'day.close']);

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

CREATE OR REPLACE FUNCTION api.dashboard(p_user_id INT, p_branch_id INT, p_days INT DEFAULT 30)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_mgr   BOOLEAN;
    v_days  INT := LEAST(GREATEST(COALESCE(p_days, 30), 1), 366);
    v_today DATE := current_date;
    v_from  DATE := current_date - (LEAST(GREATEST(COALESCE(p_days, 30), 1), 366) - 1);
    v_out   JSONB;
BEGIN
    v_user := core.authorize_perm(p_user_id, p_branch_id, ARRAY['dashboard.view']);
    IF v_user.role = 'RIDER' THEN
        RAISE EXCEPTION 'Riders use their own screen' USING ERRCODE = 'WP403';
    END IF;
    v_mgr := core.has_perm(p_user_id, 'dashboard.money');

    WITH
    sales AS (
        SELECT * FROM core.sale
         WHERE branch_id = p_branch_id AND status = 'COMPLETED' AND business_date BETWEEN v_from AND v_today
    ),
    pays AS (
        SELECT * FROM core.payment
         WHERE branch_id = p_branch_id AND status = 'COMPLETED' AND business_date BETWEEN v_from AND v_today
    ),
    exps AS (
        SELECT e.*, c.name AS category FROM core.expense e JOIN core.expense_category c USING (category_id)
         WHERE e.branch_id = p_branch_id AND e.status = 'COMPLETED' AND e.business_date BETWEEN v_from AND v_today
    ),
    lines AS (
        SELECT sl.*, p.name AS product_name, p.kind, s.business_date
          FROM core.sale_line sl JOIN sales s USING (sale_id) JOIN core.product p USING (product_id)
    ),
    days AS (SELECT d::DATE AS day FROM generate_series(v_from, v_today, INTERVAL '1 day') d)
    SELECT jsonb_build_object(
        'branch_id', p_branch_id,
        'days', v_days,
        'date_from', v_from,
        'date_to', v_today,
        'full_access', v_mgr,

        'kpi', jsonb_build_object(
            'sales_today',      (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM sales WHERE business_date = v_today),
            'sales_yesterday',  (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM core.sale
                                  WHERE branch_id = p_branch_id AND status = 'COMPLETED' AND business_date = v_today - 1),
            'invoices_today',   (SELECT count(*) FROM sales WHERE business_date = v_today),
            'collected_today',  (SELECT COALESCE(sum(amount), 0) FROM pays WHERE business_date = v_today),
            'deposits_today',   (SELECT COALESCE(sum(deposit_total), 0) FROM sales WHERE business_date = v_today),
            'credit_today',     (SELECT COALESCE(sum(GREATEST(balance_due, 0)), 0) FROM sales WHERE business_date = v_today),
            'expenses_today',   CASE WHEN v_mgr THEN (SELECT COALESCE(sum(amount), 0) FROM exps WHERE business_date = v_today) END,
            'profit_today',     CASE WHEN v_mgr THEN
                                  (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM sales WHERE business_date = v_today)
                                - (SELECT COALESCE(sum(amount), 0) FROM exps WHERE business_date = v_today) END,
            'sales_period',     (SELECT COALESCE(sum(subtotal - discount_total), 0) FROM sales),
            'expenses_period',  CASE WHEN v_mgr THEN (SELECT COALESCE(sum(amount), 0) FROM exps) END,
            'refills_today',    (SELECT COALESCE(sum(qty), 0) FROM lines WHERE business_date = v_today
                                    AND kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')),
            'deliveries_done',    (SELECT count(*) FROM core.delivery_order WHERE branch_id = p_branch_id
                                    AND requested_date = v_today AND status = 'DELIVERED'),
            'deliveries_open',    (SELECT count(*) FROM core.delivery_order WHERE branch_id = p_branch_id
                                    AND requested_date = v_today AND status IN ('PENDING', 'ASSIGNED')),
            'deliveries_failed',  (SELECT count(*) FROM core.delivery_order WHERE branch_id = p_branch_id
                                    AND requested_date = v_today AND status = 'FAILED'),
            'bottles_with_customers', (SELECT COALESCE(sum(bb.qty_held), 0) FROM core.customer_bottle_balance bb
                                        JOIN core.customer c USING (customer_id) WHERE c.branch_id = p_branch_id),
            'money_owed',       CASE WHEN v_mgr THEN (SELECT COALESCE(sum(a.balance), 0) FROM core.customer_account a
                                    JOIN core.customer c USING (customer_id)
                                   WHERE c.branch_id = p_branch_id AND a.balance > 0) END,
            'customers_owing',  CASE WHEN v_mgr THEN (SELECT count(*) FROM core.customer_account a
                                    JOIN core.customer c USING (customer_id)
                                   WHERE c.branch_id = p_branch_id AND a.balance > 0) END,
            'new_customers_period', (SELECT count(*) FROM core.customer WHERE branch_id = p_branch_id
                                      AND created_at::DATE BETWEEN v_from AND v_today),
            'filled_in_shop',   (SELECT COALESCE(sum(sb.qty), 0) FROM core.stock_balance sb
                                   JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
                                  WHERE l.branch_id = p_branch_id AND l.location_type = 'STORE'
                                    AND p.kind = 'CONTAINER' AND sb.stock_state = 'FILLED'),
            'empty_in_shop',    (SELECT COALESCE(sum(sb.qty), 0) FROM core.stock_balance sb
                                   JOIN core.stock_location l USING (location_id) JOIN core.product p USING (product_id)
                                  WHERE l.branch_id = p_branch_id AND l.location_type = 'STORE'
                                    AND p.kind = 'CONTAINER' AND sb.stock_state = 'EMPTY'),
            'low_stock_items',  (SELECT count(*) FROM api.v_low_stock WHERE branch_id = p_branch_id)
        ),

        -- one row per day of the period
        'daily', (SELECT jsonb_agg(jsonb_build_object(
                     'day', d.day,
                     'sales', COALESCE((SELECT sum(subtotal - discount_total) FROM sales s WHERE s.business_date = d.day), 0),
                     'invoices', (SELECT count(*) FROM sales s WHERE s.business_date = d.day),
                     'collected', COALESCE((SELECT sum(amount) FROM pays y WHERE y.business_date = d.day), 0),
                     'expenses', CASE WHEN v_mgr THEN COALESCE((SELECT sum(amount) FROM exps e WHERE e.business_date = d.day), 0) END,
                     'full_out', COALESCE((SELECT sum(qty) FROM lines l WHERE l.business_date = d.day
                                            AND l.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE')), 0),
                     'empties_in', COALESCE((SELECT sum(empties_returned) FROM lines l WHERE l.business_date = d.day), 0)
                                 + COALESCE((SELECT sum(qty) FROM core.bottle_return r
                                              WHERE r.branch_id = p_branch_id AND r.business_date = d.day), 0)
                   ) ORDER BY d.day) FROM days d),

        -- sales by hour today
        'hourly', (SELECT jsonb_agg(jsonb_build_object('hour', h, 'sales', COALESCE(x.amt, 0), 'invoices', COALESCE(x.n, 0)) ORDER BY h)
                     FROM generate_series(0, 23) h
                     LEFT JOIN (SELECT EXTRACT(HOUR FROM created_at AT TIME ZONE 'Asia/Karachi')::INT AS hr,
                                       sum(subtotal - discount_total) AS amt, count(*) AS n
                                  FROM sales WHERE business_date = v_today GROUP BY 1) x ON x.hr = h),

        'products', COALESCE((SELECT jsonb_agg(t ORDER BY t.revenue DESC) FROM (
                        SELECT product_name AS name, sum(qty) AS qty, sum(line_amount + bottle_amount) AS revenue
                          FROM lines GROUP BY product_name ORDER BY 3 DESC LIMIT 8) t), '[]'),

        'payment_methods', COALESCE((SELECT jsonb_agg(t ORDER BY t.amount DESC) FROM (
                        SELECT method::TEXT AS method, sum(amount) AS amount, count(*) AS payments
                          FROM pays GROUP BY method) t), '[]'),

        'channels', COALESCE((SELECT jsonb_agg(t) FROM (
                        SELECT channel::TEXT AS channel, count(*) AS invoices, sum(subtotal - discount_total) AS sales
                          FROM sales GROUP BY channel) t), '[]'),

        'expense_categories', CASE WHEN v_mgr THEN COALESCE((SELECT jsonb_agg(t ORDER BY t.amount DESC) FROM (
                        SELECT category, sum(amount) AS amount FROM exps GROUP BY category) t), '[]') END,

        'top_customers', CASE WHEN v_mgr THEN COALESCE((SELECT jsonb_agg(t ORDER BY t.sales DESC) FROM (
                        SELECT c.full_name AS name, count(*) AS invoices, sum(s.subtotal - s.discount_total) AS sales
                          FROM sales s JOIN core.customer c USING (customer_id)
                         GROUP BY c.customer_id, c.full_name ORDER BY 3 DESC LIMIT 8) t), '[]') END,

        'riders', COALESCE((SELECT jsonb_agg(t ORDER BY t.delivered DESC) FROM (
                        SELECT u.full_name AS name,
                               count(*) FILTER (WHERE o.status = 'DELIVERED') AS delivered,
                               count(*) FILTER (WHERE o.status = 'FAILED') AS failed
                          FROM core.delivery_order o JOIN core.app_user u ON u.user_id = o.rider_user_id
                         WHERE o.branch_id = p_branch_id AND o.requested_date BETWEEN v_from AND v_today
                         GROUP BY u.full_name) t), '[]'),

        'stock', COALESCE((SELECT jsonb_agg(t ORDER BY t.kind, t.name) FROM (
                        SELECT p.name, p.kind::TEXT AS kind, p.min_stock,
                               COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state IN ('FILLED', 'GOOD')), 0) AS qty,
                               COALESCE(sum(sb.qty) FILTER (WHERE sb.stock_state = 'EMPTY'), 0) AS empty
                          FROM core.product p
                          JOIN core.stock_location l ON l.branch_id = p_branch_id AND l.location_type = 'STORE'
                          LEFT JOIN core.stock_balance sb ON sb.location_id = l.location_id AND sb.product_id = p.product_id
                         WHERE p.is_active AND p.kind IN ('CONTAINER', 'RETAIL')
                         GROUP BY p.product_id, p.name, p.kind, p.min_stock) t), '[]')
    ) INTO v_out;

    RETURN v_out;
END$$;

CREATE OR REPLACE FUNCTION api.generate_recurring_orders(p_user_id INT, p_branch_id INT, p_date DATE DEFAULT current_date)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    r       RECORD;
    v_id    BIGINT;
    v_no    TEXT;
    v_count INT := 0;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['deliveries.manage']);
    IF p_date < current_date THEN
        RAISE EXCEPTION 'Cannot create orders for a past date' USING ERRCODE = 'WP422';
    END IF;

    FOR r IN
        SELECT ro.*, COALESCE(ro.address_id,
                              (SELECT address_id FROM core.customer_address a
                                WHERE a.customer_id = ro.customer_id AND a.is_default)) AS addr
          FROM core.recurring_order ro
          JOIN core.customer c USING (customer_id)
         WHERE ro.is_active AND c.is_active AND c.branch_id = p_branch_id
           AND EXTRACT(ISODOW FROM p_date)::SMALLINT = ANY (ro.weekdays)
           AND NOT EXISTS (SELECT 1 FROM core.delivery_order o
                            WHERE o.schedule_id = ro.schedule_id AND o.requested_date = p_date
                              AND o.status <> 'CANCELLED')
         ORDER BY ro.schedule_id
    LOOP
        v_no := core.next_doc_no(p_branch_id, 'ORD');
        INSERT INTO core.delivery_order (order_no, branch_id, customer_id, address_id, requested_date,
                                         schedule_id, notes, created_by)
        VALUES (v_no, p_branch_id, r.customer_id, r.addr, p_date, r.schedule_id, 'Regular order', p_user_id)
        RETURNING order_id INTO v_id;
        PERFORM core.write_delivery_lines(v_id, jsonb_build_array(
                    jsonb_build_object('product_id', r.product_id, 'qty', r.qty)));
        v_count := v_count + 1;
    END LOOP;

    RETURN jsonb_build_object('created', v_count, 'date', p_date);
END$$;

CREATE OR REPLACE FUNCTION api.get_pos_products(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT DEFAULT NULL
) RETURNS TABLE (
    product_id INT, sku TEXT, name TEXT, kind core.product_kind, category_name TEXT,
    unit_price NUMERIC, deposit_per_bottle NUMERIC, bottle_price NUMERIC, available_qty INT, min_stock INT
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['sales.create', 'deliveries.manage']);
    v_loc := core.store_location(p_branch_id);

    RETURN QUERY
    SELECT p.product_id, p.sku, p.name, p.kind, pc.name,
           pr.unit_price,
           cp.deposit_amount,
           cp.unit_price,
           COALESCE((SELECT sb.qty FROM core.stock_balance sb
                      WHERE sb.location_id = v_loc
                        AND sb.product_id = COALESCE(p.container_product_id, p.product_id)
                        AND sb.stock_state = CASE p.kind
                                               WHEN 'WATER_RETURNABLE' THEN 'FILLED'::core.stock_state
                                               WHEN 'WATER_NEW_BOTTLE' THEN 'FILLED'::core.stock_state
                                               WHEN 'CONTAINER'        THEN 'EMPTY'::core.stock_state
                                               ELSE 'GOOD'::core.stock_state END), 0),
           COALESCE((SELECT c.min_stock FROM core.product c WHERE c.product_id = p.container_product_id), p.min_stock)
      FROM core.product p
      LEFT JOIN core.product_category pc USING (category_id)
      CROSS JOIN LATERAL core.resolve_price(p.product_id, p_branch_id, p_customer_id) pr
      LEFT JOIN LATERAL core.resolve_price(p.container_product_id, p_branch_id, p_customer_id) cp
             ON p.container_product_id IS NOT NULL
     WHERE p.is_active AND p.kind <> 'MATERIAL'
     ORDER BY pc.sort_order NULLS LAST, p.name;
END$$;

CREATE OR REPLACE FUNCTION api.get_sale_receipt(p_user_id INT, p_sale_id BIGINT)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_branch INT;
BEGIN
    SELECT branch_id INTO v_branch FROM core.sale WHERE sale_id = p_sale_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Sale not found' USING ERRCODE = 'WP404';
    END IF;
    PERFORM core.authorize_perm(p_user_id, v_branch, ARRAY['sales.view', 'sales.create']);
    RETURN core.sale_receipt(p_sale_id);
END$$;

CREATE OR REPLACE FUNCTION api.move_vehicle_stock(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_direction TEXT, p_items JSONB, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_store INT := core.store_location(p_branch_id);
    v_van   INT;
    v_from  INT;
    v_to    INT;
    v_type  core.movement_type;
    v_no    TEXT;
    v_item  JSONB;
    v_prod  core.product;
    v_pid   INT;
    v_state core.stock_state;
    v_qty   INT;
    v_n     INT := 0;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['riders.vehicle']);
    v_van := core.rider_location(p_rider_user_id, p_branch_id);
    IF p_direction = 'LOAD' THEN
        v_from := v_store; v_to := v_van; v_type := 'LOAD'; v_no := core.next_doc_no(p_branch_id, 'LD');
    ELSIF p_direction = 'UNLOAD' THEN
        v_from := v_van; v_to := v_store; v_type := 'UNLOAD'; v_no := core.next_doc_no(p_branch_id, 'UL');
    ELSE
        RAISE EXCEPTION 'Direction must be LOAD or UNLOAD' USING ERRCODE = 'WP422';
    END IF;
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'No items' USING ERRCODE = 'WP422';
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
        v_qty := COALESCE((v_item->>'qty')::INT, 0);
        CONTINUE WHEN v_qty = 0;
        IF v_qty < 0 THEN RAISE EXCEPTION 'Quantities must be positive' USING ERRCODE = 'WP422'; END IF;

        SELECT * INTO v_prod FROM core.product WHERE product_id = (v_item->>'product_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Product % not found', v_item->>'product_id' USING ERRCODE = 'WP404'; END IF;

        IF v_prod.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE') THEN
            v_pid := v_prod.container_product_id; v_state := 'FILLED';
        ELSIF v_prod.kind = 'CONTAINER' THEN
            v_pid := v_prod.product_id;
            v_state := COALESCE((v_item->>'state')::core.stock_state, 'FILLED');
        ELSE
            v_pid := v_prod.product_id; v_state := 'GOOD';
        END IF;

        PERFORM core.move_stock(p_branch_id, v_from, v_pid, v_state, -v_qty, v_type, p_direction, NULL, v_no, p_user_id, p_notes);
        PERFORM core.move_stock(p_branch_id, v_to,   v_pid, v_state,  v_qty, v_type, p_direction, NULL, v_no, p_user_id, p_notes);
        v_n := v_n + 1;
    END LOOP;
    IF v_n = 0 THEN RAISE EXCEPTION 'Enter at least one quantity' USING ERRCODE = 'WP422'; END IF;

    RETURN jsonb_build_object('doc_no', v_no, 'lines', v_n);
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

    RETURN jsonb_build_object('payment_id', v_pay_id, 'receipt_no', v_no, 'amount', p_amount,
           'balance', (SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id));
END$$;

CREATE OR REPLACE FUNCTION api.receive_stock(
    p_user_id INT, p_branch_id INT, p_items JSONB,
    p_reference TEXT DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc   INT := core.store_location(p_branch_id);
    v_no    TEXT;
    v_item  JSONB;
    v_prod  core.product;
    v_state core.stock_state;
    v_qty   INT;
    v_n     INT := 0;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['stock.receive']);
    IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'No items' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'GRN');
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
        SELECT * INTO v_prod FROM core.product WHERE product_id = (v_item->>'product_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Product % not found', v_item->>'product_id' USING ERRCODE = 'WP404'; END IF;
        IF v_prod.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE') THEN
            RAISE EXCEPTION 'Receive the container product, not the water product' USING ERRCODE = 'WP422';
        END IF;

        v_qty   := (v_item->>'qty')::INT;
        v_state := COALESCE((v_item->>'state')::core.stock_state,
                            CASE WHEN v_prod.kind = 'CONTAINER' THEN 'EMPTY' ELSE 'GOOD' END::core.stock_state);
        IF v_qty IS NULL OR v_qty <= 0 THEN
            RAISE EXCEPTION 'Quantity must be positive for %', v_prod.name USING ERRCODE = 'WP422';
        END IF;
        IF (v_prod.kind = 'CONTAINER') <> (v_state IN ('FILLED','EMPTY','DAMAGED')) THEN
            RAISE EXCEPTION 'State % is not valid for %', v_state, v_prod.name USING ERRCODE = 'WP422';
        END IF;

        PERFORM core.move_stock(p_branch_id, v_loc, v_prod.product_id, v_state, v_qty,
                                'PURCHASE', 'GRN', NULL, v_no, p_user_id,
                                concat_ws(' | ', p_reference, p_notes));
        v_n := v_n + 1;
    END LOOP;

    RETURN jsonb_build_object('grn_no', v_no, 'lines', v_n);
END$$;

CREATE OR REPLACE FUNCTION api.receive_transfer(p_user_id INT, p_transfer_id BIGINT, p_items JSONB DEFAULT NULL, p_notes TEXT DEFAULT NULL)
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
    PERFORM core.authorize_perm(p_user_id, v_to_br, ARRAY['stock.transfer_receive']);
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

CREATE OR REPLACE FUNCTION api.record_refill(
    p_user_id INT, p_branch_id INT, p_container_product_id INT, p_qty INT, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_loc INT := core.store_location(p_branch_id);
    v_id  BIGINT;
    v_no  TEXT;
    m     RECORD;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['stock.refill']);
    IF p_qty IS NULL OR p_qty <= 0 THEN
        RAISE EXCEPTION 'Quantity must be positive' USING ERRCODE = 'WP422';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = p_container_product_id AND kind = 'CONTAINER') THEN
        RAISE EXCEPTION 'Product is not a returnable container' USING ERRCODE = 'WP422';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'RF');
    INSERT INTO core.refill_batch (batch_no, branch_id, location_id, container_product_id, qty, notes, created_by)
    VALUES (v_no, p_branch_id, v_loc, p_container_product_id, p_qty, p_notes, p_user_id)
    RETURNING batch_id INTO v_id;

    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'EMPTY',  -p_qty,
                            'REFILL_CONSUME', 'REFILL', v_id, v_no, p_user_id);
    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'FILLED',  p_qty,
                            'REFILL_PRODUCE', 'REFILL', v_id, v_no, p_user_id);

    FOR m IN SELECT material_product_id, qty_per_unit FROM core.product_material
              WHERE container_product_id = p_container_product_id LOOP
        PERFORM core.move_stock(p_branch_id, v_loc, m.material_product_id, 'GOOD', -(p_qty * m.qty_per_unit),
                                'MATERIAL_CONSUME', 'REFILL', v_id, v_no, p_user_id);
    END LOOP;

    RETURN jsonb_build_object('batch_id', v_id, 'batch_no', v_no, 'qty', p_qty);
END$$;

CREATE OR REPLACE FUNCTION api.remove_price(p_user_id INT, p_price_list_id INT, p_product_id INT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['prices.manage']);
    DELETE FROM core.price_list_item WHERE price_list_id = p_price_list_id AND product_id = p_product_id;
END$$;

CREATE OR REPLACE FUNCTION api.reschedule_delivery(p_user_id INT, p_order_id BIGINT, p_date DATE)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.delivery_order;
BEGIN
    v := core.lock_order(p_order_id);
    PERFORM core.authorize_perm(p_user_id, v.branch_id, ARRAY['deliveries.manage']);
    IF v.status NOT IN ('PENDING','ASSIGNED','FAILED') THEN
        RAISE EXCEPTION 'Order % is % and cannot be rescheduled', v.order_no, lower(v.status::TEXT) USING ERRCODE = 'WP409';
    END IF;
    IF p_date < current_date THEN
        RAISE EXCEPTION 'Date cannot be in the past' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order
       SET requested_date = p_date, status = 'PENDING', rider_user_id = NULL, assigned_at = NULL
     WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_id', p_order_id, 'status', 'PENDING', 'requested_date', p_date);
END$$;

CREATE OR REPLACE FUNCTION api.reset_password(p_user_id INT, p_target_id INT, p_new_password TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE
    v_actor  core.app_user;
    v_target core.app_user;
BEGIN
    v_actor := core.authorize_perm(p_user_id, NULL, ARRAY['users.manage']);
    SELECT * INTO v_target FROM core.app_user WHERE user_id = p_target_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.assert_can_manage(v_actor, v_target);
    IF length(COALESCE(p_new_password, '')) < 8 THEN
        RAISE EXCEPTION 'Password must be at least 8 characters' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.app_user SET password_hash = crypt(p_new_password, gen_salt('bf', 10)) WHERE user_id = p_target_id;
END$$;

CREATE OR REPLACE FUNCTION api.return_bottles(
    p_user_id INT, p_branch_id INT, p_customer_id BIGINT, p_container_product_id INT,
    p_qty INT, p_damaged_qty INT DEFAULT 0, p_refund_method core.refund_method DEFAULT 'NONE',
    p_idempotency_key UUID DEFAULT NULL, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_bal    core.customer_bottle_balance;
    v_refund NUMERIC(12,2) := 0;
    v_no     TEXT;
    v_id     BIGINT;
    v_loc    INT := core.store_location(p_branch_id);
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['bottles.return']);

    IF p_idempotency_key IS NOT NULL THEN
        SELECT return_id INTO v_id FROM core.bottle_return WHERE idempotency_key = p_idempotency_key;
        IF FOUND THEN RETURN jsonb_build_object('return_id', v_id, 'replayed', true); END IF;
    END IF;

    SELECT * INTO v_bal FROM core.customer_bottle_balance
     WHERE customer_id = p_customer_id AND container_product_id = p_container_product_id FOR UPDATE;
    IF NOT FOUND OR v_bal.qty_held < p_qty THEN
        RAISE EXCEPTION 'Customer holds only % bottle(s)', COALESCE(v_bal.qty_held, 0) USING ERRCODE = 'WP409';
    END IF;
    IF p_qty <= 0 OR p_damaged_qty < 0 OR p_damaged_qty > p_qty THEN
        RAISE EXCEPTION 'Invalid quantities' USING ERRCODE = 'WP422';
    END IF;

    IF p_refund_method <> 'NONE' THEN
        v_refund := round(v_bal.deposit_held * p_qty / v_bal.qty_held, 2);
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'RET');
    INSERT INTO core.bottle_return (return_no, branch_id, location_id, customer_id, container_product_id,
                qty, damaged_qty, deposit_refunded, refund_method, idempotency_key, notes, created_by)
    VALUES (v_no, p_branch_id, v_loc, p_customer_id, p_container_product_id,
            p_qty, p_damaged_qty, v_refund, p_refund_method, p_idempotency_key, p_notes, p_user_id)
    RETURNING return_id INTO v_id;

    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'EMPTY',
                            p_qty - p_damaged_qty, 'EMPTY_RETURN', 'RETURN', v_id, v_no, p_user_id);
    PERFORM core.move_stock(p_branch_id, v_loc, p_container_product_id, 'DAMAGED',
                            p_damaged_qty, 'EMPTY_RETURN', 'RETURN', v_id, v_no, p_user_id);

    INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id, movement_type,
                qty_change, deposit_change, ref_type, ref_id, ref_no, created_by)
    VALUES (p_customer_id, p_branch_id, p_container_product_id, 'RETURN',
            -p_qty, -v_refund, 'RETURN', v_id, v_no, p_user_id);

    IF p_refund_method = 'ACCOUNT' AND v_refund > 0 THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, credit,
                                          ref_type, ref_id, ref_no, created_by)
        VALUES (p_customer_id, p_branch_id, 'DEPOSIT_REFUND', v_refund, 'RETURN', v_id, v_no, p_user_id);
    END IF;

    RETURN jsonb_build_object('return_id', v_id, 'return_no', v_no,
                              'deposit_refunded', v_refund, 'refund_method', p_refund_method,
                              'bottles_still_held', v_bal.qty_held - p_qty);
END$$;

CREATE OR REPLACE FUNCTION api.save_bottle_size(
    p_user_id INT, p_container_product_id INT, p_size_label TEXT,
    p_refill_price NUMERIC, p_deposit NUMERIC, p_empty_bottle_price NUMERIC, p_new_bottle_price NUMERIC,
    p_min_stock INT, p_is_active BOOLEAN
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_label  TEXT := trim(p_size_label);
    v_cont   INT := p_container_product_id;
    v_refill INT;
    v_new    INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF COALESCE(v_label, '') = '' THEN RAISE EXCEPTION 'Enter the bottle size, e.g. 19L' USING ERRCODE = 'WP422'; END IF;
    IF p_refill_price IS NULL OR p_refill_price < 0 OR COALESCE(p_deposit, 0) < 0
       OR COALESCE(p_empty_bottle_price, 0) < 0 OR COALESCE(p_new_bottle_price, 0) < 0 OR COALESCE(p_min_stock, 0) < 0 THEN
        RAISE EXCEPTION 'Prices and minimum stock cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF EXISTS (SELECT 1 FROM core.product WHERE kind = 'CONTAINER' AND lower(size_label) = lower(v_label)
                  AND product_id IS DISTINCT FROM v_cont) THEN
        RAISE EXCEPTION 'There is already a % bottle', v_label USING ERRCODE = 'WP409';
    END IF;

    -- the bottle itself (empty bottle for sale + deposit + stock)
    IF v_cont IS NULL THEN
        INSERT INTO core.product (sku, name, category_id, kind, base_price, default_deposit, min_stock, size_label, is_active)
        VALUES (core.free_sku('BTL', v_label), v_label || ' Empty Bottle', core.category_id('Bottles'), 'CONTAINER',
                COALESCE(p_empty_bottle_price, 0), COALESCE(p_deposit, 0), COALESCE(p_min_stock, 0), v_label, p_is_active)
        RETURNING product_id INTO v_cont;
    ELSE
        UPDATE core.product
           SET name = v_label || ' Empty Bottle', size_label = v_label, base_price = COALESCE(p_empty_bottle_price, 0),
               default_deposit = COALESCE(p_deposit, 0), min_stock = COALESCE(p_min_stock, 0), is_active = p_is_active
         WHERE product_id = v_cont AND kind = 'CONTAINER';
        IF NOT FOUND THEN RAISE EXCEPTION 'Bottle size not found' USING ERRCODE = 'WP404'; END IF;
    END IF;

    -- refill (customer brings an empty)
    SELECT product_id INTO v_refill FROM core.product
     WHERE container_product_id = v_cont AND kind = 'WATER_RETURNABLE' ORDER BY is_active DESC, product_id LIMIT 1;
    IF v_refill IS NULL THEN
        INSERT INTO core.product (sku, name, category_id, kind, container_product_id, base_price, is_active)
        VALUES (core.free_sku('W', v_label), v_label || ' Refill', core.category_id('Refill'), 'WATER_RETURNABLE',
                v_cont, p_refill_price, p_is_active)
        RETURNING product_id INTO v_refill;
    ELSE
        UPDATE core.product SET name = v_label || ' Refill', base_price = p_refill_price, is_active = p_is_active
         WHERE product_id = v_refill;
    END IF;

    -- new bottle + water (customer buys a filled bottle and keeps it)
    SELECT product_id INTO v_new FROM core.product
     WHERE container_product_id = v_cont AND kind = 'WATER_NEW_BOTTLE' ORDER BY is_active DESC, product_id LIMIT 1;
    IF p_new_bottle_price IS NOT NULL THEN
        IF v_new IS NULL THEN
            INSERT INTO core.product (sku, name, category_id, kind, container_product_id, base_price, is_active)
            VALUES (core.free_sku('NW', v_label), v_label || ' New Bottle + Water', core.category_id('Refill'),
                    'WATER_NEW_BOTTLE', v_cont, p_new_bottle_price, p_is_active)
            RETURNING product_id INTO v_new;
        ELSE
            UPDATE core.product SET name = v_label || ' New Bottle + Water', base_price = p_new_bottle_price,
                   is_active = p_is_active
             WHERE product_id = v_new;
        END IF;
    ELSIF v_new IS NOT NULL THEN
        UPDATE core.product SET is_active = FALSE WHERE product_id = v_new;
    END IF;

    RETURN jsonb_build_object('container_product_id', v_cont, 'refill_product_id', v_refill, 'new_bottle_product_id', v_new);
END$$;

CREATE OR REPLACE FUNCTION api.save_product(
    p_user_id INT, p_product_id INT, p_name TEXT, p_kind core.product_kind, p_category TEXT,
    p_price NUMERIC, p_unit TEXT, p_min_stock INT, p_is_active BOOLEAN, p_barcode TEXT DEFAULT NULL
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT := p_product_id;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF p_kind NOT IN ('RETAIL', 'MATERIAL') THEN
        RAISE EXCEPTION 'Use bottle sizes for refills and returnable bottles' USING ERRCODE = 'WP422';
    END IF;
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Enter a name' USING ERRCODE = 'WP422'; END IF;
    IF COALESCE(p_price, -1) < 0 OR COALESCE(p_min_stock, 0) < 0 THEN
        RAISE EXCEPTION 'Price and minimum stock cannot be negative' USING ERRCODE = 'WP422';
    END IF;
    IF EXISTS (SELECT 1 FROM core.product WHERE lower(name) = lower(trim(p_name)) AND product_id IS DISTINCT FROM v_id) THEN
        RAISE EXCEPTION 'A product called "%" already exists', trim(p_name) USING ERRCODE = 'WP409';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO core.product (sku, name, category_id, kind, base_price, unit, min_stock, barcode, is_active)
        VALUES (core.free_sku('P', left(trim(p_name), 12)), trim(p_name), core.category_id(p_category), p_kind,
                p_price, COALESCE(NULLIF(trim(p_unit), ''), 'pcs'), COALESCE(p_min_stock, 0), NULLIF(trim(p_barcode), ''), p_is_active)
        RETURNING product_id INTO v_id;
    ELSE
        UPDATE core.product
           SET name = trim(p_name), category_id = core.category_id(p_category), base_price = p_price,
               unit = COALESCE(NULLIF(trim(p_unit), ''), 'pcs'), min_stock = COALESCE(p_min_stock, 0),
               barcode = NULLIF(trim(p_barcode), ''), is_active = p_is_active
         WHERE product_id = v_id AND kind IN ('RETAIL', 'MATERIAL');
        IF NOT FOUND THEN RAISE EXCEPTION 'Product not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'That barcode is already used by another product' USING ERRCODE = 'WP409';
END$$;

CREATE OR REPLACE FUNCTION api.search_customers(
    p_user_id INT, p_branch_id INT, p_query TEXT, p_limit INT DEFAULT 20
) RETURNS SETOF api.v_customer_overview
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, api, public, pg_temp AS $$
DECLARE
    v_q TEXT := trim(p_query);
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['customers.view', 'sales.create', 'deliveries.manage', 'payments.receive']);
    IF length(v_q) < 2 THEN
        RAISE EXCEPTION 'Type at least 2 characters' USING ERRCODE = 'WP422';
    END IF;

    IF v_q ~ '^[0-9+ -]+$' THEN
        v_q := regexp_replace(v_q, '[^0-9+]', '', 'g');
        RETURN QUERY
        SELECT * FROM api.v_customer_overview o
         WHERE o.is_active
           AND (o.phone LIKE v_q || '%' OR o.alt_phone LIKE v_q || '%'
                OR (length(v_q) >= 4 AND o.phone LIKE '%' || v_q))
         ORDER BY (o.branch_id = p_branch_id) DESC, o.full_name
         LIMIT p_limit;
    ELSE
        RETURN QUERY
        SELECT * FROM api.v_customer_overview o
         WHERE o.is_active
           AND (o.code = upper(v_q) OR o.full_name ILIKE '%' || v_q || '%'
                OR o.full_name % v_q OR o.area ILIKE '%' || v_q || '%')
         ORDER BY (o.code = upper(v_q)) DESC, (o.branch_id = p_branch_id) DESC,
                  similarity(o.full_name, v_q) DESC
         LIMIT p_limit;
    END IF;
END$$;

CREATE OR REPLACE FUNCTION api.send_transfer(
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
    PERFORM core.authorize_perm(p_user_id, p_from_branch_id, ARRAY['stock.transfer_send']);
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

        IF v_prod.kind IN ('WATER_RETURNABLE', 'WATER_NEW_BOTTLE') THEN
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

CREATE OR REPLACE FUNCTION api.set_customer_opening(
    p_user_id INT, p_customer_id BIGINT, p_balance NUMERIC DEFAULT 0,
    p_container_product_id INT DEFAULT NULL, p_bottles_held INT DEFAULT 0,
    p_deposit_held NUMERIC DEFAULT 0
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_cust core.customer;
BEGIN
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_cust.branch_id, ARRAY['customers.opening']);

    IF EXISTS (SELECT 1 FROM core.customer_ledger WHERE customer_id = p_customer_id)
       OR EXISTS (SELECT 1 FROM core.customer_bottle_movement WHERE customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'Customer already has transactions; use an adjustment instead' USING ERRCODE = 'WP409';
    END IF;

    IF p_balance <> 0 THEN
        INSERT INTO core.customer_ledger (customer_id, branch_id, entry_type, debit, credit, note, created_by)
        VALUES (p_customer_id, v_cust.branch_id, 'OPENING',
                GREATEST(p_balance, 0), GREATEST(-p_balance, 0), 'Opening balance', p_user_id);
    END IF;

    IF p_bottles_held > 0 OR p_deposit_held > 0 THEN
        IF p_container_product_id IS NULL THEN
            RAISE EXCEPTION 'container_product_id is required for opening bottles' USING ERRCODE = 'WP422';
        END IF;
        INSERT INTO core.customer_bottle_movement (customer_id, branch_id, container_product_id,
                    movement_type, qty_change, deposit_change, note, created_by)
        VALUES (p_customer_id, v_cust.branch_id, p_container_product_id,
                'OPENING', p_bottles_held, p_deposit_held, 'Opening bottles', p_user_id);
    END IF;

    RETURN (SELECT to_jsonb(o) FROM api.v_customer_overview o WHERE o.customer_id = p_customer_id);
END$$;

CREATE OR REPLACE FUNCTION api.set_price(
    p_user_id INT, p_price_list_id INT, p_product_id INT,
    p_unit_price NUMERIC, p_deposit_amount NUMERIC DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['prices.manage']);
    INSERT INTO core.price_list_item (price_list_id, product_id, unit_price, deposit_amount)
    VALUES (p_price_list_id, p_product_id, p_unit_price, p_deposit_amount)
    ON CONFLICT (price_list_id, product_id) DO UPDATE
       SET unit_price = EXCLUDED.unit_price, deposit_amount = EXCLUDED.deposit_amount;
END$$;

CREATE OR REPLACE FUNCTION api.set_product_materials(p_user_id INT, p_container_product_id INT, p_items JSONB)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_item JSONB;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = p_container_product_id AND kind = 'CONTAINER') THEN
        RAISE EXCEPTION 'Materials can only be set for a bottle (container)' USING ERRCODE = 'WP422';
    END IF;
    DELETE FROM core.product_material WHERE container_product_id = p_container_product_id;
    FOR v_item IN SELECT value FROM jsonb_array_elements(COALESCE(p_items, '[]')) LOOP
        IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = (v_item->>'material_product_id')::INT AND kind = 'MATERIAL') THEN
            RAISE EXCEPTION 'Only material items (caps, seals...) can be used' USING ERRCODE = 'WP422';
        END IF;
        INSERT INTO core.product_material (container_product_id, material_product_id, qty_per_unit)
        VALUES (p_container_product_id, (v_item->>'material_product_id')::INT, (v_item->>'qty_per_unit')::INT);
    END LOOP;
END$$;

CREATE OR REPLACE FUNCTION api.set_recurring_order(
    p_user_id INT, p_customer_id BIGINT, p_product_id INT, p_qty INT, p_weekdays SMALLINT[],
    p_schedule_id BIGINT DEFAULT NULL, p_is_active BOOLEAN DEFAULT TRUE, p_address_id BIGINT DEFAULT NULL
) RETURNS BIGINT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_cust core.customer;
    v_id   BIGINT;
BEGIN
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v_cust.branch_id, ARRAY['deliveries.recurring']);

    IF p_is_active AND (COALESCE(cardinality(p_weekdays), 0) = 0 OR COALESCE(p_qty, 0) <= 0) THEN
        RAISE EXCEPTION 'Choose at least one day and a quantity' USING ERRCODE = 'WP422';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM core.product WHERE product_id = p_product_id AND is_active AND kind <> 'MATERIAL') THEN
        RAISE EXCEPTION 'Product cannot be delivered' USING ERRCODE = 'WP422';
    END IF;

    IF p_schedule_id IS NULL THEN
        INSERT INTO core.recurring_order (customer_id, address_id, product_id, qty, weekdays, is_active)
        VALUES (p_customer_id, p_address_id, p_product_id, p_qty,
                (SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_weekdays) d), p_is_active)
        RETURNING schedule_id INTO v_id;
    ELSE
        UPDATE core.recurring_order
           SET product_id = p_product_id, qty = p_qty, is_active = p_is_active,
               address_id = COALESCE(p_address_id, address_id),
               weekdays = COALESCE((SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_weekdays) d), weekdays)
         WHERE schedule_id = p_schedule_id AND customer_id = p_customer_id
        RETURNING schedule_id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'Schedule not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
END$$;

CREATE OR REPLACE FUNCTION api.settle_rider(
    p_user_id INT, p_branch_id INT, p_rider_user_id INT, p_cash_counted NUMERIC, p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_cash    NUMERIC(12,2);
    v_digital NUMERIC(12,2);
    v_count   INT;
    v_id      BIGINT;
    v_no      TEXT;
    v_van     INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, p_branch_id, ARRAY['riders.settle']);
    v_van := core.rider_location(p_rider_user_id, p_branch_id);
    IF p_cash_counted IS NULL OR p_cash_counted < 0 THEN
        RAISE EXCEPTION 'Enter the cash counted' USING ERRCODE = 'WP422';
    END IF;

    -- lock the rider's open payments
    PERFORM 1 FROM core.payment
     WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
       AND settlement_id IS NULL AND status = 'COMPLETED'
       FOR UPDATE;

    SELECT COALESCE(sum(amount) FILTER (WHERE method = 'CASH'), 0),
           COALESCE(sum(amount) FILTER (WHERE method <> 'CASH'), 0),
           count(*)
      INTO v_cash, v_digital, v_count
      FROM core.payment
     WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
       AND settlement_id IS NULL AND status = 'COMPLETED';

    IF v_count = 0 AND p_cash_counted = 0 THEN
        RAISE EXCEPTION 'Nothing to settle for this rider' USING ERRCODE = 'WP409';
    END IF;

    v_no := core.next_doc_no(p_branch_id, 'STL');
    INSERT INTO core.rider_settlement (settlement_no, branch_id, rider_user_id, cash_expected, cash_counted,
                                       difference, digital_total, payments_count, notes, created_by)
    VALUES (v_no, p_branch_id, p_rider_user_id, v_cash, p_cash_counted, p_cash_counted - v_cash,
            v_digital, v_count, p_notes, p_user_id)
    RETURNING settlement_id INTO v_id;

    UPDATE core.payment SET settlement_id = v_id
     WHERE received_by = p_rider_user_id AND branch_id = p_branch_id
       AND settlement_id IS NULL AND status = 'COMPLETED';

    RETURN jsonb_build_object(
        'settlement_id', v_id, 'settlement_no', v_no,
        'cash_expected', v_cash, 'cash_counted', p_cash_counted, 'difference', p_cash_counted - v_cash,
        'digital_total', v_digital, 'payments', v_count,
        'vehicle_stock', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                                 'product', p.name, 'state', sb.stock_state, 'qty', sb.qty)), '[]')
                            FROM core.stock_balance sb JOIN core.product p USING (product_id)
                           WHERE sb.location_id = v_van AND sb.qty <> 0));
END$$;

CREATE OR REPLACE FUNCTION api.update_branch(
    p_user_id INT, p_branch_id INT, p_name TEXT, p_address TEXT, p_phone TEXT,
    p_default_price_list_id INT, p_is_active BOOLEAN
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['branches.manage']);
    IF NOT p_is_active AND NOT EXISTS (SELECT 1 FROM core.branch WHERE is_active AND branch_id <> p_branch_id) THEN
        RAISE EXCEPTION 'At least one branch must stay active' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.branch
       SET name = trim(p_name), address = p_address, phone = p_phone,
           default_price_list_id = p_default_price_list_id, is_active = p_is_active
     WHERE branch_id = p_branch_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Branch not found' USING ERRCODE = 'WP404'; END IF;
END$$;

CREATE OR REPLACE FUNCTION api.update_customer(
    p_user_id INT, p_customer_id BIGINT, p_full_name TEXT, p_phone TEXT, p_alt_phone TEXT,
    p_customer_type core.customer_type, p_credit_limit NUMERIC, p_price_list_id INT,
    p_route_id INT, p_notes TEXT, p_is_active BOOLEAN,
    p_address_line TEXT, p_area TEXT, p_landmark TEXT
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_user  core.app_user;
    v_cust  core.customer;
    v_phone TEXT := regexp_replace(COALESCE(p_phone, ''), '[^0-9+]', '', 'g');
    v_addr  BIGINT;
BEGIN
    SELECT * INTO v_cust FROM core.customer WHERE customer_id = p_customer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'WP404'; END IF;
    v_user := core.authorize_perm(p_user_id, v_cust.branch_id, ARRAY['customers.edit']);

    IF NOT core.has_perm(p_user_id, 'customers.credit') AND (COALESCE(p_credit_limit, 0) <> v_cust.credit_limit
                                    OR p_price_list_id IS DISTINCT FROM v_cust.price_list_id) THEN
        RAISE EXCEPTION 'You do not have permission to change the credit limit or price list' USING ERRCODE = 'WP403';
    END IF;
    IF v_phone <> v_cust.phone AND EXISTS (SELECT 1 FROM core.customer
                                            WHERE phone = v_phone AND is_active AND customer_id <> p_customer_id) THEN
        RAISE EXCEPTION 'Another customer already has phone %', v_phone USING ERRCODE = 'WP409';
    END IF;
    IF v_cust.is_active AND NOT p_is_active THEN
        IF (SELECT balance FROM core.customer_account WHERE customer_id = p_customer_id) <> 0 THEN
            RAISE EXCEPTION 'Clear the account balance before deactivating' USING ERRCODE = 'WP409';
        END IF;
        IF EXISTS (SELECT 1 FROM core.customer_bottle_balance WHERE customer_id = p_customer_id AND qty_held > 0) THEN
            RAISE EXCEPTION 'Take back our bottles before deactivating' USING ERRCODE = 'WP409';
        END IF;
        UPDATE core.recurring_order SET is_active = FALSE WHERE customer_id = p_customer_id;
    END IF;

    UPDATE core.customer
       SET full_name = trim(p_full_name), phone = v_phone,
           alt_phone = NULLIF(regexp_replace(COALESCE(p_alt_phone, ''), '[^0-9+]', '', 'g'), ''),
           customer_type = p_customer_type, credit_limit = COALESCE(p_credit_limit, 0),
           price_list_id = p_price_list_id, route_id = p_route_id, notes = p_notes, is_active = p_is_active
     WHERE customer_id = p_customer_id;

    IF COALESCE(trim(p_address_line), '') <> '' THEN
        SELECT address_id INTO v_addr FROM core.customer_address WHERE customer_id = p_customer_id AND is_default;
        IF v_addr IS NULL THEN
            INSERT INTO core.customer_address (customer_id, address_line, area, landmark, is_default)
            VALUES (p_customer_id, trim(p_address_line), p_area, p_landmark, TRUE);
        ELSE
            UPDATE core.customer_address SET address_line = trim(p_address_line), area = p_area, landmark = p_landmark
             WHERE address_id = v_addr;
        END IF;
    END IF;

    RETURN (SELECT to_jsonb(o) FROM api.v_customer_overview o WHERE o.customer_id = p_customer_id);
END$$;

CREATE OR REPLACE FUNCTION api.update_user(
    p_user_id INT, p_target_id INT, p_full_name TEXT, p_phone TEXT,
    p_role core.user_role, p_branch_ids INT[], p_is_active BOOLEAN
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v_actor  core.app_user;
    v_target core.app_user;
    v_b      INT;
    v_van    core.stock_location;
    v_first  INT := p_branch_ids[1];
    v_keep_van BOOLEAN;
BEGIN
    v_actor := core.authorize_perm(p_user_id, NULL, ARRAY['users.manage']);
    SELECT * INTO v_target FROM core.app_user WHERE user_id = p_target_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.assert_can_manage(v_actor, v_target);

    IF v_actor.role <> 'OWNER' AND p_role = 'OWNER' THEN
        RAISE EXCEPTION 'Only a super admin can make someone a super admin' USING ERRCODE = 'WP403';
    END IF;
    IF p_target_id = p_user_id AND (NOT p_is_active OR p_role <> v_actor.role) THEN
        RAISE EXCEPTION 'You cannot deactivate yourself or change your own role' USING ERRCODE = 'WP422';
    END IF;
    IF v_target.role = 'OWNER' AND (p_role <> 'OWNER' OR NOT p_is_active)
       AND NOT EXISTS (SELECT 1 FROM core.app_user WHERE role = 'OWNER' AND is_active AND user_id <> p_target_id) THEN
        RAISE EXCEPTION 'There must always be at least one active owner' USING ERRCODE = 'WP422';
    END IF;
    IF p_role <> 'OWNER' AND COALESCE(cardinality(p_branch_ids), 0) = 0 THEN
        RAISE EXCEPTION 'Choose at least one branch' USING ERRCODE = 'WP422';
    END IF;
    IF COALESCE(trim(p_full_name), '') = '' THEN
        RAISE EXCEPTION 'Name is required' USING ERRCODE = 'WP422';
    END IF;
    FOREACH v_b IN ARRAY COALESCE(p_branch_ids, '{}') LOOP
        PERFORM core.authorize(p_user_id, v_b);
    END LOOP;

    -- ---- rider vehicle bookkeeping ----
    SELECT * INTO v_van FROM core.stock_location WHERE rider_user_id = p_target_id AND is_active;
    v_keep_van := p_role = 'RIDER' AND p_is_active AND v_van.location_id IS NOT NULL
                  AND v_van.branch_id = ANY (p_branch_ids);

    IF v_van.location_id IS NOT NULL AND NOT v_keep_van THEN
        IF EXISTS (SELECT 1 FROM core.stock_balance WHERE location_id = v_van.location_id AND qty <> 0) THEN
            RAISE EXCEPTION 'Unload this rider''s vehicle first' USING ERRCODE = 'WP409';
        END IF;
        IF EXISTS (SELECT 1 FROM core.delivery_order WHERE rider_user_id = p_target_id AND status = 'ASSIGNED') THEN
            RAISE EXCEPTION 'Take back this rider''s open deliveries first' USING ERRCODE = 'WP409';
        END IF;
        UPDATE core.stock_location SET is_active = FALSE WHERE location_id = v_van.location_id;
    END IF;

    UPDATE core.app_user
       SET full_name = trim(p_full_name), phone = p_phone, role = p_role, is_active = p_is_active,
           default_branch_id = v_first
     WHERE user_id = p_target_id;

    DELETE FROM core.user_branch WHERE user_id = p_target_id;
    INSERT INTO core.user_branch (user_id, branch_id)
    SELECT p_target_id, unnest(COALESCE(p_branch_ids, '{}'));

    IF p_role = 'RIDER' AND p_is_active AND NOT v_keep_van THEN
        -- reuse this rider's old vehicle in that branch if there is one
        UPDATE core.stock_location SET is_active = TRUE
         WHERE location_id = (SELECT location_id FROM core.stock_location
                               WHERE rider_user_id = p_target_id AND branch_id = v_first AND NOT is_active
                               ORDER BY location_id DESC LIMIT 1);
        IF NOT FOUND THEN
            INSERT INTO core.stock_location (branch_id, name, location_type, rider_user_id)
            VALUES (v_first, 'Vehicle - ' || trim(p_full_name) || ' #' || p_target_id, 'VEHICLE', p_target_id);
        END IF;
    END IF;

    RETURN (SELECT to_jsonb(v) FROM api.v_users v WHERE v.user_id = p_target_id);
END$$;

CREATE OR REPLACE FUNCTION api.upsert_category(p_user_id INT, p_category_id INT, p_name TEXT, p_sort_order INT DEFAULT 0)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);
    IF p_category_id IS NULL THEN
        INSERT INTO core.product_category (name, sort_order) VALUES (trim(p_name), COALESCE(p_sort_order, 0))
        RETURNING category_id INTO v_id;
    ELSE
        UPDATE core.product_category SET name = trim(p_name), sort_order = COALESCE(p_sort_order, 0)
         WHERE category_id = p_category_id RETURNING category_id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'Category not found' USING ERRCODE = 'WP404'; END IF;
    END IF;
    RETURN v_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A category called "%" already exists', p_name USING ERRCODE = 'WP409';
END$$;

CREATE OR REPLACE FUNCTION api.upsert_expense_category(p_user_id INT, p_category_id INT, p_name TEXT, p_is_active BOOLEAN DEFAULT TRUE)
RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['expenses.categories']);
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

CREATE OR REPLACE FUNCTION api.upsert_product(
    p_user_id INT, p_sku TEXT, p_name TEXT, p_kind core.product_kind,
    p_base_price NUMERIC, p_category_id INT DEFAULT NULL,
    p_container_product_id INT DEFAULT NULL, p_default_deposit NUMERIC DEFAULT 0,
    p_unit TEXT DEFAULT 'pcs', p_barcode TEXT DEFAULT NULL, p_is_active BOOLEAN DEFAULT TRUE
) RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v_id INT;
BEGIN
    PERFORM core.authorize_perm(p_user_id, NULL, ARRAY['products.manage']);

    IF p_container_product_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM core.product WHERE product_id = p_container_product_id AND kind = 'CONTAINER') THEN
        RAISE EXCEPTION 'container_product_id must reference a CONTAINER product' USING ERRCODE = 'WP422';
    END IF;

    INSERT INTO core.product (sku, name, kind, base_price, category_id, container_product_id,
                              default_deposit, unit, barcode, is_active)
    VALUES (upper(trim(p_sku)), p_name, p_kind, p_base_price, p_category_id, p_container_product_id,
            COALESCE(p_default_deposit, 0), p_unit, p_barcode, p_is_active)
    ON CONFLICT (sku) DO UPDATE
       SET name = EXCLUDED.name, kind = EXCLUDED.kind, base_price = EXCLUDED.base_price,
           category_id = EXCLUDED.category_id, container_product_id = EXCLUDED.container_product_id,
           default_deposit = EXCLUDED.default_deposit, unit = EXCLUDED.unit,
           barcode = EXCLUDED.barcode, is_active = EXCLUDED.is_active
    RETURNING product_id INTO v_id;
    RETURN v_id;
END$$;

CREATE OR REPLACE FUNCTION api.void_expense(p_user_id INT, p_expense_id BIGINT, p_reason TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE v core.expense;
BEGIN
    SELECT * INTO v FROM core.expense WHERE expense_id = p_expense_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found' USING ERRCODE = 'WP404'; END IF;
    PERFORM core.authorize_perm(p_user_id, v.branch_id, ARRAY['expenses.void']);
    IF v.status = 'VOID' THEN RAISE EXCEPTION 'Already cancelled' USING ERRCODE = 'WP409'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'WP422'; END IF;
    UPDATE core.expense SET status = 'VOID', voided_by = p_user_id, voided_at = now(), void_reason = p_reason
     WHERE expense_id = p_expense_id;
END$$;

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

    v_user := core.authorize_perm(p_user_id, v_sale.branch_id, ARRAY['sales.void']);

    IF v_sale.status = 'VOID' THEN
        RAISE EXCEPTION 'Sale % is already void', v_sale.invoice_no USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'A reason is required to void a sale' USING ERRCODE = 'WP422';
    END IF;
    IF v_sale.business_date <> current_date AND NOT core.has_perm(p_user_id, 'sales.void_old') THEN
        RAISE EXCEPTION 'You can only void sales made today' USING ERRCODE = 'WP403';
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

CREATE OR REPLACE FUNCTION api.complete_delivery(
    p_user_id INT, p_order_id BIGINT, p_idempotency_key UUID,
    p_lines JSONB, p_payments JSONB DEFAULT '[]', p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v       core.delivery_order;
    v_me    core.app_user;
    v_loc   INT;
    v_sale  JSONB;
    v_prior BIGINT;
BEGIN
    -- replay of a completed request
    SELECT sale_id INTO v_prior FROM core.sale WHERE idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN core.sale_receipt(v_prior) || jsonb_build_object('replayed', true, 'order_id', p_order_id);
    END IF;

    v := core.lock_order(p_order_id);
    v_me := core.authorize(p_user_id, v.branch_id);
    IF v_me.role <> 'RIDER' AND NOT core.has_perm(p_user_id, 'deliveries.manage') THEN
        RAISE EXCEPTION 'You do not have permission to manage deliveries' USING ERRCODE = 'WP403';
    END IF;
    IF v_me.role = 'RIDER' AND v.rider_user_id IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'This order is not assigned to you' USING ERRCODE = 'WP403';
    END IF;
    IF v.status <> 'ASSIGNED' THEN
        RAISE EXCEPTION 'Order % is % - only assigned orders can be delivered', v.order_no, lower(v.status::TEXT)
              USING ERRCODE = 'WP409';
    END IF;

    v_loc := core.rider_location(v.rider_user_id, v.branch_id);

    v_sale := api.create_sale(p_user_id, v.branch_id, p_idempotency_key, p_lines, v.customer_id,
                              COALESCE(p_payments, '[]'), 0, 'DELIVERY', v_loc,
                              COALESCE(p_notes, 'Delivery ' || v.order_no));

    UPDATE core.sale SET delivery_order_id = p_order_id WHERE sale_id = (v_sale->>'sale_id')::BIGINT;
    UPDATE core.delivery_order
       SET status = 'DELIVERED', delivered_at = now(), sale_id = (v_sale->>'sale_id')::BIGINT
     WHERE order_id = p_order_id;

    RETURN v_sale || jsonb_build_object('order_id', p_order_id, 'order_no', v.order_no);
END$$;

CREATE OR REPLACE FUNCTION api.fail_delivery(p_user_id INT, p_order_id BIGINT, p_reason TEXT)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, pg_temp AS $$
DECLARE
    v    core.delivery_order;
    v_me core.app_user;
BEGIN
    v := core.lock_order(p_order_id);
    v_me := core.authorize(p_user_id, v.branch_id);
    IF v_me.role <> 'RIDER' AND NOT core.has_perm(p_user_id, 'deliveries.manage') THEN
        RAISE EXCEPTION 'You do not have permission to manage deliveries' USING ERRCODE = 'WP403';
    END IF;
    IF v_me.role = 'RIDER' AND v.rider_user_id IS DISTINCT FROM p_user_id THEN
        RAISE EXCEPTION 'This order is not assigned to you' USING ERRCODE = 'WP403';
    END IF;
    IF v.status <> 'ASSIGNED' THEN
        RAISE EXCEPTION 'Only assigned orders can be marked as not delivered' USING ERRCODE = 'WP409';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Say why it could not be delivered' USING ERRCODE = 'WP422';
    END IF;
    UPDATE core.delivery_order SET status = 'FAILED', failure_reason = p_reason WHERE order_id = p_order_id;
    RETURN jsonb_build_object('order_id', p_order_id, 'status', 'FAILED');
END$$;
-- =====================================================================
REVOKE ALL ON FUNCTION core.user_permissions(INT), core.has_perm(INT, TEXT), core.authorize_perm(INT, INT, TEXT[]),
                       core.assert_superadmin(INT), core.tg_user_default_profile() FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA api FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA api TO water_api;
GRANT SELECT ON ALL TABLES IN SCHEMA api TO water_api;

COMMIT;
RESET ROLE;
\echo 'Migration 17 applied.'
