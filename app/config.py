"""Configuration loader for the Hotel Reservation Management System backend."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parent.parent
load_dotenv(PROJECT_ROOT / ".env")


@dataclass(frozen=True)
class Settings:
    """Application and MySQL connection settings."""

    mysql_host: str = os.getenv("MYSQL_HOST", "127.0.0.1")
    mysql_port: int = int(os.getenv("MYSQL_PORT", "3307"))
    mysql_user: str = os.getenv("MYSQL_USER", "root")
    mysql_password: str = os.getenv("MYSQL_PASSWORD", "testroot")
    mysql_database: str = os.getenv("MYSQL_DATABASE", "hotel_reservation_system")
    project_root: Path = PROJECT_ROOT
    sql_dir: Path = PROJECT_ROOT / "final_project"


settings = Settings()
