"""Database connection, query execution, and MySQL error translation utilities."""

from __future__ import annotations

import time
from contextlib import contextmanager
from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Any, Dict, Iterator, List, Optional, Sequence, Tuple

import pymysql
from fastapi import HTTPException
from pymysql.cursors import DictCursor

from app.config import settings


def serialize_value(value: Any) -> Any:
    """Convert MySQL driver types into JSON-serializable primitives."""
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, datetime):
        return value.strftime("%Y-%m-%d %H:%M:%S")
    if isinstance(value, date):
        return value.strftime("%Y-%m-%d")
    if isinstance(value, timedelta):
        return str(value)
    if isinstance(value, (bytes, bytearray)):
        return value.decode("utf-8", errors="replace")
    return value


def serialize_row(row: Dict[str, Any]) -> Dict[str, Any]:
    """Serialize all values in a result row dictionary."""
    return {key: serialize_value(val) for key, val in row.items()}


@contextmanager
def get_connection(use_database: bool = True) -> Iterator[pymysql.connections.Connection]:
    """Yield a PyMySQL connection configured for utf8mb4_unicode_ci."""
    conn: Optional[pymysql.connections.Connection] = None
    try:
        conn = pymysql.connect(
            host=settings.mysql_host,
            port=settings.mysql_port,
            user=settings.mysql_user,
            password=settings.mysql_password,
            database=settings.mysql_database if use_database else None,
            charset="utf8mb4",
            cursorclass=DictCursor,
            autocommit=True,
            init_command="SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci",
            connect_timeout=5,
            read_timeout=30,
            write_timeout=30,
        )
        yield conn
    except pymysql.err.MySQLError as exc:
        raise translate_mysql_error(exc) from exc
    finally:
        if conn is not None:
            conn.close()


def translate_mysql_error(exc: pymysql.err.MySQLError) -> HTTPException:
    """Translate PyMySQL exceptions into clear HTTPException payloads."""
    args = getattr(exc, "args", ())
    code = args[0] if len(args) > 0 and isinstance(args[0], int) else 500
    message = args[1] if len(args) > 1 else str(exc)

    if code in (2003, 2006, 2013, 1045, 1049):
        return HTTPException(
            status_code=503,
            detail={
                "error_code": code,
                "message": f"MySQL connection error ({code}): {message}",
            },
        )
    return HTTPException(
        status_code=400,
        detail={
            "error_code": code,
            "message": message,
        },
    )


def run_select(
    sql: str,
    params: Optional[Sequence[Any] | Dict[str, Any]] = None,
) -> Dict[str, Any]:
    """Execute a SELECT query and return columns, serialized rows, count, and timing."""
    start = time.perf_counter()
    try:
        with get_connection() as conn:
            with conn.cursor() as cur:
                if params:
                    cur.execute(sql, params)
                else:
                    cur.execute(sql)
                columns = [col[0] for col in (cur.description or ())]
                rows = [serialize_row(r) for r in cur.fetchall()]
    except pymysql.err.MySQLError as exc:
        raise translate_mysql_error(exc) from exc

    elapsed_ms = round((time.perf_counter() - start) * 1000, 2)
    return {
        "columns": columns,
        "rows": rows,
        "row_count": len(rows),
        "elapsed_ms": elapsed_ms,
    }


def run_stored_proc_select(
    proc_name: str,
    args: Sequence[Any],
) -> Dict[str, Any]:
    """Call a stored procedure that returns a result set."""
    start = time.perf_counter()
    try:
        with get_connection() as conn:
            with conn.cursor() as cur:
                cur.callproc(proc_name, list(args))
                columns = [col[0] for col in (cur.description or ())]
                rows = [serialize_row(r) for r in cur.fetchall()]
                # Drain any extra result sets produced by the procedure
                while cur.nextset():
                    pass
    except pymysql.err.MySQLError as exc:
        raise translate_mysql_error(exc) from exc

    elapsed_ms = round((time.perf_counter() - start) * 1000, 2)
    return {
        "columns": columns,
        "rows": rows,
        "row_count": len(rows),
        "elapsed_ms": elapsed_ms,
    }


def run_statement(
    sql: str,
    params: Optional[Sequence[Any]] = None,
) -> Tuple[int, Optional[int]]:
    """Execute an INSERT/UPDATE/DELETE or CALL statement and return (rowcount, lastrowid)."""
    try:
        with get_connection() as conn:
            with conn.cursor() as cur:
                affected = cur.execute(sql, params) if params else cur.execute(sql)
                last_id = cur.lastrowid
                while cur.nextset():
                    pass
                return affected, last_id
    except pymysql.err.MySQLError as exc:
        raise translate_mysql_error(exc) from exc
