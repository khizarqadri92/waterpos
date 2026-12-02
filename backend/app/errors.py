"""
Turns database errors into clean JSON responses.

The SQL layer raises custom SQLSTATEs (see database/03_triggers.sql):
    WP401 -> 401, WP402 -> 402, WP403 -> 403, WP404 -> 404, WP409 -> 409, WP422 -> 422
Response shape for every error:
    {"error": {"code": "WP409", "message": "Insufficient stock: ..."}}
"""
import logging

import asyncpg
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

log = logging.getLogger("water_pos")

BUSINESS_CODES = {"WP401": 401, "WP402": 402, "WP403": 403, "WP404": 404, "WP409": 409, "WP422": 422}

# Standard PostgreSQL errors that are really the client's fault
CLIENT_SQLSTATES = {
    "22P02": (422, "Invalid value"),            # bad enum / cast
    "22003": (422, "Number out of range"),
    "23505": (409, "Duplicate record"),
    "23503": (422, "Referenced record does not exist"),
    "23514": (422, "Value violates a rule"),
    "57014": (503, "Database request timed out"),
}


def _body(code: str, message: str, details=None) -> dict:
    err = {"code": code, "message": message}
    if details is not None:
        err["details"] = details
    return {"error": err}


def install_error_handlers(app: FastAPI) -> None:
    @app.exception_handler(asyncpg.PostgresError)
    async def pg_error(_: Request, exc: asyncpg.PostgresError):
        state = exc.sqlstate or ""
        if state in BUSINESS_CODES:
            return JSONResponse(_body(state, exc.message), status_code=BUSINESS_CODES[state])
        if state in CLIENT_SQLSTATES:
            status, msg = CLIENT_SQLSTATES[state]
            return JSONResponse(_body(state, f"{msg}: {exc.message}"), status_code=status)
        if state == "42501":  # insufficient_privilege -> a bug in our SQL grants, not the user's fault
            log.error("Privilege error from DB: %s", exc.message)
        else:
            log.exception("Unhandled database error %s", state)
        return JSONResponse(_body("DB_ERROR", "Unexpected database error"), status_code=500)

    @app.exception_handler(RequestValidationError)
    async def validation_error(_: Request, exc: RequestValidationError):
        details = [{"field": ".".join(str(p) for p in e["loc"][1:]), "message": e["msg"]} for e in exc.errors()]
        return JSONResponse(_body("VALIDATION", "Invalid request", details), status_code=422)

    @app.exception_handler(StarletteHTTPException)
    async def http_error(_: Request, exc: StarletteHTTPException):
        return JSONResponse(_body(f"HTTP{exc.status_code}", str(exc.detail)), status_code=exc.status_code,
                            headers=getattr(exc, "headers", None))
