-- =====================================================================
-- 01_tables.sql : enum types and all tables (schema "core", private)
-- Conventions
--   * money      : NUMERIC(12,2)
--   * quantities : INTEGER (bottles, packs, caps)
--   * time       : TIMESTAMPTZ, database timezone Asia/Karachi
--   * ledgers    : append-only; balances are maintained by triggers
-- =====================================================================

-- ---------------------------------------------------------------------
-- Enum types
-- ---------------------------------------------------------------------
CREATE TYPE core.user_role         AS ENUM ('OWNER','MANAGER','CASHIER','RIDER');
CREATE TYPE core.product_kind      AS ENUM (
    'WATER_RETURNABLE', -- water sold in a returnable bottle (19L refill)
    'CONTAINER',        -- the returnable bottle itself (asset)
    'RETAIL',           -- disposable packs, dispensers, accessories
    'MATERIAL'          -- caps, seals, labels consumed by refilling
);
CREATE TYPE core.stock_state       AS ENUM ('FILLED','EMPTY','DAMAGED','GOOD');
CREATE TYPE core.location_type     AS ENUM ('STORE','VEHICLE');
CREATE TYPE core.movement_type     AS ENUM (
    'OPENING','PURCHASE','SALE','EMPTY_RETURN',
    'REFILL_CONSUME','REFILL_PRODUCE','MATERIAL_CONSUME',
    'TRANSFER_OUT','TRANSFER_IN','LOAD','UNLOAD',
    'DAMAGE','ADJUSTMENT','VOID_REVERSAL'
);
CREATE TYPE core.customer_type     AS ENUM ('WALK_IN','HOME','CORPORATE');
CREATE TYPE core.sale_channel      AS ENUM ('COUNTER','DELIVERY');
CREATE TYPE core.doc_status        AS ENUM ('COMPLETED','VOID');
CREATE TYPE core.bottle_issue_mode AS ENUM (
    'DEPOSIT',  -- bottle goes out, security deposit charged
    'LOAN',     -- bottle goes out on trust, no deposit (custody tracked)
    'SOLD'      -- bottle sold outright, customer owns it
);
CREATE TYPE core.payment_method    AS ENUM ('CASH','CARD','JAZZCASH','EASYPAISA','BANK');
CREATE TYPE core.ledger_entry_type AS ENUM ('OPENING','SALE','PAYMENT','DEPOSIT_REFUND','ADJUSTMENT','VOID');
CREATE TYPE core.bottle_move_type  AS ENUM ('OPENING','ISSUE','RETURN','ADJUSTMENT','VOID');
CREATE TYPE core.refund_method     AS ENUM ('NONE','CASH','ACCOUNT');
CREATE TYPE core.delivery_status   AS ENUM ('PENDING','ASSIGNED','OUT_FOR_DELIVERY','DELIVERED','FAILED','CANCELLED');
CREATE TYPE core.transfer_status   AS ENUM ('DRAFT','DISPATCHED','RECEIVED','CANCELLED');

