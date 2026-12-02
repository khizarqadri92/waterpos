# Water POS API (FastAPI)

Thin layer over PostgreSQL: it authenticates users, validates input, and calls
`api.*` functions / views. All business rules live in the database.

## Run

```bash
python -m venv .venv
.venv\Scripts\activate            # Windows   (Linux/Mac: source .venv/bin/activate)
pip install -r requirements.txt
copy .env.example .env            # then edit values (Linux/Mac: cp)
uvicorn app.main:app --reload --port 8000
```

Interactive docs: http://localhost:8000/docs

## Test

On a fresh demo database (run_all.sql + 08_seed_demo.sql, NOT 09):

```bash
pytest -v
```

## Endpoints (prefix /api/v1)

| Method | Path | Who |
|---|---|---|
| POST | /auth/login | anyone |
| GET | /auth/me | logged in |
| GET | /products | logged in |
| GET | /branches/{id}/pos-products?customer_id= | branch user |
| GET | /branches/{id}/customers/search?q= | branch user |
| POST | /branches/{id}/customers | branch user |
| GET | /customers/{id} , /statement , /sales | logged in |
| POST | /customers/{id}/opening | owner, manager |
| POST | /branches/{id}/sales  (Idempotency-Key header) | branch user |
| GET | /branches/{id}/sales?business_date=&status= | branch user |
| GET | /sales/{id} | branch user |
| POST | /sales/{id}/void | owner, manager |
| POST | /branches/{id}/payments  (Idempotency-Key) | branch user |
| POST | /branches/{id}/bottle-returns  (Idempotency-Key) | owner, manager, cashier |
| GET | /branches/{id}/stock , /stock/by-location | branch user |
| POST | /branches/{id}/stock/refills | owner, manager, cashier |
| POST | /branches/{id}/stock/receipts , /stock/adjustments | owner, manager |
| GET | /branches/{id}/reports/daily-sales , collections , bottles-outstanding , stock-activity | branch user |
| GET | /branches/{id}/reports/receivables , monthly | owner, manager |
| POST | /admin/branches , PUT /admin/products , PUT /admin/prices | owner |
| POST | /admin/users , /admin/refresh-reports | owner, manager |

## Errors

Always `{"error": {"code": "...", "message": "..."}}`

| code | HTTP | meaning |
|---|---|---|
| WP401 | 401 | bad login / inactive user |
| WP402 | 402 | credit limit exceeded |
| WP403 | 403 | role or branch not allowed |
| WP404 | 404 | not found |
| WP409 | 409 | conflict (stock, already void, duplicate) |
| WP422 / VALIDATION | 422 | invalid input |
