import logging
import mimetypes
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from . import db
from .config import get_settings
from .errors import install_error_handlers
from .routers import admin, apps, auth, billing, catalog, company, customer_app, customers, dashboard, deliveries, money, payments, reports, sales, stock

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


@asynccontextmanager
async def lifespan(_: FastAPI):
    await db.open_pool()
    yield
    await db.close_pool()


_settings = get_settings()
_docs = _settings.enable_docs
class FreshStaticFiles(StaticFiles):
    """The built screens. index.html and the service worker are always checked with the server, so
    browsers and installed apps pick up an update at once; the hashed files in /assets never change."""

    async def get_response(self, path, scope):
        response = await super().get_response(path, scope)
        if path.startswith("assets/"):
            response.headers["Cache-Control"] = "public, max-age=31536000, immutable"
        else:
            response.headers["Cache-Control"] = "no-cache"
        return response


app = FastAPI(title="Water POS API", version="1.0.0", lifespan=lifespan,
              docs_url="/docs" if _docs else None, redoc_url=None,
              openapi_url="/openapi.json" if _docs else None)

app.add_middleware(
    CORSMiddleware,
    allow_origins=_settings.cors_origin_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
install_error_handlers(app)

for r in (auth, billing, catalog, company, customers, sales, payments, stock, reports, deliveries, money, dashboard, admin,
          customer_app, apps):
    app.include_router(r.router, prefix="/api/v1")


@app.get("/health", tags=["health"])
async def health():
    return {"status": "ok", "db": await db.call("SELECT 1") == 1}


# Customers open https://<shop>/my : their own app (its own install, separate from the staff app)
@app.get("/my", include_in_schema=False)
@app.get("/customer.html", include_in_schema=False)
async def customer_app_page():
    from fastapi.responses import RedirectResponse
    return RedirectResponse("/my/")


# Android apps to download (works with or without the built screens)
@app.get("/download/water-pos.apk", include_in_schema=False)
async def download_staff_app():
    return await apps.apk_response("STAFF")


@app.get("/download/my-water.apk", include_in_schema=False)
async def download_customer_app():
    return await apps.apk_response("CUSTOMER")


@app.get("/download/water-pos-rider.apk", include_in_schema=False)
async def download_rider_app():
    return await apps.apk_response("RIDER")


# Any /api address this version does not know: a clear answer instead of the screens' "Not Found"
@app.api_route("/api/{rest:path}", methods=["GET", "POST", "PUT", "PATCH", "DELETE"], include_in_schema=False)
async def no_such_api(rest: str):
    return JSONResponse({"error": {"code": "NO_SUCH_API", "message": f"Unknown address /api/{rest}"}}, status_code=404)


# Production: serve the built React app from the same port (after all API routes).
if _settings.serve_frontend:
    dist = (Path.cwd() / _settings.frontend_dist).resolve()
    if (dist / "index.html").exists():
        mimetypes.add_type("application/manifest+json", ".webmanifest")   # installable app (phones)

        @app.get("/.well-known/assetlinks.json", include_in_schema=False)
        async def assetlinks():
            """Lets the Play Store apps made from this site open full screen (no address bar)."""
            links: list[tuple[str, list[str]]] = []
            if _settings.android_package and _settings.android_sha256:
                links.append((_settings.android_package, [f.strip() for f in _settings.android_sha256.split(",") if f.strip()]))
            try:
                for a in await db.call("SELECT api.app_links()"):
                    links.append((a["package"], [f.strip() for f in a["fingerprints"].split(",") if f.strip()]))
            except Exception:
                pass
            for item in (_settings.android_apps or "").split(";"):
                if "=" in item:
                    pkg, prints = item.split("=", 1)
                    links.append((pkg.strip(), [f.strip() for f in prints.split(",") if f.strip()]))
            return JSONResponse([{
                "relation": ["delegate_permission/common.handle_all_urls"],
                "target": {"namespace": "android_app", "package_name": pkg, "sha256_cert_fingerprints": prints},
            } for pkg, prints in links if pkg and prints])

        app.mount("/", FreshStaticFiles(directory=dist, html=True), name="frontend")
        logging.getLogger("water_pos").info("Serving frontend from %s", dist)
    else:
        logging.getLogger("water_pos").error(
            "SERVE_FRONTEND is on but %s/index.html was not found. Run tools\\build_app.bat", dist)
