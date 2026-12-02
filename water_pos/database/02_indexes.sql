-- =====================================================================
-- 02_indexes.sql
-- Primary keys and UNIQUE constraints already create their own indexes.
-- These cover foreign keys used in joins and the hot query paths.
-- =====================================================================

-- Users
CREATE INDEX ix_user_branch_branch      ON core.user_branch (branch_id);

-- Products
CREATE UNIQUE INDEX uq_product_barcode  ON core.product (barcode) WHERE barcode IS NOT NULL;
CREATE INDEX ix_product_category        ON core.product (category_id) WHERE is_active;
CREATE INDEX ix_price_item_product      ON core.price_list_item (product_id);

-- Customers: POS looks up by phone constantly; name/address search is fuzzy
CREATE INDEX ix_customer_phone          ON core.customer (phone text_pattern_ops);
CREATE INDEX ix_customer_alt_phone      ON core.customer (alt_phone text_pattern_ops) WHERE alt_phone IS NOT NULL;
CREATE INDEX ix_customer_name_trgm      ON core.customer USING gin (full_name gin_trgm_ops);
CREATE INDEX ix_customer_branch         ON core.customer (branch_id) WHERE is_active;
CREATE INDEX ix_customer_route          ON core.customer (route_id) WHERE route_id IS NOT NULL;
CREATE INDEX ix_address_customer        ON core.customer_address (customer_id);
CREATE INDEX ix_address_area_trgm       ON core.customer_address USING gin (area gin_trgm_ops);
CREATE UNIQUE INDEX uq_address_default  ON core.customer_address (customer_id) WHERE is_default;

-- Ledgers: "statement for customer X" and "movements of today"
CREATE INDEX ix_ledger_customer_time    ON core.customer_ledger (customer_id, created_at);
CREATE INDEX ix_ledger_ref              ON core.customer_ledger (ref_type, ref_id);
CREATE INDEX ix_bottle_mv_customer_time ON core.customer_bottle_movement (customer_id, created_at);
CREATE INDEX ix_bottle_mv_ref           ON core.customer_bottle_movement (ref_type, ref_id);
CREATE INDEX ix_bottle_bal_outstanding  ON core.customer_bottle_balance (container_product_id) WHERE qty_held > 0;

-- Stock
CREATE INDEX ix_stock_mv_branch_time    ON core.stock_movement (branch_id, created_at);
CREATE INDEX ix_stock_mv_product_time   ON core.stock_movement (product_id, created_at);
CREATE INDEX ix_stock_mv_ref            ON core.stock_movement (ref_type, ref_id);
CREATE INDEX ix_location_branch         ON core.stock_location (branch_id);
CREATE UNIQUE INDEX uq_location_store   ON core.stock_location (branch_id) WHERE location_type = 'STORE';
CREATE UNIQUE INDEX uq_location_rider   ON core.stock_location (rider_user_id) WHERE rider_user_id IS NOT NULL AND is_active;
CREATE INDEX ix_refill_branch_time      ON core.refill_batch (branch_id, created_at);

-- Sales & payments: daily reports per branch are the main access path
CREATE INDEX ix_sale_branch_date        ON core.sale (branch_id, business_date) INCLUDE (grand_total, paid_amount, status);
CREATE INDEX ix_sale_customer_time      ON core.sale (customer_id, created_at) WHERE customer_id IS NOT NULL;
CREATE INDEX ix_sale_line_sale          ON core.sale_line (sale_id);
CREATE INDEX ix_sale_line_product       ON core.sale_line (product_id);
CREATE INDEX ix_payment_branch_date     ON core.payment (branch_id, business_date);
CREATE INDEX ix_payment_customer        ON core.payment (customer_id, received_at) WHERE customer_id IS NOT NULL;
CREATE INDEX ix_payment_sale            ON core.payment (sale_id) WHERE sale_id IS NOT NULL;
CREATE INDEX ix_bottle_return_branch    ON core.bottle_return (branch_id, business_date);

-- Delivery: the rider/dispatcher screens only care about open orders
CREATE INDEX ix_delivery_open           ON core.delivery_order (branch_id, requested_date)
    WHERE status IN ('PENDING','ASSIGNED','OUT_FOR_DELIVERY');
CREATE INDEX ix_delivery_rider_open     ON core.delivery_order (rider_user_id, requested_date)
    WHERE status IN ('ASSIGNED','OUT_FOR_DELIVERY');
CREATE INDEX ix_delivery_customer       ON core.delivery_order (customer_id, requested_date);
CREATE INDEX ix_recurring_active        ON core.recurring_order (customer_id) WHERE is_active;

-- Audit
CREATE INDEX ix_audit_table_time        ON audit.change_log (table_name, changed_at);
