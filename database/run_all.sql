-- =====================================================================
-- run_all.sql   usage (as a superuser, from this folder):
--   createdb water_pos
--   psql -d water_pos -f run_all.sql
-- =====================================================================
\set ON_ERROR_STOP on
\i 00_setup.sql
SET ROLE water_owner;
\i 01_tables.sql
\i 02_indexes.sql
\i 03_triggers.sql
\i 04_core_helpers.sql
\i 05_views.sql
\i 06_api_functions.sql
\i 07_grants.sql
-- migrations (in order)
\i 10_show_owned_bottles.sql
\i 11_receipts_returns_cashup.sql
\i 12_delivery_riders.sql
\i 13_settings_customers.sql
\i 14_transfers_expenses_closing.sql
\i 15_water_products.sql
\i 16_dashboard.sql
\i 17_permissions.sql
\i 18_reports.sql
\i 19_monthly_billing.sql
\i 20_khata_types.sql
\i 21_company_profile.sql
\i 22_branch_picker.sql
\i 23_theme_mfa.sql
\i 24_price_lists.sql
\i 25_user_profile.sql
\i 26_home_delivery.sql
\i 27_delivery_charges.sql
\i 28_rider_settlement.sql
\i 29_settle_by_part.sql
\i 30_new_bottle_delivery.sql
\i 31_settle_selected.sql
\i 32_settle_with_rider.sql
\i 33_vehicle_stock_message.sql
\i 34_collect_refill_deliver.sql
\i 35_orders_owned_bottles.sql
\i 36_print_layout.sql
\i 37_customer_addresses.sql
\i 38_rider_history.sql
\i 39_rider_collect_bottles.sql
\i 40_notifications.sql
\i 41_notification_detail.sql
\i 42_rider_notifications.sql
\i 43_vehicle_stock_view.sql
\i 44_rider_stock_mode.sql
\i 45_customer_app.sql
\i 46_app_orders.sql
\i 47_customer_bell.sql
\i 48_bill_payments_app.sql
\i 49_app_downloads.sql
\i 50_customer_profile.sql
\i 51_rider_app_download.sql
RESET ROLE;
-- record the migrations included above (keep in sync with the \i lines)
INSERT INTO meta.schema_migrations (filename) VALUES
    ('10_show_owned_bottles.sql'),
    ('11_receipts_returns_cashup.sql'),
    ('12_delivery_riders.sql'),
    ('13_settings_customers.sql'),
    ('14_transfers_expenses_closing.sql'),
    ('15_water_products.sql'),
    ('16_dashboard.sql'),
    ('17_permissions.sql'),
    ('18_reports.sql'),
    ('19_monthly_billing.sql'),
    ('20_khata_types.sql'),
    ('21_company_profile.sql'),
    ('22_branch_picker.sql'),
    ('23_theme_mfa.sql'),
    ('24_price_lists.sql'),
    ('25_user_profile.sql'),
    ('26_home_delivery.sql'),
    ('27_delivery_charges.sql'),
    ('28_rider_settlement.sql'),
    ('29_settle_by_part.sql'),
    ('30_new_bottle_delivery.sql'),
    ('31_settle_selected.sql'),
    ('32_settle_with_rider.sql'),
    ('33_vehicle_stock_message.sql'),
    ('34_collect_refill_deliver.sql'),
    ('35_orders_owned_bottles.sql'),
    ('36_print_layout.sql'),
    ('37_customer_addresses.sql'),
    ('38_rider_history.sql'),
    ('39_rider_collect_bottles.sql'),
    ('40_notifications.sql'),
    ('41_notification_detail.sql'),
    ('42_rider_notifications.sql'),
    ('43_vehicle_stock_view.sql'),
    ('44_rider_stock_mode.sql'),
    ('45_customer_app.sql'),
    ('46_app_orders.sql'),
    ('47_customer_bell.sql'),
    ('48_bill_payments_app.sql'),
    ('49_app_downloads.sql'),
    ('50_customer_profile.sql'),
    ('51_rider_app_download.sql')
ON CONFLICT DO NOTHING;
\echo 'Schema installed. Optional: psql -d water_pos -f 08_seed_demo.sql'
