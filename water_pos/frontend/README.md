# Water POS - frontend (React + Vite)

Counter POS screen: login, branch, customer search, products, bottle exchange,
payment, 80mm receipt.

## Requirements
Node.js 20.19 or newer (install the LTS from nodejs.org). Check with `node -v`.

## Run (development)
The backend must be running first (default http://localhost:8010).

```bash
npm install
npm run dev
```

Open http://localhost:5173 and sign in with cashier1 / cashier123.

If your backend runs on another port, edit `.env`:

```
VITE_API_TARGET=http://localhost:8000
```

and restart `npm run dev`.

## Keyboard
- `/` jump to customer search
- Arrow keys + Enter pick a customer
- `F9` charge
- `Esc` close a dialog

## Receipt printing
"Print receipt" uses the browser print dialog with an 80mm page.
In the dialog pick the thermal printer, set margins to None and scale to 100%.
For one-click printing in Chrome, start it with `--kiosk-printing`.

## Build for production
```bash
npm run build
```
Output goes to `dist/`. Serve it behind the same domain as the API
(e.g. nginx: `/` -> dist, `/api` -> FastAPI).
