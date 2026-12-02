from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "postgresql://water_app:change_me@localhost:5432/water_pos"
    jwt_secret: str = "dev-only-secret-change-me-dev-only-secret"
    jwt_algorithm: str = "HS256"
    jwt_expire_minutes: int = 720            # one 12-hour shift
    cors_origins: str = "http://localhost:5173"
    db_pool_min: int = 2
    db_pool_max: int = 10
    db_statement_timeout_ms: int = 15000

    # Production: FastAPI also serves the built React app (frontend/dist) on the same port
    serve_frontend: bool = False
    frontend_dist: str = "../frontend/dist"
    enable_docs: bool = True                 # /docs page; set false on the live system

    # Android app (Trusted Web Activity) built from this site: package name and the signing
    # certificate's SHA-256 fingerprint(s), comma separated. Served at /.well-known/assetlinks.json
    # Demo server: shows a banner and the demo sign-ins on the sign-in page (data is reset every night)
    demo_mode: bool = False
    demo_contact: str = ""                  # e.g. "Call / WhatsApp 0321-6964981"
    android_package: str = ""
    android_sha256: str = ""
    # Play Store apps (staff app and customer app), each "package=FINGERPRINT", separated by ";"
    # e.g. ANDROID_APPS=pk.waterpos.app=AB:CD:...;pk.waterpos.customer=12:34:...
    android_apps: str = ""

    # Login protection: this many failed attempts per username+IP locks for lockout_minutes
    login_max_failures: int = 5
    login_lockout_minutes: int = 10

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
