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

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
