"""Delimiter-aware SQL script runner for initializing or resetting MySQL 8.x."""

from __future__ import annotations

import argparse
from pathlib import Path
from typing import List

from app.config import settings
from app.db import get_connection


def split_sql_statements(sql_text: str) -> List[str]:
    """Split a MySQL script (supporting DELIMITER changes, quotes, and comments) into statements."""
    statements: List[str] = []
    delimiter = ";"
    buf: List[str] = []
    i = 0
    n = len(sql_text)
    in_single_quote = False
    in_double_quote = False
    in_backtick = False
    in_line_comment = False
    in_block_comment = False

    while i < n:
        ch = sql_text[i]
        nxt = sql_text[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                buf.append(ch)
            i += 1
            continue

        if in_block_comment:
            if ch == "*" and nxt == "/":
                in_block_comment = False
                i += 2
            else:
                i += 1
            continue

        if not (in_single_quote or in_double_quote or in_backtick):
            # Check for DELIMITER directive at line start (or after whitespace)
            if ch in ("D", "d") and (i == 0 or sql_text[i - 1] == "\n"):
                line_end = sql_text.find("\n", i)
                if line_end == -1:
                    line_end = n
                line = sql_text[i:line_end].strip()
                if line.upper().startswith("DELIMITER "):
                    pending = "".join(buf).strip()
                    if pending:
                        statements.append(pending)
                        buf.clear()
                    delimiter = line.split(None, 1)[1].strip()
                    i = line_end + 1
                    continue

            if ch == "-" and nxt == "-":
                in_line_comment = True
                i += 2
                continue
            if ch == "#":
                in_line_comment = True
                i += 1
                continue
            if ch == "/" and nxt == "*":
                in_block_comment = True
                i += 2
                continue

            if sql_text.startswith(delimiter, i):
                stmt = "".join(buf).strip()
                if stmt:
                    statements.append(stmt)
                buf.clear()
                i += len(delimiter)
                continue

        if ch == "'" and not in_double_quote and not in_backtick:
            if in_single_quote and nxt == "'":
                buf.append("''")
                i += 2
                continue
            if in_single_quote and i > 0 and sql_text[i - 1] == "\\":
                buf.append(ch)
                i += 1
                continue
            in_single_quote = not in_single_quote
        elif ch == '"' and not in_single_quote and not in_backtick:
            if not (in_double_quote and i > 0 and sql_text[i - 1] == "\\"):
                in_double_quote = not in_double_quote
        elif ch == "`" and not in_single_quote and not in_double_quote:
            in_backtick = not in_backtick

        buf.append(ch)
        i += 1

    trailing = "".join(buf).strip()
    if trailing:
        statements.append(trailing)
    return statements


def execute_sql_file(path: Path, use_database: bool = True) -> int:
    """Execute all statements in a SQL file on a single connection."""
    sql_text = path.read_text(encoding="utf-8")
    statements = split_sql_statements(sql_text)
    executed = 0
    with get_connection(use_database=use_database) as conn:
        with conn.cursor() as cur:
            for stmt in statements:
                cur.execute(stmt)
                while cur.nextset():
                    pass
                executed += 1
    return executed


def init_full_database() -> None:
    """Execute 01_schema.sql, 02_logic.sql, and 03_data.sql in dependency order."""
    execute_sql_file(settings.sql_dir / "01_schema.sql", use_database=False)
    execute_sql_file(settings.sql_dir / "02_logic.sql", use_database=True)
    execute_sql_file(settings.sql_dir / "03_data.sql", use_database=True)


def reset_seed_data() -> int:
    """Reload 03_data.sql idempotently without modifying schema or logic."""
    return execute_sql_file(settings.sql_dir / "03_data.sql", use_database=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Initialize or reset hotel_reservation_system in MySQL.")
    parser.add_argument("--seed-only", action="store_true", help="Only reload 03_data.sql")
    args = parser.parse_args()
    if args.seed_only:
        count = reset_seed_data()
        print(f"Reloaded seed data ({count} statements).")
    else:
        init_full_database()
        print("Initialized 01_schema.sql, 02_logic.sql, and 03_data.sql.")
