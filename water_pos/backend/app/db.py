"""
Connection pool + small helpers. The backend connects as `water_app`, which can
only EXECUTE api.* functions and SELECT api.* views - never core tables.
"""
import json
from typing import Any

import asyncpg

from .config import get_settings

_pool: asyncpg.Pool | None = None


async def _init_connection(conn: asyncpg.Connection) -> None:
    # jsonb/json <-> Python dict/list automatically
    for typ in ("jsonb", "json"):
        await conn.set_type_codec(typ, encoder=json.dumps, decoder=json.loads, schema="pg_catalog")


async def open_pool() -> None:
    global _pool
    s = get_settings()
    _pool = await asyncpg.create_pool(
        dsn=s.database_url,
        min_size=s.db_pool_min,
        max_size=s.db_pool_max,
        init=_init_connection,
        server_settings={
            "application_name": "water_pos_api",
            "statement_timeout": str(s.db_statement_timeout_ms),
        },
    )


async def close_pool() -> None:
    if _pool is not None:
        await _pool.close()


def pool() -> asyncpg.Pool:
    if _pool is None:
        raise RuntimeError("Database pool is not initialised")
    return _pool


async def call(sql: str, *args: Any) -> Any:
    """Run a statement that returns a single value (api functions returning JSONB / INT)."""
    async with pool().acquire() as conn:
        return await conn.fetchval(sql, *args)


async def rows(sql: str, *args: Any) -> list[dict]:
    async with pool().acquire() as conn:
        return [dict(r) for r in await conn.fetch(sql, *args)]


async def row(sql: str, *args: Any) -> dict | None:
    async with pool().acquire() as conn:
        r = await conn.fetchrow(sql, *args)
        return dict(r) if r else None