-- ---------------------------------------------------------------------
-- Organisation
-- ---------------------------------------------------------------------
CREATE TABLE core.price_list (
    price_list_id   INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name            TEXT NOT NULL UNIQUE,
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.branch (
    branch_id             INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code                  TEXT NOT NULL UNIQUE CHECK (code ~ '^[A-Z0-9]{2,8}$'),
    name                  TEXT NOT NULL,
    address               TEXT,
    phone                 TEXT,
    default_price_list_id INT REFERENCES core.price_list,
    is_active             BOOLEAN NOT NULL DEFAULT TRUE,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.app_user (
    user_id           INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username          TEXT NOT NULL CHECK (username = lower(username)),
    full_name         TEXT NOT NULL,
    phone             TEXT,
    password_hash     TEXT NOT NULL,              -- bcrypt via pgcrypto crypt()
    role              core.user_role NOT NULL,
    default_branch_id INT REFERENCES core.branch,
    is_active         BOOLEAN NOT NULL DEFAULT TRUE,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_app_user_username UNIQUE (username)
);

-- Which branches a non-owner user can work in (OWNER sees all branches)
CREATE TABLE core.user_branch (
    user_id   INT NOT NULL REFERENCES core.app_user ON DELETE CASCADE,
    branch_id INT NOT NULL REFERENCES core.branch,
    PRIMARY KEY (user_id, branch_id)
);

-- A branch has one STORE (auto-created) and optional VEHICLE locations (riders)
CREATE TABLE core.stock_location (
    location_id    INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id      INT NOT NULL REFERENCES core.branch,
    name           TEXT NOT NULL,
    location_type  core.location_type NOT NULL,
    rider_user_id  INT REFERENCES core.app_user,
    is_active      BOOLEAN NOT NULL DEFAULT TRUE,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_location_name UNIQUE (branch_id, name)
);

-- Per-branch, per-document, per-year running numbers (INV-LHR1-26-000123)
CREATE TABLE core.doc_counter (
    branch_id  INT  NOT NULL REFERENCES core.branch,
    doc_type   TEXT NOT NULL,
    period     INT  NOT NULL,
    last_no    INT  NOT NULL DEFAULT 0,
    PRIMARY KEY (branch_id, doc_type, period)
);

-- ---------------------------------------------------------------------
-- Products & pricing
-- ---------------------------------------------------------------------
CREATE TABLE core.product_category (
    category_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        TEXT NOT NULL UNIQUE,
    sort_order  INT NOT NULL DEFAULT 0
);

CREATE TABLE core.product (
    product_id           INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku                  TEXT NOT NULL UNIQUE,
    name                 TEXT NOT NULL,
    category_id          INT REFERENCES core.product_category,
    kind                 core.product_kind NOT NULL,
    unit                 TEXT NOT NULL DEFAULT 'pcs',
    -- WATER_RETURNABLE -> which CONTAINER it is filled into
    container_product_id INT REFERENCES core.product,
    -- price of the item; for CONTAINER this is the outright bottle sale price
    base_price           NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (base_price >= 0),
    -- CONTAINER only: default security deposit per bottle
    default_deposit      NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (default_deposit >= 0),
    barcode              TEXT,
    is_active            BOOLEAN NOT NULL DEFAULT TRUE,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_water_has_container CHECK (
        (kind = 'WATER_RETURNABLE') = (container_product_id IS NOT NULL)
    ),
    CONSTRAINT ck_deposit_only_container CHECK (
        kind = 'CONTAINER' OR default_deposit = 0
    )
);

-- Bill of materials for refilling one CONTAINER (e.g. 1 cap + 1 seal)
CREATE TABLE core.product_material (
    container_product_id INT NOT NULL REFERENCES core.product,
    material_product_id  INT NOT NULL REFERENCES core.product,
    qty_per_unit         INT NOT NULL CHECK (qty_per_unit > 0),
    PRIMARY KEY (container_product_id, material_product_id)
);

CREATE TABLE core.price_list_item (
    price_list_id  INT NOT NULL REFERENCES core.price_list ON DELETE CASCADE,
    product_id     INT NOT NULL REFERENCES core.product,
    unit_price     NUMERIC(12,2) NOT NULL CHECK (unit_price >= 0),
    deposit_amount NUMERIC(12,2) CHECK (deposit_amount >= 0),  -- CONTAINER override
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (price_list_id, product_id)
);

-- ---------------------------------------------------------------------
-- Customers
-- ---------------------------------------------------------------------
CREATE TABLE core.route (
    route_id   INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id  INT NOT NULL REFERENCES core.branch,
    name       TEXT NOT NULL,
    is_active  BOOLEAN NOT NULL DEFAULT TRUE,
    CONSTRAINT uq_route_name UNIQUE (branch_id, name)
);

CREATE TABLE core.customer (
    customer_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code          TEXT NOT NULL UNIQUE,
    branch_id     INT NOT NULL REFERENCES core.branch,       -- home branch
    full_name     TEXT NOT NULL,
    phone         TEXT NOT NULL CHECK (phone ~ '^[0-9+]{7,15}$'),
    alt_phone     TEXT,
    customer_type core.customer_type NOT NULL DEFAULT 'HOME',
    price_list_id INT REFERENCES core.price_list,
    credit_limit  NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (credit_limit >= 0),
    route_id      INT REFERENCES core.route,
    notes         TEXT,
    is_active     BOOLEAN NOT NULL DEFAULT TRUE,
    created_by    INT REFERENCES core.app_user,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.customer_address (
    address_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id  BIGINT NOT NULL REFERENCES core.customer ON DELETE CASCADE,
    label        TEXT NOT NULL DEFAULT 'Home',
    address_line TEXT NOT NULL,
    area         TEXT,
    landmark     TEXT,
    latitude     NUMERIC(9,6),
    longitude    NUMERIC(9,6),
    is_default   BOOLEAN NOT NULL DEFAULT FALSE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Money balance: positive = customer owes us, negative = advance paid
CREATE TABLE core.customer_account (
    customer_id BIGINT PRIMARY KEY REFERENCES core.customer,
    balance     NUMERIC(12,2) NOT NULL DEFAULT 0,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.customer_ledger (
    entry_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id BIGINT NOT NULL REFERENCES core.customer,
    branch_id   INT NOT NULL REFERENCES core.branch,
    entry_type  core.ledger_entry_type NOT NULL,
    debit       NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (debit  >= 0),
    credit      NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (credit >= 0),
    ref_type    TEXT,
    ref_id      BIGINT,
    ref_no      TEXT,
    note        TEXT,
    created_by  INT REFERENCES core.app_user,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_ledger_one_side CHECK ((debit > 0) <> (credit > 0))
);

-- Our bottles in the customer's hands, and deposit we hold for them
CREATE TABLE core.customer_bottle_balance (
    customer_id          BIGINT NOT NULL REFERENCES core.customer,
    container_product_id INT    NOT NULL REFERENCES core.product,
    qty_held             INT    NOT NULL DEFAULT 0,
    deposit_held         NUMERIC(12,2) NOT NULL DEFAULT 0,
    owned_qty            INT    NOT NULL DEFAULT 0,  -- bottles they bought outright (info)
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (customer_id, container_product_id)
);

CREATE TABLE core.customer_bottle_movement (
    movement_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id          BIGINT NOT NULL REFERENCES core.customer,
    branch_id            INT NOT NULL REFERENCES core.branch,
    container_product_id INT NOT NULL REFERENCES core.product,
    movement_type        core.bottle_move_type NOT NULL,
    qty_change           INT NOT NULL DEFAULT 0,
    deposit_change       NUMERIC(12,2) NOT NULL DEFAULT 0,
    owned_change         INT NOT NULL DEFAULT 0,
    ref_type             TEXT,
    ref_id               BIGINT,
    ref_no               TEXT,
    note                 TEXT,
    created_by           INT REFERENCES core.app_user,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_bottle_move_nonzero CHECK (qty_change <> 0 OR deposit_change <> 0 OR owned_change <> 0)
);

-- ---------------------------------------------------------------------
-- Inventory
-- ---------------------------------------------------------------------
CREATE TABLE core.stock_balance (
    location_id INT NOT NULL REFERENCES core.stock_location,
    product_id  INT NOT NULL REFERENCES core.product,
    stock_state core.stock_state NOT NULL,
    qty         INT NOT NULL DEFAULT 0,      -- non-negative enforced by trigger
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (location_id, product_id, stock_state)
);

CREATE TABLE core.stock_movement (
    movement_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id     INT NOT NULL REFERENCES core.branch,
    location_id   INT NOT NULL REFERENCES core.stock_location,
    product_id    INT NOT NULL REFERENCES core.product,
    stock_state   core.stock_state NOT NULL,
    qty_change    INT NOT NULL CHECK (qty_change <> 0),
    movement_type core.movement_type NOT NULL,
    ref_type      TEXT,
    ref_id        BIGINT,
    ref_no        TEXT,
    note          TEXT,
    created_by    INT REFERENCES core.app_user,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.refill_batch (
    batch_id             BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_no             TEXT NOT NULL UNIQUE,
    branch_id            INT NOT NULL REFERENCES core.branch,
    location_id          INT NOT NULL REFERENCES core.stock_location,
    container_product_id INT NOT NULL REFERENCES core.product,
    qty                  INT NOT NULL CHECK (qty > 0),
    notes                TEXT,
    created_by           INT REFERENCES core.app_user,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.stock_transfer (
    transfer_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    transfer_no      TEXT NOT NULL UNIQUE,
    from_location_id INT NOT NULL REFERENCES core.stock_location,
    to_location_id   INT NOT NULL REFERENCES core.stock_location,
    status           core.transfer_status NOT NULL DEFAULT 'DRAFT',
    notes            TEXT,
    created_by       INT REFERENCES core.app_user,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    dispatched_by    INT REFERENCES core.app_user,
    dispatched_at    TIMESTAMPTZ,
    received_by      INT REFERENCES core.app_user,
    received_at      TIMESTAMPTZ,
    CONSTRAINT ck_transfer_diff CHECK (from_location_id <> to_location_id)
);

CREATE TABLE core.stock_transfer_line (
    transfer_id  BIGINT NOT NULL REFERENCES core.stock_transfer ON DELETE CASCADE,
    product_id   INT NOT NULL REFERENCES core.product,
    stock_state  core.stock_state NOT NULL,
    qty          INT NOT NULL CHECK (qty > 0),
    received_qty INT CHECK (received_qty >= 0),
    PRIMARY KEY (transfer_id, product_id, stock_state)
);

-- ---------------------------------------------------------------------
-- Delivery (tables now, functions in the delivery phase)
-- ---------------------------------------------------------------------
CREATE TABLE core.delivery_order (
    order_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_no       TEXT NOT NULL UNIQUE,
    branch_id      INT NOT NULL REFERENCES core.branch,
    customer_id    BIGINT NOT NULL REFERENCES core.customer,
    address_id     BIGINT REFERENCES core.customer_address,
    requested_date DATE NOT NULL,
    time_slot      TEXT,
    status         core.delivery_status NOT NULL DEFAULT 'PENDING',
    rider_user_id  INT REFERENCES core.app_user,
    assigned_at    TIMESTAMPTZ,
    delivered_at   TIMESTAMPTZ,
    sale_id        BIGINT,                         -- FK added after core.sale
    failure_reason TEXT,
    notes          TEXT,
    created_by     INT REFERENCES core.app_user,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE core.delivery_order_line (
    order_id         BIGINT NOT NULL REFERENCES core.delivery_order ON DELETE CASCADE,
    line_no          INT NOT NULL,
    product_id       INT NOT NULL REFERENCES core.product,
    qty              INT NOT NULL CHECK (qty > 0),
    expected_empties INT NOT NULL DEFAULT 0 CHECK (expected_empties >= 0),
    PRIMARY KEY (order_id, line_no)
);

-- "2 bottles every Monday and Thursday"
CREATE TABLE core.recurring_order (
    schedule_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id  BIGINT NOT NULL REFERENCES core.customer,
    address_id   BIGINT REFERENCES core.customer_address,
    product_id   INT NOT NULL REFERENCES core.product,
    qty          INT NOT NULL CHECK (qty > 0),
    weekdays     SMALLINT[] NOT NULL CHECK (weekdays <@ ARRAY[1,2,3,4,5,6,7]::SMALLINT[]),  -- ISO: 1=Mon
    is_active    BOOLEAN NOT NULL DEFAULT TRUE,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- Sales & payments
-- ---------------------------------------------------------------------
CREATE TABLE core.sale (
    sale_id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    invoice_no        TEXT NOT NULL UNIQUE,
    branch_id         INT NOT NULL REFERENCES core.branch,
    location_id       INT NOT NULL REFERENCES core.stock_location,
    channel           core.sale_channel NOT NULL DEFAULT 'COUNTER',
    customer_id       BIGINT REFERENCES core.customer,      -- NULL = anonymous walk-in
    cashier_id        INT NOT NULL REFERENCES core.app_user,
    delivery_order_id BIGINT REFERENCES core.delivery_order,
    business_date     DATE NOT NULL DEFAULT current_date,
    subtotal          NUMERIC(12,2) NOT NULL,   -- goods + bottles sold, before discount
    discount_total    NUMERIC(12,2) NOT NULL DEFAULT 0,
    deposit_total     NUMERIC(12,2) NOT NULL DEFAULT 0,   -- liability, not revenue
    grand_total       NUMERIC(12,2) NOT NULL,
    paid_amount       NUMERIC(12,2) NOT NULL DEFAULT 0,
    balance_due       NUMERIC(12,2) NOT NULL DEFAULT 0,
    status            core.doc_status NOT NULL DEFAULT 'COMPLETED',
    void_reason       TEXT,
    voided_by         INT REFERENCES core.app_user,
    voided_at         TIMESTAMPTZ,
    idempotency_key   UUID NOT NULL UNIQUE,
    notes             TEXT,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_sale_totals CHECK (grand_total = subtotal - discount_total + deposit_total),
    CONSTRAINT ck_sale_balance CHECK (balance_due = grand_total - paid_amount),
    CONSTRAINT ck_sale_void CHECK ((status = 'VOID') = (voided_at IS NOT NULL))
);

ALTER TABLE core.delivery_order
    ADD CONSTRAINT fk_delivery_sale FOREIGN KEY (sale_id) REFERENCES core.sale;

CREATE TABLE core.sale_line (
    sale_line_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sale_id            BIGINT NOT NULL REFERENCES core.sale ON DELETE CASCADE,
    line_no            INT NOT NULL,
    product_id         INT NOT NULL REFERENCES core.product,
    qty                INT NOT NULL CHECK (qty > 0),
    unit_price         NUMERIC(12,2) NOT NULL CHECK (unit_price >= 0),
    line_discount      NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (line_discount >= 0),
    line_amount        NUMERIC(12,2) NOT NULL,           -- qty * unit_price - line_discount
    -- returnable-bottle fields (WATER_RETURNABLE lines only)
    empties_returned   INT NOT NULL DEFAULT 0 CHECK (empties_returned >= 0),
    bottles_issued     INT NOT NULL DEFAULT 0 CHECK (bottles_issued >= 0),
    issue_mode         core.bottle_issue_mode,
    deposit_per_bottle NUMERIC(12,2) NOT NULL DEFAULT 0,
    deposit_amount     NUMERIC(12,2) NOT NULL DEFAULT 0,
    bottle_price       NUMERIC(12,2) NOT NULL DEFAULT 0,
    bottle_amount      NUMERIC(12,2) NOT NULL DEFAULT 0,  -- bottles SOLD outright
    CONSTRAINT uq_sale_line UNIQUE (sale_id, line_no),
    CONSTRAINT ck_line_amount CHECK (line_amount = qty * unit_price - line_discount AND line_amount >= 0)
);

CREATE TABLE core.payment (
    payment_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id       INT NOT NULL REFERENCES core.branch,
    customer_id     BIGINT REFERENCES core.customer,
    sale_id         BIGINT REFERENCES core.sale,
    amount          NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    method          core.payment_method NOT NULL,
    reference       TEXT,                     -- JazzCash TID, cheque no, etc.
    status          core.doc_status NOT NULL DEFAULT 'COMPLETED',
    received_by     INT NOT NULL REFERENCES core.app_user,
    received_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    business_date   DATE NOT NULL DEFAULT current_date,
    idempotency_key UUID UNIQUE,
    notes           TEXT,
    CONSTRAINT ck_payment_has_target CHECK (customer_id IS NOT NULL OR sale_id IS NOT NULL)
);

-- Customer brings back our bottles (without buying), optionally refund deposit
CREATE TABLE core.bottle_return (
    return_id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    return_no            TEXT NOT NULL UNIQUE,
    branch_id            INT NOT NULL REFERENCES core.branch,
    location_id          INT NOT NULL REFERENCES core.stock_location,
    customer_id          BIGINT NOT NULL REFERENCES core.customer,
    container_product_id INT NOT NULL REFERENCES core.product,
    qty                  INT NOT NULL CHECK (qty > 0),
    damaged_qty          INT NOT NULL DEFAULT 0 CHECK (damaged_qty >= 0),
    deposit_refunded     NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (deposit_refunded >= 0),
    refund_method        core.refund_method NOT NULL DEFAULT 'NONE',
    business_date        DATE NOT NULL DEFAULT current_date,
    idempotency_key      UUID UNIQUE,
    notes                TEXT,
    created_by           INT REFERENCES core.app_user,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT ck_return_damaged CHECK (damaged_qty <= qty)
);

-- ---------------------------------------------------------------------
-- Audit
-- ---------------------------------------------------------------------
CREATE TABLE audit.change_log (
    change_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name  TEXT NOT NULL,
    operation   TEXT NOT NULL,
    row_pk      TEXT,
    old_data    JSONB,
    new_data    JSONB,
    changed_by  INT,
    changed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    txid        BIGINT NOT NULL DEFAULT txid_current()
);
